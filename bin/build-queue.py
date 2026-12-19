#!/usr/bin/env python3
"""Writes a Markdown page with the running CI builds and who waits for a free slot.

It only reads: the queue bin/wait-idle.sh keeps under /tmp, the Claude session files for
the names of the agents, and the runs on GitHub. No agent has to report anything.
The agent of a running build is the one which took a slot with wait-idle.sh shortly before
the run was created, for the same repository (see the .log file next to the queue).
It needs the GitHub CLI, logged in.

Usage: bin/build-queue.py [--once] [file]

It refreshes the file until it is stopped, or writes it once with --once. Without a file
name it writes BUILD-QUEUE.md next to the checkout of this repository, which is the root of
the development workspace. Only one refreshing instance runs per machine; a second one ends
at once.
"""
import fcntl
import glob
import json
import os
import re
import subprocess
import sys
import time
from datetime import datetime, timezone
from zoneinfo import ZoneInfo

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
REPOS = os.path.join(ROOT, "repos.txt")
TURN_FILE = os.environ.get("WAIT_IDLE_TURN_FILE", "/tmp/vanillabp-ci-turn")
QUEUE = TURN_FILE + ".queue"
TURN_LOG = TURN_FILE + ".log"
# A run starts at the latest this long after the slot was taken for it
RUN_AFTER_TURN_SECONDS = 1800
ZONE = ZoneInfo("Europe/Vienna")
QUEUE_SECONDS = 20
GITHUB_SECONDS = 120
SLOTS = 2
# Runs of these repositories take two slots, see weight_of in lib.sh
HEAVY = {"vanillabp-blueprints/blueprints", "vanillabp/camunda8-adapter",
         "vanillabp/business-cockpit-camunda8-adapter"}
# Every status of a run which has not ended, as runs_of in lib.sh counts them
NOT_ENDED = ("requested", "waiting", "pending", "queued", "in_progress")


def read(path):
    try:
        with open(path, "rb") as f:
            return f.read().decode(errors="replace")
    except OSError:
        return ""


def output(*command):
    try:
        done = subprocess.run(command, capture_output=True, text=True, timeout=30)
    except (OSError, subprocess.TimeoutExpired):
        return None
    return done.stdout.strip() if done.returncode == 0 else None


def clock(epoch):
    return datetime.fromtimestamp(epoch, ZONE).strftime("%H:%M")


def minutes(epoch):
    return f"{int((time.time() - epoch) // 60)} min"


def cell(text):
    return str(text).replace("|", "\\|").replace("\n", " ")


def known_repositories():
    """owner/name by name, from repos.txt"""
    found = {}
    for line in read(REPOS).split("\n"):
        line = line.strip()
        if line and not line.startswith("#"):
            found[line.split("/")[1]] = line
    return found


def linked(text, own=None):
    """The text of a table cell, with each pull request or issue 'repository#number' as a link.

    A number without a repository, as in 'Merge pull request #360', belongs to the repository
    'own' if one is given (owner/name)."""
    repositories = known_repositories()

    def link(match):
        name = match.group(1).split("/")[-1]
        full = repositories.get(name) if name else own
        if not full:
            return match.group(0)
        return f"[{match.group(0)}](https://github.com/{full}/pull/{match.group(2)})"

    return re.sub(r"(?<![\w/.-])((?:[\w.-]+/)?[\w.-]*)#(\d+)\b", link, cell(text))


def session_names():
    names = {}
    for path in glob.glob(os.path.expanduser("~/.claude/sessions/*.json")):
        try:
            data = json.loads(read(path))
            names[data["sessionId"]] = data.get("name") or data["sessionId"][:8]
        except (ValueError, KeyError):
            pass
    return names


def what_waits(pid):
    """The branch the waiter stands in, or else the pull requests its shell command names."""
    try:
        cwd = os.readlink(f"/proc/{pid}/cwd")
    except OSError:
        return "?"
    branch = output("git", "-C", cwd, "branch", "--show-current")
    remote = output("git", "-C", cwd, "remote", "get-url", "origin")
    if branch and remote and branch != "main":
        repo = re.sub(r"\.git$", "", remote).split("/")[-1]
        return f"{repo}, branch `{branch}`"
    status = read(f"/proc/{pid}/status")
    parent = re.search(r"^PPid:\s+(\d+)", status, re.M)
    command = read(f"/proc/{parent.group(1)}/cmdline") if parent else ""
    found = re.findall(r"vanillabp[\w-]*/([\w.-]+) (\d+)\b", command)
    if found:
        return ", ".join(sorted({f"{repo}#{number}" for repo, number in found}))
    return f"folder `{os.path.basename(cwd)}`"


def waiters():
    names = session_names()
    result = []
    for place in sorted(os.listdir(QUEUE)) if os.path.isdir(QUEUE) else []:
        since, _, pid = place.partition("-")
        if not pid.isdigit() or not os.path.exists(f"/proc/{pid}"):
            continue
        env = read(f"/proc/{pid}/environ")
        session = re.search(r"CLAUDE_CODE_SESSION_ID=([\w-]+)", env)
        who = names.get(session.group(1), session.group(1)[:8]) if session else "?"
        purpose = read(os.path.join(QUEUE, place)).strip()
        result.append((who, what_waits(pid), purpose or "-", int(since) / 1e9))
    return result


def turns():
    """The slots taken by wait-idle.sh, newest last: (time, agent, purpose)."""
    names = session_names()
    result = []
    for line in read(TURN_LOG).split("\n")[-300:]:
        parts = line.split("\t")
        if len(parts) != 3 or not parts[0].isdigit():
            continue
        who = names.get(parts[1], parts[1][:8]) if parts[1] else "?"
        result.append((int(parts[0]) / 1e9, who, parts[2]))
    return result


def agent_of(repo, run, taken):
    """Who started the run: the schedule or a bot, else the agent which took a slot for this repository."""
    if run.get("event") == "schedule":
        return "schedule"
    actor = run.get("triggering_actor") or {}
    if actor.get("type") == "Bot":
        return actor.get("login", "bot")
    created = datetime.strptime(run["created_at"], "%Y-%m-%dT%H:%M:%SZ")
    created = created.replace(tzinfo=timezone.utc).timestamp()
    name = re.escape(repo.split("/")[1])
    named = re.compile(rf"(?<![\w-]){name}(?![\w-])")
    for when, who, purpose in reversed(taken):
        if when <= created + 90 and created - when <= RUN_AFTER_TURN_SECONDS and named.search(purpose):
            return who
    return "?"


def running_builds():
    """Returns the runs which have not ended, and the repositories GitHub gave no answer for."""
    runs, silent = [], []
    for repo in read(REPOS).split("\n"):
        repo = repo.strip()
        if not repo or repo.startswith("#") or repo == "vanillabp/ops":
            continue
        answer = output("gh", "api", f"repos/{repo}/actions/runs?per_page=20")
        if answer is None:
            silent.append(repo)
            continue
        for run in json.loads(answer)["workflow_runs"]:
            # GitHub's own runs (code scanning, dependency submission, Dependabot) take no
            # slot, the same as in runs_of of lib.sh
            if run["status"] in NOT_ENDED and run.get("event") != "dynamic":
                runs.append((repo, run))
    return runs, silent


def render(waiting, runs, silent, asked, taken=()):
    lines = ["# Build queue", "",
             f"As of {clock(time.time())}, GitHub last asked at {clock(asked)}.", ""]
    repos = {repo for repo, _ in runs}
    used = sum(2 if repo in HEAVY else 1 for repo in repos)
    lines += [f"## Running ({min(used, SLOTS)} of {SLOTS} slots taken)", ""]
    if runs:
        lines += ["| Repository | Agent | Purpose | Workflow | Branch | Status | Since |",
                  "|---|---|---|---|---|---|---|"]
        for repo, run in sorted(runs, key=lambda r: r[1].get("run_started_at") or r[1]["created_at"]):
            started = datetime.strptime(run.get("run_started_at") or run["created_at"], "%Y-%m-%dT%H:%M:%SZ")
            started = started.replace(tzinfo=timezone.utc).timestamp()
            status = "running" if run["status"] == "in_progress" else f"{run['status']} on GitHub"
            # the title of the pull request, or the subject of the commit which was pushed
            lines.append(f"| {cell(repo.split('/')[1])} | {cell(agent_of(repo, run, taken))} "
                         f"| {linked(run.get('display_title') or '-', repo)} "
                         f"| [{cell(run['name'])}]({run['html_url']}) "
                         f"| {cell(run['head_branch'])} | {status} | {clock(started)} ({minutes(started)}) |")
    else:
        lines.append("Nothing.")
    if silent:
        lines += ["", "No answer from GitHub for: " + ", ".join(silent)]
    lines += ["", "## Waiting for a slot", ""]
    if waiting:
        lines += ["| No. | Agent | Purpose | Waits with | Since |", "|---|---|---|---|---|"]
        for number, (who, what, purpose, since) in enumerate(waiting, 1):
            lines.append(f"| {number} | {cell(who)} | {linked(purpose)} | {linked(what)} "
                         f"| {clock(since)} ({minutes(since)}) |")
    else:
        lines.append("Nobody.")
    lines += ["", "Only those who wait with `wait-idle.sh` show up in the waiting list. "
              "A build of blueprints, camunda8-adapter or business-cockpit-camunda8-adapter takes both slots.", ""]
    return "\n".join(lines)


def main():
    arguments = [a for a in sys.argv[1:] if a != "--once"]
    once = "--once" in sys.argv
    target = os.path.abspath(arguments[0] if arguments
                             else os.path.join(os.path.dirname(ROOT), "BUILD-QUEUE.md"))
    lock = open("/tmp/vanillabp-build-queue.lock", "w")
    if not once:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except OSError:
            sys.exit("build-queue.py is running already")
    asked, runs, silent = 0.0, [], []
    while True:
        if time.time() - asked >= GITHUB_SECONDS:
            runs, silent = running_builds()
            asked = time.time()
        with open(target + ".tmp", "w") as f:
            f.write(render(waiters(), runs, silent, asked, turns()))
        os.replace(target + ".tmp", target)
        if once:
            return
        time.sleep(QUEUE_SECONDS)


if __name__ == "__main__":
    main()

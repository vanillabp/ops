#!/usr/bin/env python3
"""Writes a Markdown page with the running CI builds and who waits for a free slot.

It only reads: the queue bin/wait-idle.sh keeps under /tmp, the Claude session files for
the names of the agents, and the runs on GitHub. No agent has to report anything.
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
QUEUE = os.environ.get("WAIT_IDLE_TURN_FILE", "/tmp/vanillabp-ci-turn") + ".queue"
ZONE = ZoneInfo("Europe/Vienna")
QUEUE_SECONDS = 20
GITHUB_SECONDS = 120
SLOTS = 2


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


def running_builds():
    """Returns the queued and running runs, and the repositories GitHub gave no answer for."""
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
            if run["status"] in ("queued", "in_progress"):
                runs.append((repo, run))
    return runs, silent


def render(waiting, runs, silent, asked):
    lines = ["# Build queue", "",
             f"As of {clock(time.time())}, GitHub last asked at {clock(asked)}.", ""]
    repos = {repo for repo, _ in runs}
    used = sum(2 if repo.endswith("/blueprints") else 1 for repo in repos)
    lines += [f"## Running ({min(used, SLOTS)} of {SLOTS} slots taken)", ""]
    if runs:
        lines += ["| Repository | Purpose | Workflow | Branch | Status | Since |",
                  "|---|---|---|---|---|---|"]
        for repo, run in sorted(runs, key=lambda r: r[1]["run_started_at"]):
            started = datetime.strptime(run["run_started_at"], "%Y-%m-%dT%H:%M:%SZ")
            started = started.replace(tzinfo=timezone.utc).timestamp()
            status = "running" if run["status"] == "in_progress" else "queued on GitHub"
            # the title of the pull request, or the subject of the commit which was pushed
            lines.append(f"| {cell(repo.split('/')[1])} | {cell(run.get('display_title') or '-')} "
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
            lines.append(f"| {number} | {cell(who)} | {cell(purpose)} | {cell(what)} "
                         f"| {clock(since)} ({minutes(since)}) |")
    else:
        lines.append("Nobody.")
    lines += ["", "Only those who wait with `wait-idle.sh` show up in the waiting list. "
              "A blueprints build takes both slots.", ""]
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
            f.write(render(waiters(), runs, silent, asked))
        os.replace(target + ".tmp", target)
        if once:
            return
        time.sleep(QUEUE_SECONDS)


if __name__ == "__main__":
    main()

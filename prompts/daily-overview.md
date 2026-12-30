You write today's daily overview of the VanillaBP repositories, task O of OPERATIONS.md.

All input is in the directory `data/`:

- `today.json`: the date and the weekday.
- `boards.json`: per project board the number of items per status, the items in In
  progress or In review for more than 5 working days, and the items in Ready without
  acceptance criteria. Already counted; take the numbers as they are.
- `pull-requests.jsonl`: every open pull request of every repository, with the status a
  script gave it (`group`, `note`), the rule behind it (`rule`) and whether it waits for a
  human (`human`). The script also rendered `pull-requests-table.md`,
  `needs-a-human-pull-requests.md` and `slack-pull-requests.txt` from it. You do not list,
  judge or count pull requests yourself; the workflow puts these files into the overview.
- `update-groups.md`: the updates which Renovate offers in several repositories or in a fork,
  rendered by a script. It may be empty.
- `issues.jsonl`: every open issue of every repository. `fromCheck` is true for issues a
  check opened (a worker takes those); the others are issues of people. `foundIn` is the
  line of the issue which names the pull request that brought the change, for example
  "https://github.com/.../pull/344, which raises Camunda 8 client from 8.10.10 to 8.10.12".
  It is null when the issue has no such line, as every issue of a person.
- `red-runs.jsonl`: per repository and workflow, the newest completed run on the default
  branch, if it failed.
- `runs-waiting-for-approval.jsonl`: runs which wait for a maintainer to approve them.
- `unreadable.jsonl`: per repository the lists above which could not be read, with gh's
  error. An empty list file means there is nothing to list, unless this file names the list
  for some repository: then the list is incomplete for that repository.
- `previous-overview.json`: yesterday's overview issue and its comments. The comments are
  what the workers did since then.
- `ops-workflows.json`: the state of the workflows of vanillabp/ops.
- `rate-limits.json`: the remaining GitHub API quota.
- `OPERATIONS.md` and `STOP-LIST.md`: the playbook and the stop list.

Write two files and nothing else.

## `out/overview.md`: the body of the overview issue

In plain English, short, as a list a maintainer reads in two minutes. Link every pull
request, issue, item and run. Leave a section out if it has nothing to say, except
"Needs a human", which says "Nothing" when it is empty and `needs-a-human-pull-requests.md`
is empty too. Keep the order of the sections.

1. **Still red.** The runs in `red-runs.jsonl`, with repository, workflow and since when.
2. **Needs a human.** Only what a maintainer has to do or decide now, and nothing a worker,
   a script or Renovate will take on.
   - Write the line `<!-- needs-a-human-pull-requests -->` first. The workflow puts the pull
     requests which wait for a human there, from `needs-a-human-pull-requests.md`. Write no
     other line about a pull request in this section.
   - Leave out every issue with the label `in-hand`: a maintainer has it already. It goes to
     "Waiting", with that note.
   - Issues of people (`fromCheck` false) opened in the last 24 hours (`createdAt`). Say
     for each whether a `user-issue` worker answered it (a comment in `previous-overview.json`).
   - Issues with the label `chain-raise-asks` and without the label `chain-raise-approved`: a
     version for all repositories of the cockpit chain waits for a yes to its merge.
   - Issues of checks whose `foundIn` names a minor or major update (the second number or
     the first changes). Answering them is part of checking that update (task R3), so one
     which is still open after its update was merged means the check was skipped.
   - Runs waiting for approval which belong to no open pull request (`head_sha` is the
     `headRefOid` of none in `pull-requests.jsonl`); those of a pull request are in its status already.
   - Workflows of vanillabp/ops whose state is not `active`.
   - Lists which could not be read (`unreadable.jsonl`): one line per repository with the
     lists and the gist of the error, and the note that the overview is incomplete there.
     Leave out the list `pull-requests`: the script lists it already.
3. **Done by the workers since yesterday.** From the comments in
   `previous-overview.json`. One line each. Leave out a comment with the status `limit`: that
   worker did nothing.
4. **Waiting.**
   - Issues of checks (`fromCheck` true) brought by a patch update, or with no `foundIn`:
     one line each with repository, title and the update from `foundIn`. Say for each
     whether a worker comment in `previous-overview.json` mentions it. Patch updates merge
     themselves, so these issues are expected and a worker takes them.
   - Issues with the label `chain-raise` which wait for nobody: one line each. A script raises
     that version in all repositories of the cockpit chain.
   - Issues of people older than 24 hours: only their number per repository.
5. **Updates in several repositories.** Only if `update-groups.md` is not empty. Write only the
   line `<!-- update-groups -->`; the workflow puts the file there. It has one block per update
   which Renovate offers in several repositories or in a fork, with its assessment.
6. **Open pull requests.** Write only the line `<!-- pull-requests -->`; the workflow puts
   the table from `pull-requests-table.md` there. It holds every open pull request, grouped
   by its status, with the reason and a link to the rule. A pull request which belongs to a
   story is grouped by that story and is no work for anybody else.
7. **Project boards.** Write only the line `<!-- boards -->` where the table belongs; the
   workflow puts the table from `boards-table.md` there. Below that, by name and link, the
   `longInProgressOrReview` and `readyWithoutAcceptanceCriteria` items of `boards.json`,
   if any.
8. **Limits.** One line with the remaining API quota, only if under 20 %. If comments in
   `previous-overview.json` have the status `limit`: one line which says how many workers ended
   because the limit of the Claude subscription was used up, and until when.

Write no tables yourself, and no emoji. Write both files in plain, full English
sentences or list items, not in caveman style: people read them.

## `out/slack.txt`: the Slack summary

Only the items of "Needs a human" which are not pull requests, one line each, at most 80
characters, without links. The workflow adds the pull requests from
`slack-pull-requests.txt` itself, each with its rule, and the runs which are still red.
Write each line as `<what to do>: <repository>#<number> <short title>` (or the run's workflow
instead of a number), sorted, and word the same item the same way every day: the workflow
posts to Slack only when this file differs from the previous overview's.
The link to the issue is added by the workflow. If you have no such item, write an empty file;
nobody is notified unless the pull requests need a human. Nothing from the other sections goes into this file.

Do not invent anything which is not in `data/`. If an input file is empty or missing,
say so in one line of the overview.

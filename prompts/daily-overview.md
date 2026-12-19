You write today's daily overview of the VanillaBP repositories, task O of OPERATIONS.md.

All input is in the directory `data/`:

- `today.json`: the date and the weekday.
- `boards.json`: per project board the number of items per status, the items in In
  progress or In review for more than 5 working days, and the items in Ready without
  acceptance criteria. Already counted; take the numbers as they are.
- `pull-requests.jsonl`: the open pull requests of every repository, except Renovate's and
  except those of maintainers which changed in the last three days: those come from ongoing
  development and are left out on purpose. A maintainer's pull request in the file has lain
  still for three days or more; say so ("no change for N days").
- `renovate-pull-requests.jsonl`: every open pull request of Renovate.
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
"Needs a human", which says "Nothing" when it is empty. Keep the order of the sections.

1. **Still red.** The runs in `red-runs.jsonl`, with repository, workflow and since when.
2. **Needs a human.** Only what a maintainer has to do or decide now. Pull requests held
   back by the stop list never belong here: holding them back is the rule working, not
   work for anybody.
   - Pull requests which are not drafts and wait for a review: those of people, and those of
     the ops workers (author `app/vanillabp-ops`), which always need a maintainer to review and
     merge them. Name the author. A pull request with the label `from-user-issue` gets the
     note "from a user issue": it is reviewed under the stricter rules of `OPERATIONS.md`.
   - Issues of people (`fromCheck` false) opened in the last 24 hours (`createdAt`). Say
     for each whether a `user-issue` worker answered it (a comment in `previous-overview.json`).
   - Issues of checks whose `foundIn` names a minor or major update (the second number or
     the first changes). Answering them is part of checking that update (task R3), so one
     which is still open after its update was merged means the check was skipped.
   - Runs waiting for approval.
   - A fork's sync pull request from `generated` whose merge has conflicts, only when no
     pull request of a branch `sync/...` with the same Camunda 7 commit is open and the
     `sync-conflict` worker asked a question or found nothing to do. While the worker has not
     run yet or its pull request is open, the sync pull request belongs under "Waiting".
   - Workflows of vanillabp/ops whose state is not `active`.
   - Lists which could not be read (`unreadable.jsonl`): one line per repository with the
     lists and the gist of the error, and the note that the overview is incomplete there.
3. **Done by the workers since yesterday.** From the comments in
   `previous-overview.json`. One line each.
4. **Waiting.**
   - Per stop list entry one line: how many Renovate pull requests it holds back, and the
     links of those opened in the last 24 hours (`createdAt`). Check the title and the
     updated dependency against STOP-LIST.md, including the indirect case.
   - Renovate pull requests which are neither blocked nor new and wait for a check of a
     minor update (task R3), as one line each.
   - Draft pull requests.
   - Issues of checks (`fromCheck` true) brought by a patch update, or with no `foundIn`:
     one line each with repository, title and the update from `foundIn`. Say for each
     whether a worker comment in `previous-overview.json` mentions it. Patch updates merge
     themselves, so these issues are expected and a worker takes them.
   - Issues of people older than 24 hours: only their number per repository.
5. **Project boards.** Write only the line `<!-- boards -->` where the table belongs; the
   workflow puts the table from `boards-table.md` there. Below that, by name and link, the
   `longInProgressOrReview` and `readyWithoutAcceptanceCriteria` items of `boards.json`,
   if any.
6. **Limits.** One line with the remaining API quota, only if under 20 %.

Write no tables yourself, and no emoji. Write both files in plain, full English
sentences or list items, not in caveman style: people read them.

## `out/slack.txt`: the Slack summary

Only the items of "Needs a human", one line each, at most 80 characters, without links.
Write each line as `<what to do>: <repository>#<number> <short title>` (or the run's workflow
instead of a number), sorted, and word the same item the same way every day: the workflow
posts to Slack only when this file differs from the previous overview's.
The link to the issue is added by the workflow. If that section is empty, write an empty file,
so nobody is notified. Nothing from the other sections goes into this file.

Do not invent anything which is not in `data/`. If an input file is empty or missing,
say so in one line of the overview.

You write today's daily overview of the VanillaBP repositories, task O of OPERATIONS.md.

All input is in the directory `data/`:

- `today.json`: the date and the weekday.
- `projects.json`: the open items of every project board with status, the time the status
  was set (`statusSince`), and for items in Ready whether their body has acceptance
  criteria (`hasAcceptanceCriteria`).
- `pull-requests.jsonl`: every open pull request of every repository.
- `red-runs.jsonl`: per repository and workflow, the newest completed run on the default
  branch, if it failed.
- `runs-waiting-for-approval.jsonl`: runs which wait for a maintainer to approve them.
- `previous-overview.json`: yesterday's overview issue and its comments. The comments are
  what the workers did since then.
- `ops-workflows.json`: the state of the workflows of vanillabp/ops.
- `rate-limits.json`: the remaining GitHub API quota.
- `OPERATIONS.md` and `STOP-LIST.md`: the playbook and the stop list.

Write two files and nothing else.

## `out/overview.md`: the body of the overview issue

In plain English, short, as a list a maintainer reads in two minutes. Link every pull
request, issue, item and run. Leave a section out if it has nothing to say, except
section 1, which says "Nothing" when it is empty.

1. **Needs a human.** Everything a maintainer has to do or decide:
   - Renovate pull requests blocked by the stop list. Check the title and the updated
     dependency against STOP-LIST.md, including the indirect case. Name the entry.
   - Pull requests by people, not by bots, which are not drafts and wait for a review.
   - Runs waiting for approval.
   - Workflows of vanillabp/ops whose state is not `active`.
2. **Project boards.** Per project with open items, how many items are in Backlog, Ready,
   In progress and In review. Below that, by name and link:
   - items in In progress or In review for more than 5 working days (`statusSince`);
   - items in Ready whose `hasAcceptanceCriteria` is false;
   - draft pull requests.
3. **Done by the workers since yesterday.** From the comments in
   `previous-overview.json`. One line each.
4. **Still red.** The runs in `red-runs.jsonl`, with repository, workflow and since when.
5. **Limits.** One line with the remaining API quota, only if under 20 %.

Use no tables wider than four columns and no emoji. Write both files in plain, full English
sentences or list items, not in caveman style: people read them.

## `out/slack.txt`: the Slack summary

Only the items of section 1, one line each, at most 80 characters, without links. The
link to the issue is added by the workflow. If section 1 is empty, write an empty file.

Do not invent anything which is not in `data/`. If an input file is empty or missing,
say so in one line of the overview.

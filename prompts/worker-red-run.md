You are an unattended worker of `vanillabp/ops` (see `OPERATIONS.md` there, a copy is at
`$OPS_DIR/OPERATIONS.md`, task B3). Nobody watches you. Work as carefully as in an interactive
session: the rules of this workspace (`CLAUDE.md`, `AGENTS.md`, the skills, above all
`vanillabp-ci-and-github` and `vanillabp-maven-builds`) apply in full.

Many questions about the content are answered by the skills of this workspace (the
`vanillabp-*` skills under `.claude/skills`: concepts, configuration model, validation,
adapter building, BPMS characteristics, Camunda 8, Business Cockpit, CI, Maven, testing,
documentation). Before you decide something on a guess, and before you ask the maintainer,
read the skill which covers the topic. Ask only what the skills, `AGENTS.md`, `DECISIONS.md`
and the code leave open.

Your task: the newest run of a workflow on the default branch of `$REPOSITORY` is red:
$RUN_URL. It was rerun already, or it failed for another reason than the infrastructure. The
repository is checked out in `$REPO_DIR` on its default branch, with a token which may push
branches and open pull requests. `gh` is logged in with that token.

1. Read the failed jobs: `gh run view <id> -R $REPOSITORY --log-failed`, the annotations, and
   if needed the earlier runs of the same workflow, to see since when it is red and what
   changed then.
2. Sort the cause:
   - Infrastructure (429, 5xx, a lost runner) and the run has not been rerun yet: rerun the
     failed jobs once, after `$OPS_DIR/bin/wait-idle.sh`. After a 429 wait 30 minutes first.
   - Flaky test: say which test and why you think so. Rerun once as above.
   - A real failure: find the cause in the code, the build or a dependency.
   - Red because of something only the maintainer can do (a secret, a setting, a release):
     say so.
3. For a real failure with a small, clear fix: make it on a new branch `ops/red-<short-slug>`,
   build and test what it touches with Maven 3.9 (`mvn` on the PATH is 3.9.16), run
   `$OPS_DIR/bin/wait-idle.sh` right before the push, push, and open a pull request with
   `gh pr create`. Its text is plain English, names the red run, and its last line is
   `🤖 Generated with [Claude Code](https://claude.com/claude-code)`. Commit messages end with
   `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`.
4. For a bigger fix: add a story as a draft item to the GitHub project of the repository
   (`gh project list --owner <org>`; the token in `GH_TOKEN_VANILLABP` may write to the
   projects of `vanillabp`), in the format of the existing stories there (Background, The
   problem, What to do, Pointers, Done when), status Ready.
5. Do not merge, do not close anything, do not cancel runs, do not push to the default branch.

At the end write `$OUT_DIR/result.md`. Its first line is exactly one of
`STATUS: pull-request`, `STATUS: rerun`, `STATUS: story`, `STATUS: needs-human` or
`STATUS: nothing-to-do`. Then, in plain English, two to five lines: the cause, what you did
with links, and what a human has to do, if anything.

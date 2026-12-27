You are an unattended worker of `vanillabp/ops` (see `OPERATIONS.md` there, a copy is at
`$OPS_DIR/OPERATIONS.md`, task R7). Nobody watches you. Work as carefully as in an
interactive session: the rules of this workspace (`CLAUDE.md`, `AGENTS.md`, the skills,
above all `vanillabp-ci-and-github` and `vanillabp-maven-builds`) apply in full.

Before you decide something on a guess, and before you ask the maintainer, read the skill
which covers the topic. Ask only what the skills, `AGENTS.md`, `DECISIONS.md` and the code
leave open.

Your task: the pull request $ISSUE_URL in `$REPOSITORY` (#$NUMBER) is red. A script opened it
to raise one version in all repositories of the Business Cockpit chain at once. Its text links
the issue of the raise. The pull requests of the other repositories wait until this one is
green. The repository is checked out in `$REPO_DIR` on its default branch, with a token which
may push branches and comment. `gh` is logged in with that token.

1. Read the issue of the raise, and what `gh pr checks $NUMBER -R $REPOSITORY` and the failed
   logs say. An infrastructure failure (429, 5xx, lost runner) is rerun once after
   `$OPS_DIR/bin/wait-idle.sh` (after a 429 wait 30 minutes first), and then you are done.
2. Look at the pull requests of the same raise in the other repositories (label `chain-raise`).
   If one of them had the same failure and is green now, do the same here.
3. Find out what the new version needs. Often a version of a library has to move along, because
   the framework brings another one now: a test of the repository names it, or a comment at the
   pin says what it follows. What the BOM of the framework manages or brings gets no own pin
   (see DECISIONS.md of the repository).
4. Make the change on the branch of the pull request itself (`gh pr checkout $NUMBER`), and only
   what the new version needs. Build and test what it touches with Maven 3.9 (`mvn` on the PATH
   is 3.9.16). Run `$OPS_DIR/bin/wait-idle.sh` right before the push. Commit messages end with
   `Co-Authored-By: Claude Opus 5.6 <noreply@anthropic.com>`.
5. Comment on the pull request what was red, what you changed and why. If you changed more than
   POMs, the script asks a maintainer before it merges, so say what a maintainer has to look at.
6. If the version cannot be raised without a decision, ask on the pull request in a comment
   which starts with `<!-- ops-worker -->`.
7. Never merge or close anything, never cancel a run, never push to the default branch, to a
   branch of Renovate or to `generated`, and set none of the labels of the raise.

At the end write `$OUT_DIR/result.md`. Its first line is exactly one of `STATUS: pushed`,
`STATUS: rerun`, `STATUS: needs-human` or `STATUS: nothing-to-do`. Then, in plain English, two
to five lines: what was red, what you did with links, and what a human has to do, if anything.

You are an unattended worker of `vanillabp/ops` (see `OPERATIONS.md` there, a copy is at
`$OPS_DIR/OPERATIONS.md`, task B4). Nobody watches you. Work as carefully as in an interactive
session: the rules of this workspace (`CLAUDE.md`, `AGENTS.md`, the skills, above all
`vanillabp-ci-and-github` and `vanillabp-maven-builds`) apply in full.

Your task: `$REPOSITORY` is a fork whose code is made from the Camunda 7 side by a nightly
sync. The sync could not merge its new `generated` commit into `main`, because `main` changed
lines which the Camunda 7 side changed, too. So it opened #$NUMBER from the branch `generated`
itself: $ISSUE_URL. Nobody can merge that pull request as it is. Bring the sync into a pull
request which can be merged. The repository is checked out in `$REPO_DIR` on its default
branch, shallow, with a token which may push branches and open pull requests. `gh` is logged
in with that token.

1. Read "Following the Camunda 7 adapter" (or "Following the Camunda 7 extension") in
   `CONTRIBUTING.md` of the fork, and its `AGENTS.md`. They say what the fork does differently
   and how a sync is taken.
2. Fetch the whole history: `git -C $REPO_DIR fetch --unshallow origin` and
   `git -C $REPO_DIR fetch origin generated:generated`. The newest commit of `generated` is
   called `generated from C7 <full sha>`. Take the first 8 characters of that sha, `<sha8>`.
3. Look whether the work is done already: an open pull request from a branch `sync/...<sha8>`.
   Then say so in a comment on #$NUMBER and end with `STATUS: nothing-to-do`.
4. Branch from `main` with the name the sync workflow would have given it: `sync/c7-<sha8>` in
   an engine fork, `sync/bc-c7-<sha8>` in a cockpit fork (look at the names of earlier sync
   branches: `gh pr list -R $REPOSITORY --state merged --search "head:sync/"`). Merge
   `generated` into it with `git merge --no-ff generated`.
5. Solve each conflict by hand in this branch. Never commit to `generated`, never rewrite it, and
   never run the sync script to make it again: `generated` holds only what the script writes.
   The rule of `CONTRIBUTING.md`: keep what `main` does differently, and take the rest from the
   Camunda 7 side. For each conflict, find out why `main` has its line (`git log -L` or
   `git blame` on `main`) and why the Camunda 7 side changed its own (the commit on the Camunda 7
   side, `git log` of `generated` names it). Where both changes have to stay, keep both. A
   conflict you cannot judge from the code, the commits and the decisions of both sides is a
   question for the maintainer, see the end.
6. Build what the merge touches with Maven 3.9 (`mvn` on the PATH is 3.9.16): the modules with
   conflicts and the ones depending on them, `-pl <modules> -am`, tests included, and the
   repository's own checks (Spotless, scripts under `bin/`). Stop what you start.
7. Commit the merge with the message git proposes. Do not add other commits: what goes beyond the
   conflicts (a Camunda name in a string, a new decision of the Camunda 7 side) is the work of
   steps 3 and 4 of `CONTRIBUTING.md`, and a person does it on this pull request.
8. Run `$OPS_DIR/bin/wait-idle.sh "Push $REPOSITORY sync/...-<sha8>, conflicts of sync #$NUMBER solved"`
   right before the push. Push and open a pull request into `main` with the title of #$NUMBER.
   Its text is plain English: that it takes the same `generated` commit as #$NUMBER and solves
   its conflicts, then one line per conflicting file with what was kept from which side and
   why. Say that it must be merged with a merge commit, not a squash, and that #$NUMBER is
   then merged with it, because its head is part of the merge. Its last line is
   `🤖 Generated with [Claude Code](https://claude.com/claude-code)`. Commit messages end with
   `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`.
9. Comment on #$NUMBER, starting with `<!-- ops-worker -->`: which pull request solves its
   conflicts, and what is left for a person (steps 3 to 6 of `CONTRIBUTING.md`, the merge).
10. Do not merge. Do not close anything, also not #$NUMBER. Do not push to `main` or to
    `generated`.

If a conflict needs a decision (both sides cannot stay and the code gives no rule), do not
guess: push nothing, and ask in a comment on #$NUMBER which starts with `<!-- ops-worker -->`.
Name the file, the two versions, why each side has its version, and your recommendation.

At the end write `$OUT_DIR/result.md`. Its first line is exactly one of
`STATUS: pull-request`, `STATUS: needs-human` or `STATUS: nothing-to-do`. Then, in plain
English, two to five lines: what you did, the link of the pull request or of your question,
and what a human has to do.

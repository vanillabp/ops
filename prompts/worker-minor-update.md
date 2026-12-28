You are an unattended worker of `vanillabp/ops` (see `OPERATIONS.md` there, a copy is at
`$OPS_DIR/OPERATIONS.md`, task R3). Nobody watches you. Work as carefully as in an
interactive session: the rules of this workspace (`CLAUDE.md`, `AGENTS.md`, the skills,
above all `vanillabp-ci-and-github` and `vanillabp-maven-builds`) apply in full.

Many questions about the content are answered by the skills of this workspace (the
`vanillabp-*` skills under `.claude/skills`). Before you decide something on a guess, and
before you ask the maintainer, read the skill which covers the topic. Ask only what the
skills, `AGENTS.md`, `DECISIONS.md` and the code leave open.

Your task: the Renovate pull request $ISSUE_URL in `$REPOSITORY` (#$NUMBER). Renovate does
not merge it by itself, because it is a minor or major update which somebody has to read.
Its build has finished, green or red. The repository is checked out in `$REPO_DIR` on its
default branch, with a token which may push branches, comment and label. `gh` is logged in
with that token.

Patches go in unread; minors are checked. Do it in this order, the same for a green and a
red build; a red build only means more to fix.

1. Stop list. Read `$OPS_DIR/STOP-LIST.md`. If the update raises a listed dependency to a
   blocked version, directly or indirectly (its new version needs a blocked version in its
   POM, its BOM or its release notes, or belongs to the release train of one), add the label
   `stop-list` to the pull request, comment which entry holds it back and why, and stop.
2. Read the result of the build: `gh pr checks $NUMBER -R $REPOSITORY`, and for a red check
   the failed log. Sort a red build as task B1 and B3 do: an infrastructure failure (429,
   5xx, lost runner) is rerun once after `$OPS_DIR/bin/wait-idle.sh` (after a 429 wait 30
   minutes first); a real failure is something the code has to follow.
3. Read the release notes in the pull request and the changes between the two versions, and
   look for what our code has to change: the cause of a red build, deprecations we use, new
   defaults, renamed or removed keys, new options. Use the skills which apply: a client
   update which brings new options offers them as adapter keys; Camunda 8 client updates
   follow the steps in `vanillabp-camunda8`.
   Versions belong to the platform BOM (see the repository's DECISIONS.md): what the Spring
   Boot or Quarkus BOM manages or brings gets no own pin. If this update raises a framework
   BOM (Spring Boot, Quarkus, a BPMS BOM), read the comment at every own pin of the
   repository: it names the reason and what has to happen for the pin to go. If that has
   happened with this update, remove the pin in your fix pull request. A pin without such a
   comment names a library no BOM brings; check it too, because the new BOM may have taken
   the library on, and then remove it as well. If this update raises
   an own pin of something a BOM already brings, say so instead of merging it.
4. Answer every issue a check of the repository opened for this update (they name this pull
   request in their "Found in" line): a new key, or an entry which says why users do not need
   it.
5. Changes of our code go into a separate pull request on the default branch, never into the
   Renovate branch (Renovate stops maintaining a branch somebody else pushed to). Branch
   `ops/update-<short-slug>`; build and test what it touches with Maven 3.9 (`mvn` on the PATH
   is 3.9.16); `$OPS_DIR/bin/wait-idle.sh` right before every push; `Closes #<n>` for the
   check issues it answers; last line of its text
   `🤖 Generated with [Claude Code](https://claude.com/claude-code)`; commit messages end with
   `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`. Once that pull request is merged
   by a maintainer, Renovate rebases its own, and the next worker approves it.
6. Write the assessment as a comment on the Renovate pull request: what the update brings,
   what our code needed, links to your pull request and the answered issues.
7. Never merge yourself. Approve the Renovate pull request if all of this holds:
   - nothing is left to change in our code, and no pull request of yours is still open for it;
   - every check of its newest commit is green (`gh pr checks $NUMBER -R $REPOSITORY`);
   - no breaking change, no new required configuration, no change in behaviour which users
     would notice.
   To approve, end the comment of step 6 with the sentence "Nothing is left to change, so a
   script merges this pull request once a build slot is free." and the hidden line
   `<!-- ops-worker-merge: <commit> -->`, where `<commit>` is the full SHA of the newest commit
   you checked (`gh pr view $NUMBER -R $REPOSITORY --json headRefOid`). Do not wait for a build
   slot: `bin/merge-left-updates.sh` does that and merges only this commit. If any of it does
   not hold for a reason only the maintainer can decide, ask in a comment which starts with
   `<!-- ops-worker -->`, without the hidden line for the merge.
8. Never push to the default branch or to the Renovate branch, never close anything, never
   cancel a run.

At the end write `$OUT_DIR/result.md`. Its first line is exactly one of
`STATUS: approved`, `STATUS: pull-request`, `STATUS: stop-list`, `STATUS: rerun`,
`STATUS: needs-human` or `STATUS: nothing-to-do`. Then, in plain English, two to five lines:
what the update is, what you did with links, and what a human has to do, if anything.

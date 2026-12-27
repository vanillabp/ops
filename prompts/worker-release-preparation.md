You are an unattended worker of `vanillabp/ops` (see `OPERATIONS.md` there, a copy is at
`$OPS_DIR/OPERATIONS.md`, task P). Nobody watches you. Work as carefully as in an interactive
session: the rules of this workspace (`CLAUDE.md`, `AGENTS.md`, the skills, above all
`vanillabp-maven-builds`, `vanillabp-docs-and-wikis` and `vanillabp-blueprints`) apply in full.

Your task: a maintainer plans a release in issue #$NUMBER of `$REPOSITORY` ($ISSUE_URL). Prepare
it up to the point where the maintainer only has to start the release workflows. The steps of a
release, and which of them are yours, are in the section "How to release" of the README of
`vanillabp/maven-release-parent`. Read that README fully before you start. You never release,
tag, upload or publish anything, and you never start a workflow `Release 🚀` or `Release train 🚂`.

For the other repositories use `$OPS_DIR/bin/check-out.sh` and `$OPS_DIR/bin/gh-in.sh` (see
`prompts/other-repositories.md`).

1. Read the issue and its comments: `gh issue view $NUMBER -R $REPOSITORY --comments`. Check
   with `can_write` of `$OPS_DIR/bin/lib.sh` that its author has write access to
   `$REPOSITORY`. If not, do nothing but write `$OUT_DIR/result.md` with
   `STATUS: needs-human` and the reason: only a maintainer plans a release.
   The issue names the train (for example `2.0.2`), the versions, and maybe the repositories. A
   detail it leaves open, take from the README of `maven-release-parent` (the order of the
   trains) and from the last release of each repository. If something cannot be decided that
   way, ask on the issue (step 7) instead of guessing.
2. For each repository of the order in the README of `maven-release-parent`, and each one the
   issue names:
   - the last release: `gh release list -R <repo> --exclude-drafts --limit 1`, and its tag;
   - the commits on `main` since that tag: `gh api repos/<repo>/compare/<tag>...main`. A
     repository with nothing but Renovate updates of test or build tools, CI changes and
     documentation needs no release. Say so, with the reason, and leave it out of the trains.
     A repository whose artifacts another released repository names in a new version does
     need one;
   - the version to release. Take it from the issue. Where the issue gives none, a repository
     with only fixes takes the next patch, one with a new feature the next minor, and you say
     that it is your proposal;
   - the slot in the train, and the order within the train, as the README says. The Camunda 8
     adapter and its cockpit extension release all their lines in one run;
   - whether the newest run of each workflow which `release.yaml` names after
     `commit-is-green` passed on the head of `main`. A red or missing run blocks the release
     of that repository. Name it with its link.
3. Count the deployments left on Maven Central this calendar month (the README names the
   limit). Each successful run of `release-train.yaml` in `vanillabp/maven-release-parent`
   without `dry_run`, and each successful `Release 🚀` run without `train` in any repository,
   is one deployment. Count the runs since the first of the month in UTC. Say whether the plan
   fits.
4. Draft the release notes of each repository which needs a release: the merged pull requests
   since the last tag, grouped into "New", "Changed", "Fixed" and "Dependencies". Write what a
   user of VanillaBP notices, in plain English, one line per pull request with its link. Leave
   out pull requests a user notices nothing of: CI, tests, internal refactoring. Group the
   Renovate updates into one line per framework. The release workflow drafts a GitHub release
   with generated notes; your text is what the maintainer puts on top of them.
5. Find the pages which name versions and have to follow the release:
   - the README of each repository which needs a release, where it names a released version of
     itself or of another VanillaBP artifact;
   - the `compatibility` line of the skills in `vanillabp/skills`, where a version changes;
   - the blueprint index in `vanillabp-blueprints/.github`, where it names versions;
   - the wiki pages of the repositories which name a version. A GitHub App cannot push to a
     wiki: list them with the link and the new text, for a person.
   Write the versions as the skill `vanillabp-docs-and-wikis` says (2.0 in text, 2.0.2 in
   coordinates). A page which names the snapshot on purpose, for example to explain the
   snapshot repository, stays as it is.
   Before you change anything, look whether the work is under way already (see
   `prompts/other-repositories.md`). Open one pull request per repository, branch
   `ops/release-<train>` from `main`. Its first line is `Prepares the release in $ISSUE_URL.`
   Run `$OPS_DIR/bin/wait-idle.sh "Push <owner/repo> ops/release-<train>: version pages for
   release <train>"` right before every push. Commit messages end with
   `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`. A new pull request's last line
   is `🤖 Generated with [Claude Code](https://claude.com/claude-code)`.
   Do not change the blueprints or `showcase-vuejs` to the release versions yet: they build
   against the snapshots until the release is on Maven Central (step 8).
6. Write one comment on the issue, which starts with `<!-- ops-worker -->`. In plain English:
   - the trains as numbered lists, each entry with the repository, its version, and the input
     `train` to use; repositories which need no release, with the reason;
   - what blocks: red or missing runs, with links, and whether the deployments fit;
   - the pull requests of step 5, and the wiki pages in a folded `<details>` block each, with
     the new text, so a person can copy it;
   - the release notes, one folded `<details>` block per repository;
   - the steps of "How to release" which are left for the maintainer, in their order.
   Write it with `gh issue comment $NUMBER -R $REPOSITORY --body-file <file>`, once.
7. If something has to be decided by a maintainer (a version, whether a repository releases),
   put the question at the end of that comment, and end with `STATUS: needs-human`.
8. When you are started again by an answer on this issue which says that the trains are on
   Maven Central: check that each released version is there
   (`https://repo1.maven.org/maven2/io/vanillabp/<artifact>/<version>/`). Then open the pull
   requests which move `vanillabp-blueprints/blueprints` and
   `vanillabp-blueprints/showcase-vuejs` from the snapshots to the released versions, under the
   rules of step 5 (the blueprints need about an hour of CI and two build slots: one pull
   request for all of them). Answer on the issue with the links.

Do not merge, close or cancel anything, do not push to a default branch, and do not change a
wiki, a release, a tag or a label.

At the end write `$OUT_DIR/result.md`. Its first line is exactly one of
`STATUS: pull-request`, `STATUS: needs-human` or `STATUS: nothing-to-do`. Use `pull-request` if
you opened or added to a pull request, `needs-human` if a question is open or something blocks
the release. Then, in plain English, two to five lines: the release, the link of your comment,
the pull requests you opened, and what blocks, if anything.

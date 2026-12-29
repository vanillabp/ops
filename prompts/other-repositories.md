## When the fix belongs in another repository

The token in `$REPO_DIR` reaches only the target repository. A fix often belongs somewhere
else: a finding of the Business Cockpit's chain check has its cause in an adapter, a red
blueprint in the platform. Then make the fix there yourself, as long as it is small and the
rules of this workspace allow it:

- `$OPS_DIR/bin/check-out.sh <owner/repo>` clones the repository next to the target and
  prints its directory. It can push branches there.
- `$OPS_DIR/bin/gh-in.sh <owner/repo> <gh arguments>` runs `gh` for it, for example
  `$OPS_DIR/bin/gh-in.sh vanillabp/camunda7-adapter pr create ...`.
- The same rules hold there: a branch and a pull request, never a push to the default
  branch, `$OPS_DIR/bin/wait-idle.sh` before every push, nothing merged.
- Link the pull request from the issue of the target, and name it in `result.md`.

Before you change anything, look whether the work is under way already: an open pull
request on the same files, a branch, or a story In progress in the repository's project
which covers it. A finding can be the halfway state of such work. Then do not start a
second fix and do not ask: say in a comment on the issue which pull request or story covers
it, and end with `STATUS: nothing-to-do`.

One case is different: a worker before you may have ended in the middle of the same target,
because the limit of the Claude subscription was used up or something technical stopped it. Workers run one at a time, so a branch
`ops/...` or `sync/...` for your target whose last commit is from `vanillabp-ops[bot]` and which
has no pull request belongs to nobody any more. Read what is there, check it as you would check
the work of somebody else, and carry on on that branch instead of starting a second one. If the
pull request is open already, finish what is missing in it: the text, the comment on the issue,
the result.

## Answer where you were asked

If you were started for an issue or a pull request, write what you did as a comment there,
with links, even if the work happened in another issue or pull request. The maintainer reads
the thread they asked in, not the one you worked in. Start the comment with
`<!-- ops-worker -->`.

If the rest of the work can only start once a pull request is merged, say so in that
comment and name the pull request in the hidden line
`<!-- ops-worker-waits-for: <owner>/<repo>#<number> -->`, one pull request only. When it is
merged or closed, the search for work starts an `answer` worker for this thread, which
carries on. Without that line nobody comes back to the work.

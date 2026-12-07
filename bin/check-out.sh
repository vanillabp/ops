#!/bin/bash
# check-out.sh <owner/repo>: for a worker whose fix belongs in a repository other than its
# target, for example the adapter where a finding of the cockpit's chain check has its cause.
# Clones that repository next to the target, inside the workspace, with the token of its
# organization, so the worker may push branches and open pull requests there under the same
# rules as in the target. Prints the directory. For gh in that repository use
# bin/gh-in.sh <owner/repo> <gh arguments>.
set -euo pipefail
. "$(dirname "$0")/lib.sh"
repo=${1:?owner/repo}
dir="$(dirname "${REPO_DIR:?}")/${repo#*/}"
if [ ! -d "$dir/.git" ]; then
  git clone -q "https://x-access-token:$(token_for "$repo")@github.com/$repo.git" "$dir"
  git -C "$dir" config user.name "vanillabp-ops[bot]"
  git -C "$dir" config user.email "364468302+vanillabp-ops[bot]@users.noreply.github.com"
fi
echo "$dir"

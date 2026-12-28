#!/bin/bash
# Says that a maintainer, or an agent who works for one, has an issue or pull request already, so
# the daily overview and Slack do not ask for it any more. See "Workers" in OPERATIONS.md.
#
#   bin/in-hand.sh <owner/repo>#<number>
#
# Runs with the login of the caller (gh auth), who needs write access to the repository.
set -euo pipefail
target=${1:?Usage: in-hand.sh <owner/repo>#<number>}
repo=${target%#*} number=${target##*#}
# an error is the normal case here: the label exists already
gh label create in-hand -R "$repo" --color 0E8A16 \
  --description "A maintainer has this already, no need to ask for it" >/dev/null 2>&1 || true
# the same call for an issue and a pull request
gh api "repos/$repo/issues/$number/labels" -f 'labels[]=in-hand' >/dev/null
echo "$target is marked as in hand."

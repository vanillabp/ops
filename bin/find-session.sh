#!/bin/bash
# find-session.sh <repo> <number>: prints the Claude session the newest question of the thread
# was asked in ("<run id>/<session id>", from <!-- claude-session: ... --> in the issue or pull
# request body or in a comment of the bot), or nothing.
set -uo pipefail
. "$(dirname "$0")/lib.sh"
repo=${1:?repo} number=${2:?number}
{
  gh_as "$repo" api "repos/$repo/issues/$number" \
    --jq 'select(.user.login == "vanillabp-ops[bot]") | {at: .created_at, body: (.body // "")}'
  gh_as "$repo" api "repos/$repo/issues/$number/comments?per_page=100" \
    --jq '.[] | select(.user.login == "vanillabp-ops[bot]") | {at: .created_at, body}'
} 2>/dev/null \
  | jq -rs '[.[] | {at, s: ((.body | capture("<!-- claude-session: (?<s>[0-9]+/[0-9a-f-]+) -->")? | .s) // null)}
             | select(.s)] | max_by(.at) | .s // empty'

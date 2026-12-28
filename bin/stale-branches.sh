#!/bin/bash
# Task C of OPERATIONS.md: lists the stale branches of all repositories as markdown, for the
# weekly report. It deletes nothing: that waits for a maintainer's yes.
#
# A branch is stale if its last commit is older than 14 days and no pull request of it is open.
# The branches which live on without a pull request are left out: the default branch, 'generated'
# of the forks, 'gh-pages', and 'release/*', which holds the state of a release.
set -uo pipefail
. "$(dirname "$0")/lib.sh"

before=$(date -u -d '-14 days' +%FT%TZ)
query='query($owner: String!, $name: String!, $endCursor: String) {
  repository(owner: $owner, name: $name) {
    defaultBranchRef { name }
    refs(refPrefix: "refs/heads/", first: 100, after: $endCursor) {
      pageInfo { hasNextPage endCursor }
      nodes {
        name
        target { ... on Commit { committedDate } }
        open: associatedPullRequests(states: OPEN) { totalCount }
        last: associatedPullRequests(last: 1) { nodes { number state url } }
      }
    }
  }
}'

total=0
list=""
unread=""
for repo in $(repos); do
  if ! branches=$(gh_as "$repo" api graphql --paginate -F owner="${repo%/*}" -F name="${repo#*/}" -f query="$query" 2>/dev/null \
      | jq -r --arg repo "$repo" --arg before "$before" '
          .data.repository | .defaultBranchRef.name as $default | .refs.nodes[]
          | select(.name != $default and .open.totalCount == 0 and .target.committedDate < $before)
          | select(.name | test("^(generated|gh-pages|release/.*)$") | not)
          | "  - `\(.name)`, last commit \(.target.committedDate[0:10]), "
            + (.last.nodes[0] as $pr | if $pr then "[#\($pr.number)](\($pr.url)) \($pr.state | ascii_downcase)"
               else "no pull request" end)'); then
    unread+="${unread:+, }$repo"
    continue
  fi
  [ -n "$branches" ] || continue
  count=$(wc -l <<< "$branches")
  total=$((total + count))
  list+="- [$repo](https://github.com/$repo/branches/stale): $count"$'\n'"$branches"$'\n'
done

if [ "$total" -eq 0 ]; then
  echo "- none"
else
  echo "<details><summary>$total branches without an open pull request, last commit older than 14 days</summary>"
  echo
  printf '%s' "$list"
  echo
  echo "</details>"
  echo
  echo "Answer here which of them may be deleted."
fi
if [ -n "$unread" ]; then
  echo
  echo "- Could not be read: $unread"
fi

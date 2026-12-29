#!/bin/bash
# Task R8 of OPERATIONS.md: puts the assessment which an update-group worker wrote onto the pull
# requests of its group. The first one, the lead, gets the text, every other one a link to it. The
# hidden line in each comment tells update-groups.sh that the pull request is covered.
#
#   post-group-assessment.sh <group.json> <assessment.md>
set -uo pipefail
. "$(dirname "$0")/lib.sh"
group=${1:?group file}
text=${2:?assessment file}
if ! [ -s "$group" ] || ! [ -s "$text" ]; then
  summary "No assessment to post."
  exit 0
fi

repo=$(jq -r .lead.repository "$group")
number=$(jq -r .lead.number "$group")
name=$(jq -r .name "$group")
versions=$(jq -r '.lead.url as $lead | .pullRequests[] | select(.url == $lead) | .versions' "$group")
comment=$(gh_as "$repo" api "repos/$repo/issues/$number/comments" -f body="$(cat "$text")" --jq '"\(.id) \(.html_url)"') || exit 1
read -r id url <<< "$comment"
# the marker names the versions of that pull request, so a later version is judged again
marker() { echo "<!-- ops-update-group: $url $1 -->"; }

failed=0
gh_as "$repo" api -X PATCH "repos/$repo/issues/comments/$id" -f body="$(printf '%s\n\n%s' "$(cat "$text")" "$(marker "$versions")")" >/dev/null || failed=1
summary "Assessment of $name: $url"
while read -r repo number versions; do
  gh_as "$repo" api "repos/$repo/issues/$number/comments" >/dev/null \
    -f body="$(printf 'The same update is open in other repositories too, or this repository is a fork. It is judged once for all of them: %s\n\n%s' "$url" "$(marker "$versions")")" \
    || { echo "::warning::No comment on $repo#$number"; failed=1; }
done < <(jq -r '.lead.url as $lead | .pullRequests[] | select(.url != $lead) | "\(.repository) \(.number) \(.versions)"' "$group")
exit $failed

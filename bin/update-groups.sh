#!/bin/bash
# Task R8 of OPERATIONS.md: looks at the open Renovate pull requests of all repositories together,
# the forks included, and prints one JSON line per update which has to be judged once for all of
# them: it has pull requests in more than one repository, or one in a fork.
#
#   update-groups.sh              asks GitHub for the pull requests. Fails if one repository gives
#                                 no answer, because a group would look smaller than it is
#   update-groups.sh <file>       takes them from a file of pr-status.sh, one JSON line each, with
#                                 the fields repository and fork
#
# Two pull requests belong together if they raise the same package, or if Renovate gave them the
# same branch, which it names after its group. Left out are the ones somebody else has already:
# held back by ops-hold, part of a chain raise (R7), a draft, and an update which Renovate or R2
# merges. One held back by the stop list stays in: it is a decision which the other repositories
# may lack. A group in which all are held back is left out.
#
# Each line: name, packages, lead (the pull request the assessment goes to), id (changes when a
# pull request joins or leaves or raises another version), settled (no build of the group runs),
# assessment (the link of the newest one which covers every pull request of the group at the
# versions it raises now, or null) and pullRequests.
set -uo pipefail
. "$(dirname "$0")/lib.sh"

if [ -n "${1:-}" ]; then
  raw=$(cat "$1") || exit 1
else
  raw=""
  for repo in $(repos); do
    fork=false
    is_fork "$repo" && fork=true
    list() {
      gh_as "$repo" pr list -R "$repo" --state open --limit 100 \
        --json number,title,url,author,isDraft,createdAt,headRefName,headRefOid,body,labels,mergeStateStatus,statusCheckRollup,comments \
        --jq ".[] | . + {repository: \"$repo\", fork: $fork}" 2>/dev/null
    }
    # once more after a failure, as in pr-status.sh
    prs=$(list || list) || { echo "The pull requests of $repo could not be read." >&2; exit 1; }
    raw+="$prs"$'\n'
  done
fi

groups=$(jq -s -c --arg day_ago "$(date -u -d '-1 day' +%FT%TZ)" "$pr_conditions"'
def packages: [(.body // "") | split("\n")[] | capture("^\\| \\[(?<p>[^\\]]+)\\]").p] | unique;
def raises: [(.body // "") | split("\n")[]
  | capture("^\\| \\[(?<p>[^\\]]+)\\].*?`(?<from>[^`]+)` → `(?<to>[^`]+)`") | "\(.p) \(.from) → \(.to)"] | unique;
# Renovate, or R2 a day later, merges it without anybody reading it
def merges_itself: renovate_merges_it and (checks_running or left_by_renovate($day_ago) or (.createdAt >= $day_ago and (checks_red | not)));
# the versions it goes to, as one word: Renovate may raise them later in the same pull request
def versions: [(.body // "") | split("\n")[] | capture("^\\| \\[.*→ `(?<to>[^`]+)`").to]
  | unique | join(",") | gsub("[^A-Za-z0-9.,_+-]"; "") | if . == "" then "-" else . end;
# the newest comment of the app which names an assessment for these versions, and that link
def judged: versions as $versions | [(.comments // [])[] | select(.author.login == "vanillabp-ops")
  | .url as $comment | .body
  | capture("<!-- ops-update-group: (?<link>https://github\\.com/[A-Za-z0-9_./-]+#issuecomment-[0-9]+) (?<versions>[^ ]+) -->")
  | select(.versions == $versions) | {link, comment: $comment}] | last;

[.[] | select(by_renovate and (.isDraft | not) and (is_chain_update | not)
              and (has_label("ops-hold") | not) and (merges_itself | not))]
| sort_by(.repository, .number)
| reduce .[] as $pr ([]; ($pr | packages + ["branch " + .headRefName]) as $keys
    | (map(select(any(.keys[]; IN($keys[]))))) as $same
    | map(select(any(.keys[]; IN($keys[])) | not))
      + [{keys: ([$same[].keys[]] + $keys | unique), prs: ([$same[].prs[]] + [$pr])}])
| .[] | .prs
| select((map(.repository) | unique | length) > 1 or any(.[]; .fork))
# all of them held back: the decision exists, and every repository has it
| select(all(.[]; has_label("stop-list")) | not)
| (sort_by(.fork, .createdAt)[0]) as $lead
| ([.[] | packages[]] | group_by(.) | sort_by(-length, .[0]) | map(.[0])) as $packages
| map(. + {judged: judged}) as $all | ([$all[].judged.link] | unique) as $links
| {name: ($packages[0] // ($lead.headRefName | ltrimstr("renovate/"))), packages: $packages,
   lead: {repository: $lead.repository, number: $lead.number, url: $lead.url},
   settled: all(.[]; checks_running | not),
   assessment: (if ($links | length) == 1 then $links[0] else null end),
   comments: [$all[].judged.comment // empty],
   pullRequests: (sort_by(.repository, .number) | map({repository, number, title, url, fork, headRefName,
     raises: raises, versions: versions, stopList: has_label("stop-list"), checks: (if has_checks | not then "none" elif checks_running then "running" elif checks_red then "red" else "green" end)}))}
' <<< "$raw") || exit 1

while read -r group; do
  [ -n "$group" ] || continue
  id=$(jq -r '.pullRequests[] | "\(.url) \(.versions)"' <<< "$group" | sha1sum | cut -c1-7)
  # The list names the app without its "[bot]", and that name is free on GitHub. So every comment
  # which covers a pull request has to be of the app itself.
  real=true
  if jq -e .assessment <<< "$group" >/dev/null; then
    for comment in $(jq -r '.comments[]' <<< "$group"); do
      repo=$(sed -E 's|https://github.com/([^/]+/[^/]+)/.*|\1|' <<< "$comment")
      gh_as "$repo" api "repos/$repo/issues/comments/${comment##*-}" --jq .user.login 2>/dev/null \
        | grep -qxF 'vanillabp-ops[bot]' || { real=false; break; }
    done
  fi
  jq -c --arg id "$id" --argjson real "$real" \
    '. + {id: $id} | if $real then . else .assessment = null end | del(.comments)' <<< "$group"
done <<< "$groups"

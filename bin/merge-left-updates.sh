#!/bin/bash
# Task R2 of OPERATIONS.md: merges an update which Renovate should have merged by itself but
# left. That is a pull request of Renovate whose text says "Automerge: Enabled" (the preset
# decides which kinds), opened more than a day ago, not held back by the stop list, mergeable
# and with every check green. A pull request without checks is not green.
#
# One merge per call, because each merge starts a main build, and only while a build slot is
# free (at most two builds at a time, a blueprints run and a Camunda 8 run count as two). Merge commits only.
#
# DRY_RUN=1 only prints what it would merge.
set -uo pipefail
. "$(dirname "$0")/lib.sh"

max=${MAX_BUILDS:-2}
day_ago=$(date -u -d '-1 day' +%FT%TZ)

for repo in $(repos); do
  candidates=$(gh_as "$repo" pr list -R "$repo" --state open --limit 100 --author app/renovate \
    --json number,url,title,body,createdAt,isDraft,mergeStateStatus,headRefOid,labels,statusCheckRollup \
    --jq ".[] | select(.isDraft | not) | select(.createdAt < \"$day_ago\")
          | select(.body | test(\"Automerge\\\\*\\\\*: Enabled\"))
          | select([.labels[].name] | index(\"stop-list\") | not)
          | select([.labels[].name] | index(\"from-user-issue\") | not)
          | select(.mergeStateStatus == \"CLEAN\")
          | select((.statusCheckRollup | length) > 0)
          | select(all(.statusCheckRollup[]; (.conclusion // .state) as \$c
                       | \$c == \"SUCCESS\" or \$c == \"SKIPPED\" or \$c == \"NEUTRAL\"))
          | \"\(.number) \(.headRefOid) \(.url)\"" 2>/dev/null)
  while read -r number sha url; do
    [ -n "$number" ] || continue
    need=$(weight_of "$repo")
    weight=$(running_builds | awk '{ s += $2 } END { print s + 0 }')
    if [ $((weight + need)) -gt "$max" ]; then
      summary "Would merge $url, but no build slot is free; next time."
      exit 0
    fi
    if [ -n "${DRY_RUN:-}" ]; then
      summary "Would merge $url"
      exit 0
    fi
    if gh_as "$repo" api -X PUT "repos/$repo/pulls/$number/merge" -f merge_method=merge -f sha="$sha" >/dev/null 2>&1; then
      summary "Merged $url, which Renovate left."
      issue=$(open_overview)
      [ -n "$issue" ] && gh_as vanillabp/ops issue comment "$issue" -R vanillabp/ops \
        --body "Merged $url: Renovate should have merged it and left it green for more than a day." >/dev/null
    else
      echo "::warning title=Not merged::$url"
    fi
    exit 0
  done <<< "$candidates"
done
summary "Nothing which Renovate left."

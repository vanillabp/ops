#!/bin/bash
# Task R2 of OPERATIONS.md: merges an update which Renovate should have merged by itself but
# left. That is a pull request of Renovate whose text says "Automerge: Enabled" (the preset
# decides which kinds), opened more than a day ago, not held back by the stop list, mergeable
# and with every check green. A pull request without checks is not green.
#
# It also merges a minor or major update which the minor-update worker approved (task R3): the
# worker leaves the hidden line <!-- ops-worker-merge: <commit> --> in its comment. It counts only
# for that commit. The worker does not merge itself, because the wait for a build slot can take
# longer than its token lives (one hour), and no other worker starts while it waits.
#
# One merge per call, because each merge starts a main build, and only while a build slot is
# free (at most two builds at a time, a blueprints run and a Camunda 8 run count as two). Merge commits only.
#
# DRY_RUN=1 only prints what it would merge.
set -uo pipefail
. "$(dirname "$0")/lib.sh"

max=${MAX_BUILDS:-2}
bot='vanillabp-ops[bot]'
day_ago=$(date -u -d '-1 day' +%FT%TZ)
error=$(mktemp)
trap 'rm -f "$error"' EXIT

for repo in $(repos); do
  candidates=$(gh_as "$repo" pr list -R "$repo" --state open --limit 100 --author app/renovate \
    --json number,url,title,author,body,createdAt,isDraft,mergeStateStatus,headRefOid,labels,statusCheckRollup,comments \
    --jq "$pr_conditions .[] | (if left_by_renovate(\"$day_ago\") then \"left\" elif merge_for_worker then \"approved\" else empty end) as \$why
          | \"\\(.number) \\(.headRefOid) \\(.url) \\(\$why)\"" 2>"$error") \
    || { echo "::warning title=Could not be read::$repo: $(head -c 300 "$error")"; continue; }
  while read -r number sha url why; do
    [ -n "$number" ] || continue
    case $why in
      approved)
        # The list above names the app without its "[bot]", and that name is free on GitHub. So
        # the comment has to be of the app itself.
        gh_as "$repo" api --paginate "repos/$repo/issues/$number/comments?per_page=100" 2>/dev/null \
          | jq -s -e --arg bot "$bot" --arg line "<!-- ops-worker-merge: $sha -->" \
            'any(.[][]; .user.login == $bot and (.body | contains($line)))' >/dev/null || continue
        said="which the minor-update worker approved" ;;
      *) said="which Renovate left" ;;
    esac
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
      summary "Merged $url, $said."
      issue=$(open_overview)
      [ -n "$issue" ] && gh_as vanillabp/ops issue comment "$issue" -R vanillabp/ops \
        --body "Merged $url, $said." >/dev/null
    else
      echo "::warning title=Not merged::$url"
    fi
    exit 0
  done <<< "$candidates"
done
summary "Nothing which Renovate left or the minor-update worker approved."

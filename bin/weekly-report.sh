#!/bin/bash
# Task W of OPERATIONS.md: the weekly report, written in the last hour before the weekly
# limit of the Claude subscription starts again, so it can say how much of the week's
# limit was used. If the usage cannot be read, the report is written on Monday morning
# instead and says so.
#
# Runs every hour; does nothing unless it is time. Needs no AI.
set -uo pipefail
. "$(dirname "$0")/lib.sh"

usage=$("$(dirname "$0")/claude-usage.sh")
now=$(date -u +%s)

if [ -n "$usage" ]; then
  resets_at=$(jq -r .sevenDay.resetsAt <<< "$usage")
  left=$(( $(date -u -d "$resets_at" +%s) - now ))
  if [ "$left" -gt 4500 ] || [ "$left" -lt 0 ]; then
    summary "Not yet: the weekly limit starts again at $resets_at."
    exit 0
  fi
  week_end=$(TZ=Europe/Vienna date -d "$resets_at" +%F)
else
  if [ "$(TZ=Europe/Vienna date +%u%H)" != 106 ]; then
    summary "Usage not readable; the report falls back to Monday 6:00."
    exit 0
  fi
  week_end=$(TZ=Europe/Vienna date +%F)
fi

title="Weekly report until $week_end"
if gh_as vanillabp/ops issue list -R vanillabp/ops -l weekly-report -s all --search "\"$title\" in:title" \
    --json number --jq '.[0].number // empty' | grep -q .; then
  summary "$title exists already."
  exit 0
fi

body=$(mktemp)
slack=$(mktemp)

{
  echo "## Claude subscription"
  echo
  if [ -n "$usage" ]; then
    jq -r '"- Weekly limit used: **\(.sevenDay.utilization | round) %**, starts again \(.sevenDay.resetsAt)"' <<< "$usage"
    used=$(jq -r '.sevenDay.utilization | round' <<< "$usage")
    if [ "$used" -ge 80 ]; then
      echo
      echo "The workers used $used % of the week's limit. See \"When the subscription is not enough\" in OPERATIONS.md."
      echo "Claude used $used % of the weekly limit; check whether the subscription still fits" >> "$slack"
    fi
  else
    echo "The usage could not be read: the status line of Claude Code brought no rate limits. See the log of the run."
    echo "The usage of the Claude subscription could not be read" >> "$slack"
  fi
  echo

  # the token of the subscription lasts one year; remind a month before it ends
  if [ -n "${CLAUDE_TOKEN_VALID_UNTIL:-}" ]; then
    left_days=$(( ( $(date -u -d "$CLAUDE_TOKEN_VALID_UNTIL" +%s) - $(date -u +%s) ) / 86400 ))
    if [ "$left_days" -le 30 ]; then
      echo "- The token CLAUDE_CODE_OAUTH_TOKEN ends on $CLAUDE_TOKEN_VALID_UNTIL, in $left_days days. Create a new one with \`claude setup-token\`, set it as the secret, and set the variable CLAUDE_TOKEN_VALID_UNTIL."
      echo "The Claude token of vanillabp/ops ends in $left_days days; create a new one" >> "$slack"
    fi
  fi
  echo

  open_entries=$(awk -F'|' 'NR > 2 && /^\|/ && $6 ~ /open/ { gsub(/^ +| +$/, "", $2); gsub(/^ +| +$/, "", $4); print $2 " from " $4 }' \
    "$ops_root/STOP-LIST.md" | grep -v '^Dependency' || true)
  if [ -n "$open_entries" ]; then
    echo "## Stop list entries without a review date"
    echo
    echo "Should they stay, and until when? Answer here or set a date in STOP-LIST.md."
    echo
    while read -r entry; do
      echo "- $entry"
      echo "Stop list: $entry has no review date; stays, and until when?" >> "$slack"
    done <<< "$open_entries"
    echo
  fi

  echo "## The week in numbers"
  echo
  since=$(date -u -d '-7 days' +%F)
  reruns=$(gh_as vanillabp/ops issue list -R vanillabp/ops -l daily-overview -s all --search "created:>=$since" \
    --json number --jq '.[].number' | while read -r n; do
      gh_as vanillabp/ops api "repos/vanillabp/ops/issues/$n/comments" --jq '[.[] | select(.body | startswith("Reran"))] | length'
    done | awk '{ s += $1 } END { print s + 0 }')
  echo "- Runs rerun after an infrastructure failure: ${reruns:-0}"
} > "$body"

gh_as vanillabp/ops label create weekly-report -R vanillabp/ops --color D4C5F9 \
  --description "The weekly report of the VanillaBP repositories" 2>/dev/null || true
url=$(gh_as vanillabp/ops issue create -R vanillabp/ops --title "$title" --label weekly-report --body-file "$body")
summary "Opened $url"

if [ -s "$slack" ]; then
  text=$(printf '%s: needs a human\n%s\n%s' "$title" "$(sed 's/^/• /' "$slack")" "$url")
  slack_post "$text"
fi

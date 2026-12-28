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

# The reports still open before this one: the last one tells the state of the runner a week ago
# (task B5), and they are closed below once the new one exists
previous=$(gh_as vanillabp/ops issue list -R vanillabp/ops -l weekly-report -s open --json number --jq '.[].number')
last_report=$(mktemp)
gh_as vanillabp/ops issue list -R vanillabp/ops -l weekly-report -s all -L 1 --json body --jq '.[0].body // ""' > "$last_report"

body=$(mktemp)
slack=$(mktemp)
week_start=$(date -u -d '-7 days' +%FT%TZ)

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

  # Task S: only numbers and links into the Security tabs, which only maintainers can open.
  # This repository is public, and an open alert is not something to announce.
  alerts=$(mktemp)
  "$(dirname "$0")/security-alerts.sh" > "$alerts"
  echo "## Security alerts"
  echo
  jq -r -s '
    [.[] | select(.unreadable | not)] | group_by(.repository)[]
    | (group_by(.kind) | map("\(length) \(.[0].kind)"
        + (if .[0].kind == "secret-scanning" then ""
           else " (" + (group_by(.severity) | map("\(length) \(.[0].severity // "unknown")") | join(", ")) + ")" end))
      | join(", ")) as $counts
    | "- [\(.[0].repository)](https://github.com/\(.[0].repository)/security): \($counts)"' "$alerts"
  if ! jq -e -s 'any(.[]; .unreadable | not)' "$alerts" >/dev/null; then
    echo "- No open alert in any repository which could be read."
  fi
  unread=$(jq -r -s '[.[] | select(.unreadable)] | group_by(.kind)[]
    | "- \(.[0].kind) could not be read in \(length) repositories: \(map(.repository) | join(", ")). Usually the feature is off there, or the app may not read it."' "$alerts")
  if [ -n "$unread" ]; then
    echo
    echo "$unread"
  fi
  echo
  jq -r -s '[.[] | select(.kind == "secret-scanning" and (.unreadable | not))] | group_by(.repository)[]
    | "Secret scanning: \(length) open alert(s) in \(.[0].repository), see its Security tab"' "$alerts" >> "$slack"
  jq -r -s '[.[] | select(.kind == "code-scanning" and (.unreadable | not) and (.severity == "critical" or .severity == "high"))]
    | group_by(.repository)[] | "Code scanning: \(length) high or critical alert(s) in \(.[0].repository), see its Security tab"' "$alerts" >> "$slack"
  rm -f "$alerts"

  # Task U: what the products the adapters build on released this week, what reaches its end
  # of life soon, and which Camunda 8 line should enter or leave the build matrix. The week
  # is the same seven days the numbers below count.
  echo "## Upstream releases"
  echo
  "$(dirname "$0")/upstream-releases.sh" "$week_start"
  echo

  # Task B5: the runner image, the JDK and the actions which set up a build
  echo "## Changes of the runner"
  echo
  "$(dirname "$0")/runner-changes.sh" "$week_start" "$last_report"
  echo

  # Task D: the comment of the doc-follow-up worker on a merged pull request is the only record,
  # so the report reads it again instead of keeping a list of its own.
  follow_ups=$(mktemp)
  "$(dirname "$0")/doc-follow-ups.sh" > "$follow_ups"
  echo "## Documentation follow-up"
  echo
  echo "Pull requests of people merged in the last seven days which changed production code."
  echo
  echo "Followed up:"
  echo
  jq -r -s '[.[] | select((.unreadable | not) and .follow_up != null)] | sort_by(.repository, .number)[]
    | "- [\(.repository)#\(.number)](\(.url)) \(.title): [follow-up](\(.follow_up))"' "$follow_ups" | grep . || echo "- none"
  echo
  echo "Still without a follow-up:"
  echo
  jq -r -s '[.[] | select((.unreadable | not) and .follow_up == null)] | sort_by(.repository, .number)[]
    | "- [\(.repository)#\(.number)](\(.url)) \(.title)"' "$follow_ups" | grep . || echo "- none"
  unread=$(jq -r -s '[.[] | select(.unreadable) | .repository] | unique | join(", ")' "$follow_ups")
  if [ -n "$unread" ]; then
    echo
    echo "- Could not be read: $unread"
  fi
  echo
  rm -f "$follow_ups"

  # Task C: the merged branches are deleted already, the rest waits for a yes
  echo "## Stale branches"
  echo
  "$(dirname "$0")/stale-branches.sh"
  echo

  echo "## The week in numbers"
  echo
  since=${week_start%%T*}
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

# Like the daily overview: the new report closes the one before, with a link to it. A question
# of the old report is not lost: the new one is made from the same stop list and asks it again
# while it is open.
for number in $previous; do
  gh_as vanillabp/ops issue close "$number" -R vanillabp/ops --comment "Followed by $url" \
    && summary "Closed #$number"
done

# The usage always goes to Slack, the questions with it
if [ -n "$usage" ]; then
  usage_line=$(jq -r '"Claude weekly limit: \(.sevenDay.utilization | round) % used, starts again \(.sevenDay.resetsAt)"' <<< "$usage")
else
  usage_line="Claude weekly limit: could not be read"
fi
if [ -s "$slack" ]; then
  text=$(printf '%s: needs a human\n%s\n%s\nPlease reply in this thread (replies are copied to the GitHub issue).\n%s' "$title" "$usage_line" "$(sed 's/^/• /' "$slack")" "$url")
else
  text=$(printf '%s\n%s\n%s' "$title" "$usage_line" "$url")
fi
slack_post "$text"
if [ -s "$slack" ] && [ -n "${SLACK_TS:-}" ]; then
  remember_slack_thread vanillabp/ops "${url##*/}" "$SLACK_TS"
fi

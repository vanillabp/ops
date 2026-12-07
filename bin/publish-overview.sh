#!/bin/bash
# Task O of OPERATIONS.md, second half: opens the overview written by Claude as a new
# issue, closes yesterday's issue with a link to it, and posts the Slack summary if a
# human has something to do and the summary differs from the previous overview's.
set -euo pipefail
. "$(dirname "$0")/lib.sh"
dir=${1:?directory with overview.md and slack.txt}
date=$(TZ=Europe/Vienna date +%F)

if [ ! -s "$dir/overview.md" ]; then
  echo "::error title=No daily overview::Claude wrote no overview.md"
  exit 1
fi

ops() { gh_as vanillabp/ops "$@"; }
ops label create daily-overview -R vanillabp/ops --color BFD4F2 \
  --description "The daily overview of the VanillaBP repositories" 2>/dev/null || true

# The board table is rendered by the script that collected the data, not by Claude
if [ -s "$dir/../data/boards-table.md" ]; then
  if grep -q '<!-- boards -->' "$dir/overview.md"; then
    awk -v table="$dir/../data/boards-table.md" '
      /<!-- boards -->/ { while ((getline line < table) > 0) print line; next } { print }' \
      "$dir/overview.md" > "$dir/overview.with-boards.md" && mv "$dir/overview.with-boards.md" "$dir/overview.md"
  else
    { echo; echo "## Project boards"; echo; cat "$dir/../data/boards-table.md"; } >> "$dir/overview.md"
  fi
fi

previous=$(open_overview)

# Slack gets the summary only when it differs from the summary of the previous overview.
# Each overview issue carries its own summary as a hidden line, so the next run can compare.
previous_summary=""
if [ -n "$previous" ]; then
  previous_summary=$(ops issue view "$previous" -R vanillabp/ops --json body --jq .body \
    | sed -n 's/^<!-- slack-summary: \(.*\) -->$/\1/p' | head -n 1 | base64 -d 2>/dev/null || true)
fi
summary_now=""
[ -s "$dir/slack.txt" ] && summary_now=$(cat "$dir/slack.txt")
printf '\n<!-- slack-summary: %s -->\n' "$(printf '%s' "$summary_now" | base64 -w0)" >> "$dir/overview.md"
# the Claude session which wrote it, so an answer to the overview can continue it
[ -n "${CLAUDE_SESSION:-}" ] && printf '<!-- claude-session: %s -->\n' "$CLAUDE_SESSION" >> "$dir/overview.md"

url=$(ops issue create -R vanillabp/ops --title "Daily overview $date" --label daily-overview --body-file "$dir/overview.md")
summary "Opened $url"

if [ -n "$previous" ]; then
  ops issue close "$previous" -R vanillabp/ops --comment "Followed by $url"
fi

if [ -z "$summary_now" ]; then
  summary "Slack not posted: nothing needs a human."
elif [ "$summary_now" = "$previous_summary" ]; then
  summary "Slack not posted: the summary is the same as the one of the previous overview."
else
  text=$(printf 'Daily overview %s: needs a human\n%s\n%s\nPlease reply in this thread (replies are copied to the GitHub issue).' "$date" "$(sed 's/^/• /' "$dir/slack.txt")" "$url")
  slack_post "$text"
  [ -n "${SLACK_TS:-}" ] && remember_slack_thread vanillabp/ops "${url##*/}" "$SLACK_TS"
fi

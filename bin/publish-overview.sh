#!/bin/bash
# Task O of OPERATIONS.md, second half: opens the overview written by Claude as a new
# issue, closes yesterday's issue with a link to it, and posts the Slack summary if a
# human has something to do.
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
url=$(ops issue create -R vanillabp/ops --title "Daily overview $date" --label daily-overview --body-file "$dir/overview.md")
summary "Opened $url"

if [ -n "$previous" ]; then
  ops issue close "$previous" -R vanillabp/ops --comment "Followed by $url"
fi

if [ -s "$dir/slack.txt" ]; then
  text=$(printf 'Daily overview %s: needs a human\n%s\n%s' "$date" "$(sed 's/^/• /' "$dir/slack.txt")" "$url")
  slack_post "$text"
fi

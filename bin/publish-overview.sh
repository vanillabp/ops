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

# The tables and the pull requests under "Needs a human" are rendered by the scripts that
# collected the data (gather-overview.sh, pr-status.sh), not by Claude. Claude writes a marker
# line where each belongs; without the marker the part is added at the end.
data="$dir/../data"
put() { # put <marker> <file> <heading if the marker is missing>
  [ -f "$2" ] || return 0
  if grep -qF "<!-- $1 -->" "$dir/overview.md"; then
    awk -v marker="<!-- $1 -->" -v file="$2" '
      index($0, marker) { while ((getline line < file) > 0) print line; next } { print }' \
      "$dir/overview.md" > "$dir/overview.new.md" && mv "$dir/overview.new.md" "$dir/overview.md"
  elif [ -s "$2" ]; then
    { echo; echo "## $3"; echo; cat "$2"; } >> "$dir/overview.md"
  fi
}
put needs-a-human-pull-requests "$data/needs-a-human-pull-requests.md" "Pull requests which need a human"
put update-groups "$data/update-groups.md" "Updates in several repositories"
put pull-requests "$data/pull-requests-table.md" "Open pull requests"
put boards "$data/boards-table.md" "Project boards"

previous=$(open_overview)

# Slack gets the summary only when it differs from the summary of the previous overview.
# Each overview issue carries its own summary as a hidden line, so the next run can compare.
previous_summary=""
if [ -n "$previous" ]; then
  previous_summary=$(ops issue view "$previous" -R vanillabp/ops --json body --jq .body \
    | sed -n 's/^<!-- slack-summary: \(.*\) -->$/\1/p' | head -n 1 | base64 -d 2>/dev/null || true)
fi
# The pull requests come from pr-status.sh, everything else from Claude
summary_now=$(cat "$data/slack-pull-requests.txt" "$dir/slack.txt" 2>/dev/null | sed "/^ *$/d" | sort -u || true)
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
  text=$(printf 'Daily overview %s: needs a human\n%s\n%s\nPlease reply in this thread (replies are copied to the GitHub issue).' "$date" "$(sed 's/^/• /' <<< "$summary_now")" "$url")
  slack_post "$text"
  [ -n "${SLACK_TS:-}" ] && remember_slack_thread vanillabp/ops "${url##*/}" "$SLACK_TS"
fi

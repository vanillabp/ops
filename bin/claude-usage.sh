#!/bin/bash
# Prints the usage of the Claude subscription as JSON, or nothing if it cannot be read:
#   {"sevenDay": {"utilization": 42, "resetsAt": "2026-12-06T18:00:00Z"}}
#
# The only documented machine-readable source is the JSON Claude Code hands to its status
# line: rate_limits.seven_day.used_percentage and resets_at. Claude Code draws the status
# line only in an interactive session, never with -p, and only after the first answer of the
# model. So this starts Claude Code interactively in a pseudo terminal (script), with a
# status line command which writes that JSON to a file, asks Haiku for one word, and stops
# Claude Code as soon as the file holds the limits, at the latest after two minutes.
#
# The token of `claude setup-token` may not read the usage endpoint behind /usage (it lacks
# the scope user:profile), which is why this way round is needed.
set -uo pipefail
: "${CLAUDE_CODE_OAUTH_TOKEN:?}"

work=$(mktemp -d)
out="$work/statusline.json"

# A first start asks for the theme and whether to trust the folder; answer both beforehand.
config="$HOME/.claude.json"
[ -s "$config" ] || echo '{}' > "$config"
jq --arg dir "$work" '.hasCompletedOnboarding = true | .projects[$dir].hasTrustDialogAccepted = true' \
  "$config" > "$config.new" && mv "$config.new" "$config"

settings=$(jq -cn --arg out "$out" '{statusLine: {type: "command", command: ("cat > " + $out)}}')
(
  cd "$work" || exit 1
  timeout 120 script -qec "claude --model haiku --settings '$settings' 'Reply with the single word ok.'" /dev/null \
    > "$work/terminal.log" 2>&1
) &
session=$!

for _ in $(seq 60); do
  jq -e '.rate_limits.seven_day.resets_at' "$out" >/dev/null 2>&1 && break
  kill -0 "$session" 2>/dev/null || break
  sleep 2
done
pkill -f "script -qec claude --model haiku" 2>/dev/null
kill "$session" 2>/dev/null
wait "$session" 2>/dev/null

usage=$(jq -c 'select(.rate_limits.seven_day.resets_at != null) | .rate_limits.seven_day
               | {sevenDay: {utilization: .used_percentage, resetsAt: (.resets_at | todate)}}' "$out" 2>/dev/null)
if [ -n "$usage" ]; then
  echo "$usage"
else
  echo "The status line of Claude Code brought no rate limits. Last lines of the terminal:" >&2
  tail -c 600 "$work/terminal.log" | tr -cd '[:print:]\n' >&2
fi
rm -rf "$work"

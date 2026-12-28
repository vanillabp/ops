#!/bin/bash
# Runs Claude Code without a terminal and tells a used-up subscription from every other error
# (task L of OPERATIONS.md). All arguments go to claude.
#
# Usage: run-claude.sh <limit file> <arguments of claude...>
#
# If the subscription has no usage left, this writes the time at which it starts again (UTC, like
# 2026-12-28T18:00:00Z) into <limit file> and ends with 0, because a used-up limit is no
# error of the work and must not turn a run red. Otherwise the file does not exist afterwards, and
# the exit code is the one of claude.
#
# Claude Code reports the limits only in its event stream, so the stream goes into a file and the
# log gets the last answer, as without this script. The stream holds everything the session
# read, so it stays on the runner and is deleted at the end: the logs here are public.
set -uo pipefail
limit_file=${1:?file for the end of the limit}
shift
rm -f "$limit_file"

stream=$(mktemp)
trap 'rm -f "$stream"' EXIT
claude "$@" --output-format stream-json --verbose < /dev/null > "$stream"
code=$?

jq -r 'select(.type == "result") | .result // empty' "$stream" 2>/dev/null

# A run which failed ends quietly only if the limit made it fail. So if there is a result, the result
# has to say it: status 429 after a rejected request, or the words for a used-up limit. The report
# on the limits alone is not enough, because a session can go on after a rejection (extra usage,
# another model) and fail for a reason of its own, and a 429 alone can be a short pause of the API.
# Without a result, for example after a kill, the newest report counts. 'rejected' is the word for a
# used-up limit; 'allowed_warning' only says that it comes close.
result=$(jq -c 'select(.type == "result")' "$stream" 2>/dev/null | tail -n 1)
if [ "$code" -ne 0 ] || [ "$(jq -r .is_error <<< "$result")" = true ]; then
  rejected_until=$(jq -r 'select(.type == "rate_limit_event") | .rate_limit_info
    | if .status == "rejected" then (.resetsAt // 0) else "" end' "$stream" 2>/dev/null | tail -n 1)
  if [ -n "$result" ]; then
    limited=$(jq -r --arg rejected "$rejected_until" '((.result // "") | tostring | test("hit your .*limit"))
      or (.api_error_status == 429 and $rejected != "")' <<< "$result")
  else
    limited=$([ -n "$rejected_until" ] && echo true)
  fi
  if [ "$limited" = true ]; then
    # Try again in an hour if there is no time, or one which cannot be right: in the past, or
    # further away than the longest limit, which is a week.
    now=$(date -u +%s)
    resets_at=$now
    [[ "$rejected_until" =~ ^[0-9]{1,12}$ ]] && resets_at=$rejected_until
    if [ "$resets_at" -le "$now" ] || [ "$resets_at" -gt $((now + 7 * 86400 + 3600)) ]; then
      resets_at=$((now + 3600))
    fi
    date -u -d "@$resets_at" +%FT%TZ > "$limit_file"
    echo "The limit of the Claude subscription is used up until $(cat "$limit_file")."
    exit 0
  fi
  [ "$code" -ne 0 ] || code=1
fi
exit "$code"

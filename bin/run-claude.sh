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

# The newest report on the limits counts, and only if the run failed: a session which was
# refused once and finished its work later is done. 'rejected' is the word for a used-up limit;
# 'allowed_warning' only says that it comes close.
failed=$(jq -r 'select(.type == "result") | .is_error' "$stream" 2>/dev/null | tail -n 1)
if [ "$code" -ne 0 ] || [ "$failed" = true ]; then
  resets_at=$(jq -r 'select(.type == "rate_limit_event") | .rate_limit_info
    | if .status == "rejected" then (.resetsAt // 0) else "" end' "$stream" 2>/dev/null | tail -n 1)
  # the answer itself says it too, but names the time only in words
  if [ -z "$resets_at" ] && jq -r 'select(.type == "result")
      | .api_error_status == 429 and ((.result // "") | test("hit your .*limit"))' "$stream" 2>/dev/null | grep -qx true; then
    resets_at=0
  fi
  if [ -n "$resets_at" ]; then
    # without a time, or with one which has passed, try again in an hour
    now=$(date -u +%s)
    [ "$resets_at" -gt "$now" ] || resets_at=$((now + 3600))
    date -u -d "@$resets_at" +%FT%TZ > "$limit_file"
    echo "The limit of the Claude subscription is used up until $(cat "$limit_file")."
    exit 0
  fi
  [ "$code" -ne 0 ] || code=1
fi
exit "$code"

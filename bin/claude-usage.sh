#!/bin/bash
# Prints the usage of the Claude subscription as JSON, or nothing if it cannot be read:
#   {"sevenDay": {"utilization": 42, "resetsAt": "..."}, "sevenDayOpus": {...}}
#
# Claude Code's /usage reads the same endpoint. Anthropic does not document it, so it may
# change; callers have to cope with an empty answer. Why it failed goes to stderr: the
# HTTP status and the error type and message of the answer, never the token.
set -uo pipefail

body=$(mktemp)
status=$(curl -sS --max-time 20 -o "$body" -w '%{http_code}' https://api.anthropic.com/api/oauth/usage \
  -H "Authorization: Bearer ${CLAUDE_CODE_OAUTH_TOKEN:?}" \
  -H "anthropic-beta: oauth-2025-04-20" 2>/dev/null) || status=000

usage=$(jq -c 'def part(p): if p == null then null else {utilization: p.utilization, resetsAt: p.resets_at} end;
               select(.seven_day.resets_at != null)
               | {sevenDay: part(.seven_day), sevenDayOpus: part(.seven_day_opus)}' "$body" 2>/dev/null)

if [ -n "$usage" ]; then
  echo "$usage"
else
  echo "The usage endpoint answered HTTP $status: $(jq -r '[.error.type, .error.message] | map(select(. != null)) | join(": ")' "$body" 2>/dev/null | head -c 300)" >&2
fi
rm -f "$body"

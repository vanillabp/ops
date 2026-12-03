#!/bin/bash
# Prints the usage of the Claude subscription as JSON, or nothing if it cannot be read:
#   {"sevenDay": {"utilization": 42, "resetsAt": "..."}, "fiveHour": {...}, "sevenDayOpus": {...}}
#
# Claude Code's /usage reads the same endpoint. Anthropic does not document it, so it may
# change; callers have to cope with an empty answer.
set -uo pipefail

answer=$(curl -sS --max-time 20 https://api.anthropic.com/api/oauth/usage \
  -H "Authorization: Bearer ${CLAUDE_CODE_OAUTH_TOKEN:?}" \
  -H "anthropic-beta: oauth-2025-04-20" 2>/dev/null) || exit 0

jq -c 'def part(p): if p == null then null else {utilization: p.utilization, resetsAt: p.resets_at} end;
       select(.seven_day.resets_at != null)
       | {sevenDay: part(.seven_day), fiveHour: part(.five_hour), sevenDayOpus: part(.seven_day_opus)}' \
  <<< "$answer" 2>/dev/null

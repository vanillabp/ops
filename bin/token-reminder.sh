#!/bin/bash
# Task T2 of OPERATIONS.md: the token of the Claude subscription lasts one year. From 14 days
# before it ends, this posts once a day to Slack how to replace it. The ticker starts it
# every morning; the end of the token is the variable CLAUDE_TOKEN_VALID_UNTIL.
set -uo pipefail
. "$(dirname "$0")/lib.sh"

until=${CLAUDE_TOKEN_VALID_UNTIL:-}
if [ -z "$until" ]; then
  echo "::warning title=No end of the token known::Set the variable CLAUDE_TOKEN_VALID_UNTIL of vanillabp/ops."
  exit 0
fi

left=$(( ( $(date -u -d "$until" +%s) - $(date -u +%s) ) / 86400 ))
if [ "$left" -gt 14 ]; then
  summary "The Claude token ends on $until, in $left days. No reminder yet."
  exit 0
fi

if [ "$left" -ge 0 ]; then
  when="ends on $until, in $left days"
else
  when="ended on $until; the workers and the daily overview no longer run"
fi

slack_post "$(cat <<EOF
The Claude token of vanillabp/ops $when. To replace it:
1. In a terminal logged in to the VanillaBP Claude subscription: \`claude setup-token\`
2. \`gh secret set CLAUDE_CODE_OAUTH_TOKEN -R vanillabp/ops\` and paste the new token
3. \`gh variable set CLAUDE_TOKEN_VALID_UNTIL -R vanillabp/ops --body <today plus one year, YYYY-MM-DD>\`
4. Remove the old token at claude.ai: Settings, Account, "Where you're logged in"
EOF
)"

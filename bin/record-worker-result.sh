#!/bin/bash
# Leaves the result of a worker as a comment on the open daily overview issue, so the next
# overview lists it under "done by the workers". A result which needs a human also goes to
# Slack.
set -uo pipefail
. "$(dirname "$0")/lib.sh"
result=${1:?result file}

if [ -s "$result" ]; then
  status=$(head -n 1 "$result" | sed 's/^STATUS: *//')
  text=$(tail -n +2 "$result")
else
  status=failed
  text="The worker wrote no result. See its run."
fi

line="Worker $KIND for $URL: **$status**. Run: $RUN"
summary "$line"
summary "$text"

issue=$(open_overview)
if [ -n "$issue" ]; then
  gh_as vanillabp/ops issue comment "$issue" -R vanillabp/ops --body "$(printf '%s\n\n%s' "$line" "$text")" >/dev/null
fi

case "$status" in
  needs-human | failed)
    slack_post "$(printf 'Worker needs a human: %s %s\n%s' "$REPOSITORY" "$status" "$URL")"
    ;;
esac

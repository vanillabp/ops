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
    # point to the question itself if the worker linked it, else to the target
    question=$(grep -oE 'https://github.com/[^ )]+#issuecomment-[0-9]+' <<< "$text" | head -n 1)
    slack_post "$(printf 'Worker needs a human: %s %s\n%s\nReply in this thread or on GitHub (replies here are copied to the GitHub issue).' \
      "$REPOSITORY" "$status" "${question:-$URL}")"
    # the question remembers its Slack thread, so a reply there can be copied onto the issue
    if [ -n "$question" ] && [ -n "${SLACK_TS:-}" ]; then
      qrepo=$(sed -E 's|https://github.com/([^/]+/[^/]+)/.*|\1|' <<< "$question")
      qid=${question##*issuecomment-}
      body=$(gh_as "$qrepo" api "repos/$qrepo/issues/comments/$qid" --jq .body 2>/dev/null) \
        && gh_as "$qrepo" api -X PATCH "repos/$qrepo/issues/comments/$qid" \
             -f body="$(printf '%s\n\n<!-- slack-ts: %s -->' "$body" "$SLACK_TS")" >/dev/null \
        && summary "The question remembers its Slack thread."
    fi
    ;;
esac

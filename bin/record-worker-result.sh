#!/bin/bash
# Leaves the result of a worker as a comment on the open daily overview issue, so the next
# overview lists it under "done by the workers". A result which needs a human also goes to
# Slack.
#
# A worker which ended because the limit of the Claude subscription is used up has the status
# "limit" (task L). LIMIT_FILE holds the time at which the limit starts again, see run-claude.sh.
# Nobody has to do anything then: the search for work gives the target to a worker again.
#
# The same holds once per target if only something technical stopped the worker: status "retry",
# tokens which were old again after the last round ("new-tokens"), or no result at all. The second
# time in eight days it counts as "failed" and goes to Slack.
set -uo pipefail
. "$(dirname "$0")/lib.sh"
result=${1:?result file}

if [ -s "$result" ]; then
  status=$(head -n 1 "$result" | sed 's/^STATUS: *//')
  text=$(tail -n +2 "$result")
elif [ -s "${LIMIT_FILE:-/dev/null}" ]; then
  status=limit
  limit_until=$(cat "$LIMIT_FILE")
  text=$(printf 'The limit of the Claude subscription is used up until %s. A worker takes this on again after that.\n\n<!-- ops-worker-limit: %s %s -->' \
    "$limit_until" "$limit_until" "${RUN##*/}")
else
  status=failed
  text="The worker wrote no result. See its run."
fi

# A pull request which only has to be merged is no question to a maintainer: it is reviewed and
# merged in an interactive session (see "Workers" in OPERATIONS.md), whatever the worker made of it.
# Only a result whose single TODO line is the merge and links, and nothing else, counts. Anything
# more goes out: one message too many is better than a lost one. The labels from-user-issue and
# ops-hold are not looked at here, the next daily overview asks for those pull requests.
pr_link='https://github\.com/[^ /]+/[^ /]+/pull/[0-9]+'
only_to_merge() {
  [ "$(grep -c '^TODO:' <<< "$text")" = 1 ] \
    && grep -qiE "^TODO: *(please )?(review and )?merge (pull request )?$pr_link((, | and |, and )$pr_link)*\.?$" <<< "$text" \
    && ! grep -qE 'https://github.com/[^ )]+#issuecomment-[0-9]+' <<< "$text"
}
[ "$status" = needs-human ] && only_to_merge && status=pull-request

[ "$status" = new-tokens ] && text="It ran out of time while it waited for a free build slot."
case "$status" in
  retry | new-tokens | failed)
    this="$KIND $REPOSITORY#$TARGET"
    [ "$KIND" = red-run ] && this="$KIND $REPOSITORY:$TARGET"
    if ! worker_retries | cut -d' ' -f2- | grep -qxF "$this"; then
      status=retry
      text=$(printf '%s\n\nNobody has to do anything: a worker takes this on once more.\n\n<!-- ops-worker-retry: %s %s -->' \
        "$text" "${RUN##*/}" "$this")
    else
      status=failed
      text=$(printf '%s\n\nThis was the second try, so no worker takes it on again for a week.' "$text")
    fi
    ;;
esac

line="Worker $KIND for $URL: **$status**. Run: $RUN"
summary "$line"
summary "$text"

issue=$(open_overview)
recorded=""
if [ -n "$issue" ]; then
  # prints the link of the new comment
  recorded=$(gh_as vanillabp/ops issue comment "$issue" -R vanillabp/ops --body "$(printf '%s\n\n%s' "$line" "$text")" | tail -n 1)
fi

# append_markers <api path of a comment or issue> <lines>: adds hidden lines to its body
append_markers() {
  local repo body
  repo=$(sed -E 's|repos/([^/]+/[^/]+)/.*|\1|' <<< "$1")
  body=$(gh_as "$repo" api "$1" --jq .body 2>/dev/null) || return 1
  gh_as "$repo" api -X PATCH "$1" -f body="$(printf '%s\n\n%s' "$body" "$2")" >/dev/null
}

# api_path <link of a comment, issue or pull request>: its path in the REST API
api_path() {
  sed -E -e 's|https://github.com/([^/]+/[^/]+)/(issues\|pull)/[0-9]+#issuecomment-([0-9]+)$|repos/\1/issues/comments/\3|' \
         -e 's|https://github.com/([^/]+/[^/]+)/(issues\|pull)/([0-9]+)$|repos/\1/issues/\3|' <<< "$1"
}

# the question the worker linked, or the pull request it opened
question=$(grep -oE 'https://github.com/[^ )]+#issuecomment-[0-9]+' <<< "$text" | head -n 1)
pull_request=$(grep -oE 'https://github.com/[^ )#]+/pull/[0-9]+' <<< "$text" | head -n 1)

# settled: is there nothing left to do for a person? The target, or the thread of the question, was
# closed or merged while the worker ran, or a maintainer has it already (label in-hand). If
# GitHub gives no answer, the message goes out: one too many is better than a lost one.
settled() {
  local thread=${question:-$URL}
  [[ "$thread" =~ ^https://github.com/([^/]+/[^/]+)/(issues|pull)/([0-9]+) ]] || return 1
  gh_as "${BASH_REMATCH[1]}" api "repos/${BASH_REMATCH[1]}/issues/${BASH_REMATCH[3]}" \
    --jq '.state == "closed" or ([.labels[].name] | index("in-hand") != null)' 2>/dev/null | grep -qx true
}

# slack_text: what a maintainer reads in the channel. It has to say what is to be done, because a
# bare link leaves them guessing, see the message on a security alert of 2026-12-29. Only a reply to
# a question comes back to a worker, so only a question asks for one.
slack_text() {
  local todo
  if [ "$status" = failed ]; then
    printf 'A worker broke off twice: %s\nTo do: read what stopped it, then start it again with "Re-run all jobs", or do the work by hand.\nTask: %s\nRun: %s' \
      "$REPOSITORY" "$URL" "$RUN"
  else
    todo=$(sed -n 's/^TODO: *//p' <<< "$text" | head -n 1)
    printf 'A worker needs you: %s\nTo do: %s\nTask: %s' "$REPOSITORY" "${todo:-Read the details, the worker named no single step.}" "$URL"
  fi
  [ -n "$recorded" ] && printf '\nDetails: %s' "$recorded"
  [ "$status" = needs-human ] && [ -n "$question" ] \
    && printf '\nQuestion: %s\nReply in this thread or on GitHub (replies here are copied to the GitHub issue).' "$question"
  return 0
}

case "$status" in
  needs-human | failed)
    if settled; then
      summary "Slack not posted: it is closed, or a maintainer has it already."
    else
      slack_post "$(slack_text)"
    fi
    ;;
esac

# The question remembers its Slack thread, so a reply there can be copied onto the issue, and
# its Claude session, so the answer worker continues it (see "Sessions" in OPERATIONS.md). A
# pull request of the worker remembers the session too, for answers in its review.
markers=""
[ -n "${SLACK_TS:-}" ] && markers="<!-- slack-ts: $SLACK_TS -->"
[ -n "${CLAUDE_SESSION:-}" ] && markers=$(printf '%s\n<!-- claude-session: %s -->' "$markers" "$CLAUDE_SESSION")
markers=$(sed '/^$/d' <<< "$markers")
if [ -n "$markers" ]; then
  if [ -n "$question" ]; then
    append_markers "$(api_path "$question")" "$markers" && summary "The question remembers its thread and session."
  elif [ -n "$pull_request" ] && [ -n "${CLAUDE_SESSION:-}" ] && [[ $status =~ ^(pull-request|pushed)$ ]]; then
    append_markers "$(api_path "$pull_request")" "<!-- claude-session: $CLAUDE_SESSION -->" \
      && summary "The pull request remembers its session."
  fi
fi

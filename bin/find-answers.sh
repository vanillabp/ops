# Sourced by find-work.sh. Finds answers to the workers: a comment of a maintainer after a
# worker's question on an issue, or after a worker's last word on its own pull request, and
# copies replies in a Slack thread of a question onto the issue first.
#
# Only comments and reviews of people with write access count (author association OWNER,
# MEMBER or COLLABORATOR), plus replies copied from the VanillaBP Slack channel. A comment of
# anybody else is never taken as an instruction.

marker='<!-- ops-worker -->'
bot='vanillabp-ops[bot]'

# trusted <author_association> <login> <body>: is this an answer a worker may act on?
trusted() {
  case "$1" in
    OWNER | MEMBER | COLLABORATOR) [ "$2" != "$bot" ] && return 0 ;;
  esac
  [ "$2" = "$bot" ] && grep -q '<!-- slack-reply: ' <<< "$3"
}

# copy_slack_replies <repo> <comments json>: replies in the Slack thread of a question become
# comments on the issue, each once (the marker slack-reply carries the Slack ts)
copy_slack_replies() {
  local repo=$1 comments=$2 number=$3 ts replies
  for ts in $(jq -r '.[] | .body | capture("<!-- slack-ts: (?<ts>[0-9.]+) -->")?.ts' <<< "$comments"); do
    replies=$(curl -sS -G https://slack.com/api/conversations.replies \
      -H "Authorization: Bearer $SLACK_BOT_TOKEN" \
      --data-urlencode "channel=$SLACK_CHANNEL_ID" --data-urlencode "ts=$ts" 2>/dev/null \
      | jq -c --arg ts "$ts" '[.messages[]? | select(.ts != $ts and (.bot_id | not))]')
    jq -c '.[]' <<< "${replies:-[]}" | while read -r reply; do
      local rts user text
      rts=$(jq -r .ts <<< "$reply"); user=$(jq -r .user <<< "$reply"); text=$(jq -r .text <<< "$reply")
      grep -qF "<!-- slack-reply: $rts -->" <<< "$comments" && continue
      gh_as "$repo" issue comment "$number" -R "$repo" \
        --body "$(printf 'Answer from Slack by <@%s>:\n\n%s\n\n<!-- slack-reply: %s -->' "$user" "$text" "$rts")" >/dev/null \
        && summary "Copied a Slack reply onto $repo#$number."
    done
  done
}

# newest_answer <repo> <number> <is_pr>: prints "<id> <url> <time>" of the newest trusted comment or
# review after the worker's last question or last word, or nothing
newest_answer() {
  local repo=$1 number=$2 is_pr=$3 comments items
  comments=$(gh_as "$repo" api "repos/$repo/issues/$number/comments?per_page=100" \
    --jq '[.[] | {id, login: .user.login, assoc: .author_association, body, at: .created_at, url: .html_url}]' 2>/dev/null) || return
  # its log lines go to stderr: the caller reads the answer from stdout
  [ "${SLACK_BOT_TOKEN:-}" ] && copy_slack_replies "$repo" "$comments" "$number" >&2 \
    && comments=$(gh_as "$repo" api "repos/$repo/issues/$number/comments?per_page=100" \
      --jq '[.[] | {id, login: .user.login, assoc: .author_association, body, at: .created_at, url: .html_url}]' 2>/dev/null)
  items=$comments
  if [ "$is_pr" = true ]; then
    items=$(jq -s 'add' <(echo "$comments") \
      <(gh_as "$repo" api "repos/$repo/pulls/$number/reviews?per_page=100" \
          --jq '[.[] | select(.state != "PENDING") | {id, login: .user.login, assoc: .author_association, body: (.body // ""), at: .submitted_at, url: .html_url}]' 2>/dev/null || echo '[]') \
      <(gh_as "$repo" api "repos/$repo/pulls/$number/comments?per_page=100" \
          --jq '[.[] | {id, login: .user.login, assoc: .author_association, body, at: .created_at, url: .html_url}]' 2>/dev/null || echo '[]'))
  fi
  # the worker's last word: on a pull request any comment of the bot which is no copied Slack
  # reply, on an issue its last question
  local since
  since=$(jq -r --arg bot "$bot" --arg marker "$marker" --argjson pr "$is_pr" \
    '[.[] | select(.login == $bot and (.body | contains("<!-- slack-reply: ") | not)
                   and ($pr or (.body | contains($marker))))] | max_by(.at) | .at // empty' <<< "$items")
  if [ "$is_pr" = true ] && [ -z "$since" ]; then
    since=$(gh_as "$repo" api "repos/$repo/pulls/$number" --jq .created_at 2>/dev/null)
  fi
  [ -n "$since" ] || return
  jq -c --arg since "$since" '[.[] | select(.at > $since)] | sort_by(.at) | .[]' <<< "$items" \
    | while read -r item; do
        if trusted "$(jq -r .assoc <<< "$item")" "$(jq -r .login <<< "$item")" "$(jq -r .body <<< "$item")"; then
          jq -r '"\(.id) \(.url) \(.at)"' <<< "$item"
        fi
      done | tail -n 1
}

# link_report_posts: a weekly report or daily overview of this repository which went to Slack
# without a remembered thread (posted before the reports remembered it) gets the comment now.
# The post is found in the channel by the link to the issue.
link_report_posts() {
  [ "${SLACK_BOT_TOKEN:-}" ] || return 0
  local since number url created ts
  since=$(date -u -d '-3 days' +%FT%TZ)
  gh_as vanillabp/ops issue list -R vanillabp/ops --state open --limit 30 --json number,url,createdAt,labels \
    --jq ".[] | select(.createdAt > \"$since\")
          | select([.labels[].name] | (index(\"weekly-report\") or index(\"daily-overview\")))
          | \"\(.number) \(.url) \(.createdAt)\"" 2>/dev/null \
    | while read -r number url created; do
        gh_as vanillabp/ops api "repos/vanillabp/ops/issues/$number/comments?per_page=100" --jq '.[].body' 2>/dev/null \
          | grep -q '<!-- slack-ts: ' && continue
        ts=$(curl -sS -G https://slack.com/api/conversations.history \
          -H "Authorization: Bearer $SLACK_BOT_TOKEN" \
          --data-urlencode "channel=$SLACK_CHANNEL_ID" \
          --data-urlencode "oldest=$(( $(date -u -d "$created" +%s) - 60 ))" --data-urlencode limit=200 2>/dev/null \
          | jq -r --arg url "$url" '[.messages[]? | select(.bot_id and (.text | contains($url)))] | last | .ts // empty')
        [ -n "$ts" ] && remember_slack_thread vanillabp/ops "$number" "$ts" "This issue went to Slack."
      done
}

# find_answers: starts a worker for the first unanswered answer and exits, or returns
find_answers() {
  local repo number is_pr answer id url at since
  since=$(date -u -d '-14 days' +%F)
  link_report_posts
  for repo in $(repos); do
    # open issues and pull requests touched in the last two weeks; the questions are found in
    # their comments, because GitHub's search does not find comments of apps
    while read -r number is_pr author; do
      [ -n "$number" ] || continue
      # only a pull request of a worker counts as the worker's own; on any other pull request
      # an answer needs a worker's question first, as on an issue
      [ "$is_pr" = true ] && [ "$author" != "$bot" ] && is_pr=false
      answer=$(newest_answer "$repo" "$number" "$is_pr")
      [ -n "$answer" ] || continue
      read -r id url at <<< "$answer"
      taken answer "$repo#$number@$id" && continue
      # a worker started on this thread after the answer has read it already
      answered_since "$repo#$number" "$at" && continue
      start answer "$repo" "$number@$id" "$url"
    done < <(gh_as "$repo" api "repos/$repo/issues?state=open&since=${since}T00:00:00Z&per_page=100" \
      --jq '.[] | select(.user.login != "renovate[bot]") | "\(.number) \(.pull_request != null) \(.user.login)"' 2>/dev/null)
  done
}

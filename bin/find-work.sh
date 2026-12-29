#!/bin/bash
# Finds the next thing which needs a Claude worker and starts the workflow "Worker" for it.
# At most one per call, and none while a worker is busy, so the workers run one at a time.
#
#   answer       a maintainer answered a worker's question, or commented on a worker's pull
#                request (see find-answers.sh); comes first
#   minor-update a Renovate pull request Renovate does not merge by itself (a minor or major),
#                whose build has finished, not held back by the stop list, not in a fork;
#                once per head commit, so a rebase after a fix brings it back (task R3)
#   update-group an update with Renovate pull requests in more than one repository, or in a fork,
#                whose builds have ended and which nobody judged as a whole yet; again when a
#                pull request joins (update-groups.sh, task R8)
#   chain-raise  a pull request of a raise of the cockpit chain (chain-raise.sh) whose build is
#                red for more than an hour, so task B1 had its chance; once per head (task R7)
#   sync-conflict a fork's sync pull request from 'generated' whose merge into main has
#                conflicts, with no open pull request of a branch sync/...-<sha8> (task B4)
#   user-issue   an open issue of somebody without write access, opened in the last 14 days,
#                which nobody of the project answered yet (tasks I1 to I3)
#   security-alert the open Dependabot alerts of severity high or critical of one package, in
#                all repositories (task S)
#   check-issue  an open issue which a check opened (author github-actions, or the label
#                client-configuration), with no open pull request which closes it. Not an
#                issue with the label preview-line: a preview line of Camunda 8 is work in
#                progress, and a red night of it is nobody's work (see B3 in OPERATIONS.md)
#   red-run      the newest run of a workflow on the default branch is red, and it was rerun
#                already or failed more than two hours ago, so task B1 had its chance; not if
#                an open issue of a check reports on a run of that workflow, because the
#                check-issue worker has that one
#   doc-follow-up a pull request of a person merged in the last seven days which changed
#                production code, with no follow-up comment of the app yet (see
#                doc-follow-ups.sh); comes last, because nothing breaks while it waits (task D)
#
# A target is not given to a worker twice within seven days. The label ops-hold keeps an issue
# away from the workers, for example while the maintainer decides.
#
# None starts while the limit of the Claude subscription is used up (task L).
#
# DRY_RUN=1 only prints what it would start.
set -uo pipefail
. "$(dirname "$0")/lib.sh"

ops() { gh_as vanillabp/ops "$@"; }

busy_workers=$(ops run list -R vanillabp/ops -w worker.yaml -L 20 --json status \
  --jq '[.[] | select(.status != "completed")] | length')
if [ "${busy_workers:-0}" -gt 0 ]; then
  summary "A worker is busy; nothing started."
  exit 0
fi

recent_runs=$(worker_runs)
recent=$(jq -r '.[].displayTitle' <<< "${recent_runs:-[]}")
taken() { grep -qxF "Worker $1 $2" <<< "$recent"; }
# Task L: while the limit of the Claude subscription is used up, every worker would end at once
limit_until=$(worker_limits | cut -d' ' -f1 | sort | tail -n 1)
[[ "$limit_until" > "$(date -u +%FT%TZ)" ]] || limit_until=""
# answered_since <repo#number> <time>: did an answer worker start on that thread after <time>?
answered_since() {
  jq -e --arg prefix "Worker answer $1@" --arg time "$2" \
    'any(.[]; (.displayTitle | startswith($prefix)) and .createdAt > $time)' <<< "${recent_runs:-[]}" >/dev/null
}

start() {
  if paused "$1"; then
    return 0
  fi
  if [ -n "$limit_until" ]; then
    summary "Nothing started: the limit of the Claude subscription is used up until $limit_until. Next is $1 $2 $3."
    exit 0
  fi
  if [ -n "${DRY_RUN:-}" ]; then
    summary "Would start a worker: $1 $2 $3 ($4)"
    exit 0
  fi
  ops workflow run worker.yaml -R vanillabp/ops -f kind="$1" -f repository="$2" -f target="$3" -f url="$4"
  summary "Started a worker: $1 $2 $3 ($4)"
  exit 0
}

closing_prs() {
  local owner=${1%/*} name=${1#*/}
  gh_as "$1" api graphql -F owner="$owner" -F name="$name" -F number="$2" -f query='
    query($owner: String!, $name: String!, $number: Int!) {
      repository(owner: $owner, name: $name) { issue(number: $number) {
        closedByPullRequestsReferences(first: 5, includeClosedPrs: false) { totalCount } } } }' \
    --jq '.data.repository.issue.closedByPullRequestsReferences.totalCount' 2>/dev/null
}

# Task R1, the direct case: label and comment Renovate pull requests held back by the stop list
. "$(dirname "$0")/mark-blocked.sh"
mark_blocked

# 0. Answers to the workers
. "$(dirname "$0")/find-answers.sh"
find_answers

# 0b. Fork syncs with conflicts (task B4). The sync workflow of a fork opens its pull request
# from 'generated' itself when the merge into main has conflicts. A worker solves them on a
# branch sync/...-<sha8> from main, as CONTRIBUTING.md of the fork says, and opens a pull
# request a person merges. Once per head of 'generated', and not while such a branch has an
# open pull request already.
forks=" vanillabp/operaton-adapter vanillabp/cibseven-adapter vanillabp/business-cockpit-operaton-adapter vanillabp/business-cockpit-cibseven-adapter "
for repo in $forks; do
  open_prs=$(gh_as "$repo" pr list -R "$repo" --state open --limit 50 \
    --json number,url,headRefName,headRefOid,body,labels 2>/dev/null) || continue
  while read -r number sha url; do
    [ -n "$number" ] || continue
    sha8=$(gh_as "$repo" api "repos/$repo/commits/$sha" --jq '.commit.message' 2>/dev/null \
      | sed -nE '1s/^generated from (BC )?C7 ([0-9a-f]{8}).*/\2/p')
    [ -n "$sha8" ] || continue
    jq -e --arg s "$sha8" 'any(.[]; (.headRefName | startswith("sync/")) and (.headRefName | endswith($s)))' \
      <<< "$open_prs" >/dev/null && continue
    taken sync-conflict "$repo#$number@$sha" && continue
    start sync-conflict "$repo" "$number@$sha" "$url"
  done < <(jq -r '.[] | select(.headRefName == "generated")
                  | select(.body | contains("has conflicts"))
                  | select([.labels[].name] | index("ops-hold") | not)
                  | "\(.number) \(.headRefOid) \(.url)"' <<< "$open_prs")
done

# 0c. Issues of users (tasks I1 to I3): an open issue of somebody without write access, opened
# in the last 14 days, which nobody of the project answered yet: no comment of the app and none of
# a person with write access. The worker gives the first answer and takes it on as a bug, a
# feature request or a question. Pull requests of contributors (I4) are not part of this.
users_since=$(date -u -d '-14 days' +%FT%TZ)
for repo in $(repos); do
  issues=$(gh_as "$repo" api "repos/$repo/issues?state=open&since=$users_since&per_page=100" \
    --jq ".[] | select(.pull_request == null) | select(.created_at > \"$users_since\")
          | select(.user.login | endswith(\"[bot]\") | not)
          | select([.labels[].name] | index(\"ops-hold\") | not)
          | \"\(.number) \(.user.login) \(.comments) \(.html_url)\"" 2>/dev/null)
  while read -r number author comments url; do
    [ -n "$number" ] || continue
    taken user-issue "$repo#$number" && continue
    can_write "$repo" "$author" && continue
    answered=
    if [ "${comments:-0}" -gt 0 ]; then
      for login in $(gh_as "$repo" api "repos/$repo/issues/$number/comments?per_page=100" \
          --jq '.[].user.login' 2>/dev/null | sort -u); do
        if [ "$login" = "$bot" ] || { [[ "$login" != *"[bot]" ]] && can_write "$repo" "$login"; }; then
          answered=1
          break
        fi
      done
    fi
    [ -n "$answered" ] && continue
    start user-issue "$repo" "$number" "$url"
  done <<< "$issues"
done

# 0d. Security alerts (task S): the open Dependabot alerts of severity high or critical, one
# worker per package. A vulnerable library shows up in many alerts at once (one per advisory and
# manifest, and again in each repository which uses it), and one version raise closes them all,
# so the worker takes all alerts of its package in all repositories. It is started for the
# repository with the most of them, a fork last: a fork takes the code of the Camunda 7 adapter
# by the sync. The worker finds where the dependency comes from and raises it, or says what
# holds the fix back.
# Alerts of code scanning and secret scanning go to no worker: they are about our own code and
# our own secrets, and the weekly report points a maintainer to them. A repository whose
# alerts cannot be read (the feature is off, or the app may not read them) has none here.
# The target is the lowest number of an alert of the package in that repository, not the
# package: the name of a worker run is public, and an open alert is not announced.
while read -r repo number url; do
  [ -n "$number" ] || continue
  taken security-alert "$repo#$number" && continue
  start security-alert "$repo" "$number" "$url"
done < <("$(dirname "$0")/security-alerts.sh" dependabot \
  | jq -r -s --arg forks "$forks" '
      [.[] | select((.unreadable | not) and (.severity == "high" or .severity == "critical"))]
      | group_by(.package)[]
      | (group_by(.repository)
         | sort_by(.[0].repository as $repo | [($forks | contains(" " + $repo + " ")), -length])
         | .[0] | min_by(.number)) as $alert
      | "\($alert.repository) \($alert.number) \($alert.url)"')

# 0e. Red pull requests of a chain raise (task R7). Before the other updates, because the pull
# requests of the other repositories wait for the red one.
hour_ago=$(date -u -d '-1 hour' +%FT%TZ)
for repo in $chain_repos; do
  prs=$(gh_as "$repo" pr list -R "$repo" --state open --label chain-raise --limit 20 \
    --json number,url,author,labels,headRefOid,statusCheckRollup \
    --jq "$pr_conditions"".[] | select(of_a_chain_raise and checks_red)
      | select([.statusCheckRollup[].completedAt // empty] | max < \"$hour_ago\")
      | \"\(.number) \(.headRefOid[0:7]) \(.url)\"" 2>/dev/null)
  while read -r number sha url; do
    [ -n "$number" ] || continue
    taken chain-raise "$repo#$number@$sha" && continue
    start chain-raise "$repo" "$number@$sha" "$url"
  done <<< "$prs"
done
# While a raise is open, the chain check issue has nobody else to wait for
raise_open=$(gh_as vanillabp/business-cockpit issue list -R vanillabp/business-cockpit --state open --label chain-raise \
  --json author --jq 'any(.[]; .author.login == "app/vanillabp-ops")' 2>/dev/null)

# 1. Issues which a check opened
for repo in $(repos); do
  [ "$repo" = vanillabp/ops ] && continue
  issues=$(gh_as "$repo" issue list -R "$repo" --state open --limit 100 --json number,title,url,author,labels \
    --jq '.[] | (.labels | map(.name)) as $labels
          | select(.author.login == "app/github-actions" or ($labels | index("client-configuration")))
          | select($labels | (index("ops-hold") or index("preview-line")) | not)
          | select(('"${raise_open:-false}"' and (.title | startswith("Chain check:"))) | not)
          | "\(.number) \(.url)"' 2>/dev/null)
  while read -r number url; do
    [ -n "$number" ] || continue
    taken check-issue "$repo#$number" && continue
    [ "$(closing_prs "$repo" "$number")" = 0 ] || continue
    start check-issue "$repo" "$number" "$url"
  done <<< "$issues"
done

# 1b. The same update in several repositories, or one in a fork (task R8). Before the single
# updates, so the worker of a single one can read what was found out for all of them.
while read -r repo number id url; do
  [ -n "$number" ] || continue
  taken update-group "$repo#$number@$id" && continue
  start update-group "$repo" "$number@$id" "$url"
done < <("$(dirname "$0")/update-groups.sh" \
  | jq -r 'select(.settled and .assessment == null) | "\(.lead.repository) \(.lead.number) \(.id) \(.lead.url)"')

# 2. Minor and major updates of Renovate (task R3). Forks take their updates by the sync.
for repo in $(repos); do
  [ "$repo" = vanillabp/ops ] && continue
  [[ "$forks" == *" $repo "* ]] && continue
  prs=$(gh_as "$repo" pr list -R "$repo" --state open --limit 100 \
    --json number,url,author,labels,body,headRefOid,statusCheckRollup \
    --jq "$pr_conditions"'.[] | select(minor_update_for_worker) | "\(.number) \(.headRefOid) \(.url)"' 2>/dev/null)
  while read -r number head url; do
    [ -n "$number" ] || continue
    sha=${head:0:7}
    taken minor-update "$repo#$number@$sha" && continue
    runs_ended "$repo" "$head" || continue
    start minor-update "$repo" "$number@$sha" "$url"
  done <<< "$prs"
done

# 3. Red runs on the default branch
limit=$(date -u -d '-2 hours' +%FT%TZ)
for repo in $(repos); do
  [ "$repo" = vanillabp/ops ] && continue
  default=$(gh_as "$repo" api "repos/$repo" --jq .default_branch 2>/dev/null) || continue
  active=$(active_workflows "$repo")
  reported=$(reported_workflows "$repo")
  runs=$(gh_as "$repo" api "repos/$repo/actions/runs?branch=$default&status=completed&per_page=100" \
    --jq "[.workflow_runs[] | select(.workflow_id | IN($active[])) | select(.workflow_id | IN($reported[]) | not)] | group_by(.workflow_id)[] | max_by(.created_at)
          | select(.conclusion == \"failure\" or .conclusion == \"timed_out\")
          | select(.run_attempt > 1 or .updated_at < \"$limit\")
          | \"\(.workflow_id) \(.html_url)\"" 2>/dev/null)
  while read -r workflow url; do
    [ -n "$workflow" ] || continue
    taken red-run "$repo:$workflow" && continue
    start red-run "$repo" "$workflow" "$url"
  done <<< "$runs"
done

# 4. Documentation follow-up (task D): a merged pull request which changed production code gets
# a worker which brings the change into the wiki, the skills and the blueprints. It ends with a
# comment with the marker <!-- doc-follow-up --> on the pull request, so the pull request drops
# out of the list. A rule on the changed files starts it, not a label, so nobody has to remember
# to set one. Last, because the other work fixes something which is broken now.
while read -r repo number url; do
  [ -n "$number" ] || continue
  taken doc-follow-up "$repo#$number" && continue
  start doc-follow-up "$repo" "$number" "$url"
done < <("$(dirname "$0")/doc-follow-ups.sh" \
  | jq -r 'select((.unreadable | not) and .follow_up == null) | "\(.repository) \(.number) \(.url)"')

summary "Nothing for a worker."

# Shared helpers of the scripts in bin/. Sourced, not run.
#
# The GitHub App has one installation per organisation, and each installation has its
# own token: GH_TOKEN_VANILLABP, GH_TOKEN_BLUEPRINTS and GH_TOKEN_PHACTUM.

ops_root="$(CDPATH= cd -- "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

repos() {
  grep -v '^#' "$ops_root/repos.txt" | grep .
}

token_for() {
  case "$1" in
    vanillabp-blueprints/*) echo "$GH_TOKEN_BLUEPRINTS" ;;
    Phactum/*) echo "${GH_TOKEN_PHACTUM:?}" ;;
    *) echo "$GH_TOKEN_VANILLABP" ;;
  esac
}

# gh_as <owner/repo> <gh arguments...>: runs gh with the token of the repository's organisation
gh_as() {
  local repo=$1
  shift
  GH_TOKEN="$(token_for "$repo")" gh "$@"
}

# can_write <repo> <login>: does the account have write access to the repository, by whatever
# way: an owner, a member of a team, an organization role or a direct invitation? Asks GitHub for
# the permission itself. The author association of a comment is no use for this: the token of
# the app sees a private member of the organization as CONTRIBUTOR, never as MEMBER.
# 'maintain' is reported as 'write'.
can_write() {
  local permission
  permission=$(gh_as "$1" api "repos/$1/collaborators/$2/permission" --jq .permission 2>/dev/null)
  [ "$permission" = admin ] || [ "$permission" = write ]
}

# runs_of <repo>: prints the number of runs of the repository which have not ended. Fails if
# GitHub gives no number: an exhausted API limit answers 403 with a JSON body, and a body that is
# not a number must never read as "nothing runs".
# A run which waits counts too: 'requested', 'waiting' and 'pending' come before 'queued', for
# example while a run waits for another one of its concurrency group. It starts without anybody
# asking for a slot again.
# GitHub's own runs do not count: code scanning, automatic dependency submission and Dependabot
# run with the event 'dynamic'. They are short, they start on every push to the default branch,
# and nobody here waits for them, so they would only hold the slots.
runs_of() {
  local count
  count=$(gh_as "$1" api "repos/$1/actions/runs?per_page=20" \
    --jq '[.workflow_runs[] | select(.event != "dynamic")
           | select(.status | IN("requested", "waiting", "pending", "queued", "in_progress"))] | length' 2>/dev/null) \
    && [[ "$count" =~ ^[0-9]+$ ]] && echo "$count"
}

# weight_of <repo>: how many of the build slots a run of the repository takes. A blueprints run
# weighs 2: its matrix downloads the most from Maven Central and fills the shared CI cache. A run
# of a Camunda 8 repository weighs 2 as well: it builds three release lines side by side. With
# two slots, a run which weighs 2 runs alone: nothing starts beside it, and it starts only when
# nothing runs.
weight_of() {
  case "$1" in
    vanillabp-blueprints/blueprints | vanillabp/camunda8-adapter | vanillabp/business-cockpit-camunda8-adapter) echo 2 ;;
    *) echo 1 ;;
  esac
}

# running_builds: prints "<repo> <weight>" for each repository with a run which has not ended,
# and fails if GitHub did not answer for one of them. The weight comes from weight_of. The runs
# of this repository are left out, because the caller is one of them.
running_builds() {
  local repo count
  for repo in $(repos); do
    [ "$repo" = vanillabp/ops ] && continue
    count=$(runs_of "$repo") || return 1
    if [ "$count" -gt 0 ]; then
      echo "$repo $(weight_of "$repo")"
    fi
  done
}

# busy: prints the first repository with a run queued or in progress, and fails if there is none.
# A repository GitHub gave no answer for counts as busy.
busy() {
  local repo count
  for repo in $(repos); do
    [ "$repo" = vanillabp/ops ] && continue
    if ! count=$(runs_of "$repo") || [ "$count" -gt 0 ]; then
      echo "$repo"
      return 0
    fi
  done
  return 1
}

# in_night_window: true from 22:00 to 6:59 Vienna time, while the nightly builds of nightly.txt
# have the build slots first (task B2)
in_night_window() {
  local hour
  hour=$(TZ=Europe/Vienna date +%-H)
  [ "$hour" -ge 22 ] || [ "$hour" -lt 7 ]
}

# night_date: the date of the night which is running or ended last, as YYYY-MM-DD. A night
# begins at 22:00 Vienna time: today's if it is afternoon or evening, else yesterday's.
night_date() {
  if [ "$(TZ=Europe/Vienna date +%-H)" -ge 12 ]; then
    TZ=Europe/Vienna date +%F
  else
    TZ=Europe/Vienna date -d yesterday +%F
  fi
}

# nightly_pending: prints "<repo> <workflow file>" for each entry of nightly.txt which is due
# this night and was not started yet, in the order of the file. Due means: the workflow is
# active, and the entry names no weekdays or the weekday of the night. Started means a run by
# a schedule or by hand (workflow_dispatch) since 22:00, so a run somebody started is not
# repeated. Fails if GitHub gives no answer: nothing is known then.
# NIGHTLY_SINCE=<UTC time> runs the list once by day, for example before a release: the
# entries count as started from that time on instead of from 22:00.
nightly_pending() {
  local night since weekday repo file days state ran
  night=$(night_date)
  since=${NIGHTLY_SINCE:-$(date -u -d "TZ=\"Europe/Vienna\" $night 22:00" +%FT%TZ)}
  weekday=$(date -d "$night" +%u)
  while read -r repo file days; do
    [ -n "$repo" ] && [ "${repo:0:1}" != "#" ] || continue
    [ -z "$days" ] || grep -q "$weekday" <<< "$days" || continue
    state=$(gh_as "$repo" api "repos/$repo/actions/workflows/$file" --jq .state 2>/dev/null) || return 1
    [ "$state" = active ] || continue
    ran=$(gh_as "$repo" api "repos/$repo/actions/workflows/$file/runs?created=>=$since&per_page=20" \
      --jq '[.workflow_runs[] | select(.event == "schedule" or .event == "workflow_dispatch")] | length' 2>/dev/null)
    [[ "$ran" =~ ^[0-9]+$ ]] || return 1
    [ "$ran" -eq 0 ] && echo "$repo $file"
  done < "$ops_root/nightly.txt"
  return 0
}

# open_overview: prints the number of the open daily overview issue, or nothing
open_overview() {
  gh_as vanillabp/ops issue list -R vanillabp/ops -l daily-overview -s open --json number --jq '.[0].number // empty'
}

# summary <line>: writes the line to the log and to the summary page of the run
summary() {
  echo "$*"
  [ -n "${GITHUB_STEP_SUMMARY:-}" ] && echo "$*" >> "$GITHUB_STEP_SUMMARY"
  return 0
}

# slack_post <text>: posts to the VanillaBP channel; a failure is a warning, not an error.
# Leaves the ts of the message in SLACK_TS, the handle of its thread.
slack_post() {
  local answer
  SLACK_TS=""
  answer=$(jq -n --arg channel "$SLACK_CHANNEL_ID" --arg text "$1" '{channel: $channel, text: $text, unfurl_links: false}' \
    | curl -sS https://slack.com/api/chat.postMessage \
        -H "Authorization: Bearer $SLACK_BOT_TOKEN" \
        -H 'Content-Type: application/json; charset=utf-8' \
        --data @-)
  if [ "$(jq -r .ok <<< "$answer")" = true ]; then
    SLACK_TS=$(jq -r .ts <<< "$answer")
    summary "Posted to Slack."
  else
    echo "::warning title=Slack message not sent::$(jq -r .error <<< "$answer")"
  fi
}

# remember_slack_thread <repo> <number> <ts>: adds the Slack thread of a post about an issue
# of this repository to its body, as a hidden line. Then the search for work copies replies in
# that thread onto the issue and hands them to an answer worker (find-answers.sh).
remember_slack_thread() {
  local body
  body=$(gh_as "$1" api "repos/$1/issues/$2" --jq .body) || return 0
  grep -qF "<!-- slack-ts: $3 -->" <<< "$body" && return 0
  gh_as "$1" api -X PATCH "repos/$1/issues/$2" -f body="$(printf '%s\n\n<!-- slack-ts: %s -->' "$body" "$3")" >/dev/null \
    && summary "Remembered the Slack thread on $1#$2."
}

# reported_run <owner/repo> <issue number>: prints the link of the run an issue of a check reports on.
# The newest comment names it, or the body if there is no comment, because an issue which stays
# open gets a comment for every run which is red again.
reported_run() {
  local text
  text=$(gh_as "$1" issue view "$2" -R "$1" --json body,comments \
    --jq 'if (.comments | length) > 0 then .comments[-1].body else .body end' 2>/dev/null)
  grep -oE "https://github.com/$1/actions/runs/[0-9]+" <<< "$text" | head -n 1
}

# reported_workflows <owner/repo>: prints the ids of the workflows which an open issue of a check
# reports on, as a JSON array. The issue is the report of such a run, so a worker for the red run
# itself would do the work twice. Issues which wait for an answer (client-configuration) do not
# name a run and are left out.
reported_workflows() {
  local number run id ids=""
  for number in $(gh_as "$1" issue list -R "$1" --state open --limit 100 --json number,author,labels \
      --jq '.[] | select(.author.login == "app/github-actions")
            | select([.labels[].name] | index("client-configuration") | not) | .number' 2>/dev/null); do
    run=$(reported_run "$1" "$number")
    [ -n "$run" ] || continue
    id=$(gh_as "$1" api "repos/$1/actions/runs/${run##*/}" --jq .workflow_id 2>/dev/null) || continue
    ids+="$id,"
  done
  echo "[${ids%,}]"
}

# The repositories of the Business Cockpit chain and the versions which bin/chain-raise.sh raises
# in all of them at once (task R7). The names of the versions are those of check-the-chain.sh in
# vanillabp/business-cockpit.
chain_repos="vanillabp/business-cockpit vanillabp/business-cockpit-camunda7-adapter vanillabp/business-cockpit-process-engine-api-adapter vanillabp/business-cockpit-camunda8-adapter vanillabp/business-cockpit-operaton-adapter vanillabp/business-cockpit-cibseven-adapter"
chain_pins="spring-boot quarkus jacoco"

# is_fork <repo>: does the repository take its code from the Camunda 7 side by a sync?
is_fork() {
  case "$1" in
    vanillabp/operaton-adapter | vanillabp/cibseven-adapter | vanillabp/business-cockpit-operaton-adapter | vanillabp/business-cockpit-cibseven-adapter) return 0 ;;
  esac
  return 1
}

# Conditions on a pull request, as jq functions over one entry of `gh pr list --json ...`. The
# workers (find-work.sh, merge-left-updates.sh) and the status of every pull request in the daily
# overview (pr-status.sh) use the same ones, so the overview cannot promise a path which the
# workers do not take. Put it in front of the filter: --jq "$pr_conditions .[] | select(...)".
# A running check run has the conclusion "", never null, so `.conclusion // .state` of a running
# check is "" and does not read as green.
pr_conditions='
def label_names: [.labels[].name];
def has_label($name): label_names | index($name) != null;
# A list without the field author stops the caller here. Otherwise every pull request would count as
# one of somebody else, and nobody would notice.
def by_renovate: (.author // error("the list has no field author")) | .login == "app/renovate";
def renovate_merges_it: .body | test("Automerge\\*\\*: Enabled");
def renovate_leaves_it: .body | contains("**Automerge**: Disabled");
def has_checks: (.statusCheckRollup | length) > 0;
def checks_running: [.statusCheckRollup[] | (.status // "COMPLETED") != "COMPLETED" or (.state // "") == "PENDING"] | any;
# `gh pr list` gives at most 100 checks of a pull request, and one of the blueprints has more. So
# who merges on checks_green also asks for mergeStateStatus CLEAN, which counts all of them.
def checks_green: has_checks and all(.statusCheckRollup[]; (.conclusion // .state) as $c
  | $c == "SUCCESS" or $c == "SKIPPED" or $c == "NEUTRAL");
def checks_red: has_checks and (checks_running | not) and (checks_green | not);
# task R7: the versions of the cockpit chain a Renovate pull request raises, from the rows of its
# table: | [package](...) ... | `from` → `to` | ...
def chain_updates: [(.body // "") | split("\n")[]
  | capture("^\\| \\[(?<package>[^\\]]+)\\].*?`[^`]+` → `(?<to>[^`]+)`")
  | {to: (.to | ltrimstr("v")), pin: (.package
      | if startswith("org.springframework.boot:") then "spring-boot"
        elif startswith("io.quarkus:") then "quarkus"
        elif startswith("org.jacoco:") then "jacoco" else null end)}
  | select(.pin)] | unique;
def in_the_chain: (.url // "") | test("^https://github\\.com/vanillabp/business-cockpit(-(camunda7|camunda8|process-engine-api|operaton|cibseven)-adapter)?/pull/");
def is_chain_update: by_renovate and in_the_chain and (chain_updates | length) > 0;
def of_a_chain_raise: .author.login == "app/vanillabp-ops" and has_label("chain-raise");
# task R3: a minor or major update whose build has finished, for a minor-update worker
def minor_update_for_worker: by_renovate and ((has_label("stop-list") or has_label("ops-hold")) | not)
  and renovate_leaves_it and has_checks and (checks_running | not) and (is_chain_update | not);
# task R3: the minor-update worker read this commit and found nothing to change. It does not wait
# for a build slot itself, it leaves the merge to merge-left-updates.sh with this hidden line.
def approved_by_worker: . as $pr | minor_update_for_worker and any((.comments // [])[];
  .author.login == "vanillabp-ops" and (.body | contains("<!-- ops-worker-merge: \($pr.headRefOid) -->")));
def merge_for_worker: approved_by_worker and (.isDraft | not) and (has_label("from-user-issue") | not)
  and .mergeStateStatus == "CLEAN" and checks_green;
# A maintainer, or an agent who works for one, has it already: nobody has to be told about it.
# After three days without a change it counts as left alone and is named again.
def in_hand: has_label("in-hand") and .updatedAt > (now - 3 * 86400 | todate);
# task R2: an update Renovate should have merged by itself, opened before $day_ago
def left_by_renovate($day_ago): by_renovate and (.isDraft | not) and .createdAt < $day_ago
  and (is_chain_update | not) and renovate_merges_it and ((has_label("stop-list") or has_label("ops-hold")) | not) and (has_label("from-user-issue") | not)
  and .mergeStateStatus == "CLEAN" and checks_green;
'

# runs_ended <repo> <head sha>: did every workflow run of the commit end? checks_running sees only the
# first 100 checks of a pull request, so it can miss a job of the blueprints which still runs.
# If GitHub gives no answer, the answer is no.
runs_ended() {
  gh_as "$1" api "repos/$1/actions/runs?head_sha=$2&per_page=100" \
    --jq '.total_count > 0 and all(.workflow_runs[]; .status == "completed")' 2>/dev/null | grep -qx true
}

# paused <kind>: is that kind of worker paused in paused-workers.txt? A maintainer pauses a kind
# while people do the same work by hand, for example a wave of stories on the security alerts,
# so a worker and a person do not raise the same version twice.
paused() {
  grep -v '^#' "$ops_root/paused-workers.txt" 2>/dev/null | grep -qxF "$1"
}

# worker_limits: prints "<end of the limit> <id of the run>" for each worker of the last eight days
# which hit the limit of the Claude subscription (task L). Such a worker leaves a hidden line in its
# comment on the daily overview (record-worker-result.sh), and only a comment of the app counts.
worker_limits() {
  gh_as vanillabp/ops api --paginate \
    "repos/vanillabp/ops/issues/comments?since=$(date -u -d '-8 days' +%FT%TZ)&per_page=100" \
    --jq '.[] | select(.user.login == "vanillabp-ops[bot]")
          | .body | capture("<!-- ops-worker-limit: (?<until>[0-9TZ:-]+) (?<run>[0-9]+) -->") | "\(.until) \(.run)"' 2>/dev/null
}

# worker_retries: prints "<id of the run> <kind> <repo>#<target>" for each worker of the last eight
# days which only something technical stopped. Such a worker leaves a hidden line in its comment on
# the daily overview (record-worker-result.sh), at most one per target.
worker_retries() {
  gh_as vanillabp/ops api --paginate \
    "repos/vanillabp/ops/issues/comments?since=$(date -u -d '-8 days' +%FT%TZ)&per_page=100" \
    --jq '.[] | select(.user.login == "vanillabp-ops[bot]")
          | .body | capture("<!-- ops-worker-retry: (?<run>[0-9]+) (?<target>[^ ]+ [^ ]+) -->") | "\(.run) \(.target)"' 2>/dev/null
}

# worker_runs: the runs of the workflow "Worker" of the last seven days as JSON. A run which hit
# the limit of the subscription, or which is to be tried once more, is left out: its target is
# free again.
worker_runs() {
  local limited
  limited=$({ worker_limits | cut -d' ' -f2; worker_retries | cut -d' ' -f1; } \
    | jq -R -s -c '[split("\n")[] | select(. != "") | tonumber]')
  gh_as vanillabp/ops run list -R vanillabp/ops -w worker.yaml -L 200 --json databaseId,displayTitle,createdAt,status \
    --jq "[.[] | select(.createdAt > \"$(date -u -d '-7 days' +%FT%TZ)\")
           | select(.databaseId | IN(${limited:-[]}[]) | not)]"
}

# recent_worker_runs: prints the titles of the runs of the workflow "Worker" of the last seven
# days, such as "Worker minor-update vanillabp/camunda8-adapter#375@1a2b3c4". A target is given
# to a worker at most once in seven days, so these say what was taken. With the argument
# "ended", the runs which still go on are left out: their worker has said nothing final yet.
recent_worker_runs() {
  worker_runs | jq -r --arg which "${1:-}" '.[] | select($which != "ended" or .status == "completed") | .displayTitle'
}

# ga_releases <owner/repo>: prints "<tag> <published at>" for each release which is no draft,
# no pre-release and has a plain version as its tag (v4.2.1, 8.10.14, 3.40.2.1). That leaves
# out tags like 2.2.4-SNAPSHOT, which Operaton marks as a pre-release, and 4.0.0.CR1.
# Fails if GitHub gives no answer. Reads $since of the caller, a UTC time. The first page of 100
# is enough: the busiest repository, camunda/camunda, publishes about 20 releases a week; a page
# which does not reach back to $since says so on stderr.
ga_releases() {
  local list
  list=$(gh_as vanillabp/ops api "repos/$1/releases?per_page=100" \
    --jq '.[] | select((.draft or .prerelease) | not) | "\(.tag_name) \(.published_at)"') || return 1
  if [ "$(wc -l <<< "$list")" -ge 100 ] && [[ "$(tail -n 1 <<< "$list" | cut -d' ' -f2)" > "$since" ]]; then
    echo "$1 published more than 100 releases since $since; the list is cut." >&2
  fi
  grep -E '^v?[0-9]+(\.[0-9]+)+ ' <<< "$list"
  return 0
}

# new_releases <name> <owner/repo>: one line of the report with the releases since $since
new_releases() {
  local list new error
  error=$(mktemp)
  if ! list=$(ga_releases "$2" 2> "$error"); then
    echo "- $1 ([$2](https://github.com/$2/releases)): could not be read."
    rm -f "$error"
    return
  fi
  new=$(awk -v since="$since" '$2 >= since { print $1 }' <<< "$list" | sort -V -r | paste -sd, - | sed 's/,/, /g')
  echo "- $1 ([$2](https://github.com/$2/releases)): ${new:-nothing new}$( [ -s "$error" ] && echo " ($(cat "$error"))")"
  rm -f "$error"
}

# active_workflows <owner/repo>: prints the ids of the repository's active workflows as a JSON
# array. Runs of a deleted or disabled workflow say nothing about the state of a branch.
active_workflows() {
  gh_as "$1" api "repos/$1/actions/workflows?per_page=100" --jq '[.workflows[] | select(.state == "active") | .id]' 2>/dev/null || echo '[]'
}

#!/bin/bash
# Task B1 of OPERATIONS.md: reruns the failed jobs of a run once, if they failed because
# of the infrastructure and not because of the code:
#
#   429 of Maven Central or npm   rerun 30 minutes after the failure
#   502 or 503 of GitHub          rerun 5 minutes after the failure
#   runner lost                   rerun at once
#
# Only first attempts are rerun, so every run gets one rerun at most. A run is left alone
# if a newer run of the same workflow on the same branch exists. At most one rerun per
# call, and only while no run is queued or in progress in any repository, because a rerun
# right after a 429 makes Maven Central's block longer.
#
# DRY_RUN=1 only prints what would be rerun, and also looks while runs are in progress.
set -uo pipefail
. "$(dirname "$0")/lib.sh"

if [ -z "${DRY_RUN:-}" ] && blocking=$(busy); then
  summary "Nothing rerun: $blocking has a run queued or in progress."
  exit 0
fi

since=$(date -u -d '-24 hours' +%Y-%m-%dT%H:%M:%SZ)
now=$(date -u +%s)

# classify <text>: prints "429", "5xx", "runner" or nothing
classify() {
  if grep -qiE 'Too Many Requests|(status|code|HTTP|error)[^0-9]{0,12}429' <<< "$1"; then
    echo 429
  elif grep -qiE 'Bad Gateway|Service Unavailable|(status|code|HTTP|error)[^0-9]{0,12}50[23]' <<< "$1"; then
    echo 5xx
  elif grep -qiE 'runner has received a shutdown signal|lost communication with the server' <<< "$1"; then
    echo runner
  fi
}

wait_for() {
  case "$1" in
    429) echo 1800 ;;
    5xx) echo 300 ;;
    *) echo 0 ;;
  esac
}

# A job log with colours holds terminal escape sequences, and a newer gh refuses to print
# those unless it is told to. An older gh does not know the flag.
log_flags=()
if gh api --help | grep -q -- --allow-escape-sequences; then
  log_flags=(--allow-escape-sequences)
fi

for repo in $(repos); do
  runs=$(gh_as "$repo" api "repos/$repo/actions/runs?status=failure&created=%3E%3D$since&per_page=50" \
    --jq '.workflow_runs[] | select(.run_attempt == 1) | "\(.id) \(.workflow_id) \(.updated_at) \(.head_branch | @base64) \(.html_url)"' 2>/dev/null) || continue
  while read -r id workflow updated branch64 url; do
    [ -n "$id" ] || continue
    branch=$(base64 -d <<< "$branch64")

    newest=$(gh_as "$repo" api "repos/$repo/actions/workflows/$workflow/runs?branch=$(jq -rn --arg b "$branch" '$b|@uri')&per_page=1" \
      --jq '.workflow_runs[0].id' 2>/dev/null)
    [ "$newest" = "$id" ] || continue

    text=""
    for job in $(gh_as "$repo" api --paginate "repos/$repo/actions/runs/$id/jobs?filter=latest&per_page=100" \
        --jq '.jobs[] | select(.conclusion == "failure") | .id' 2>/dev/null); do
      text+=$(gh_as "$repo" api "repos/$repo/check-runs/$job/annotations" --jq '.[].message' 2>/dev/null)
      text+=$'\n'
      if log=$(gh_as "$repo" api "${log_flags[@]}" "repos/$repo/actions/jobs/$job/logs"); then
        text+=$(tail -n 300 <<< "$log")
      else
        echo "Could not read the log of job $job of $url, only its annotations count." >&2
      fi
      text+=$'\n'
    done
    kind=$(classify "$text")
    [ -n "$kind" ] || continue

    age=$(( now - $(date -u -d "$updated" +%s) ))
    if [ "$age" -lt "$(wait_for "$kind")" ]; then
      summary "Waiting with $url ($kind), failed $((age / 60)) minutes ago."
      continue
    fi

    if [ -n "${DRY_RUN:-}" ]; then
      summary "Would rerun $url ($kind)."
      continue
    fi
    if gh_as "$repo" api -X POST "repos/$repo/actions/runs/$id/rerun-failed-jobs" >/dev/null; then
      line="Reran the failed jobs of $url ($kind)."
      summary "$line"
      issue=$(open_overview)
      [ -n "$issue" ] && gh_as vanillabp/ops issue comment "$issue" -R vanillabp/ops --body "$line" >/dev/null
    else
      summary "Could not rerun $url ($kind)."
    fi
    exit 0
  done <<< "$runs"
done

summary "No run to rerun."

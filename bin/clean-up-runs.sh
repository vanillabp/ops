#!/bin/bash
# Task C2 of OPERATIONS.md: deletes old workflow runs of this repository. The ticker starts
# about 150 runs a day, and GitHub deletes only their logs (after 90 days), never the runs.
#
#   Worker              kept 90 days: the daily overview links each worker run as its record,
#                       and the search for work reads them to give a target only once a week
#   Daily overview      kept 30 days: the issue is the record, the run only its making-of
#   everything else     kept 7 days: reruns, searches, ticker, weekly report, keepalive
#
# Runs which have not finished are never deleted. DRY_RUN=1 only counts.
set -uo pipefail
repo=${GITHUB_REPOSITORY:-vanillabp/ops}

days_for() {
  case "$1" in
    worker.yaml) echo 90 ;;
    daily-overview.yaml) echo 30 ;;
    *) echo 7 ;;
  esac
}

deleted=0
for workflow in $(gh api "repos/$repo/actions/workflows?per_page=100" --jq '.workflows[].path | split("/") | last'); do
  before=$(date -u -d "-$(days_for "$workflow") days" +%F)
  # each pass reads the oldest page left; deleting shifts the pages, so page 1 again
  for _ in $(seq 30); do
    ids=$(gh api "repos/$repo/actions/workflows/$workflow/runs?status=completed&created=%3C$before&per_page=100" \
      --jq '.workflow_runs[].id' 2>/dev/null)
    [ -n "$ids" ] || break
    if [ -n "${DRY_RUN:-}" ]; then
      deleted=$((deleted + $(wc -l <<< "$ids")))
      break
    fi
    for id in $ids; do
      gh api -X DELETE "repos/$repo/actions/runs/$id" >/dev/null 2>&1 && deleted=$((deleted + 1))
    done
  done
done

line="Deleted $deleted old runs${DRY_RUN:+ (dry run, first page per workflow only)}."
echo "$line"
[ -n "${GITHUB_STEP_SUMMARY:-}" ] && echo "$line" >> "$GITHUB_STEP_SUMMARY"
exit 0

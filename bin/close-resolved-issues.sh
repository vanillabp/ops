#!/bin/bash
# Closes the issues of checks whose finding is gone, before the daily overview is collected,
# so the overview names no issue which is none any more.
#
# An issue counts when github-actions opened it, it has no label client-configuration (those
# wait for an answer, not for a green run) and no label ops-hold. Its newest comment, or its
# body if it has none, links the run it reports on. If the newest completed run of that
# workflow on the default branch is green, the issue is closed with a comment naming that run.
#
# DRY_RUN=1 only prints what it would close.
set -uo pipefail
. "$(dirname "$0")/lib.sh"

for repo in $(repos); do
  [ "$repo" = vanillabp/ops ] && continue
  # --author does not find app authors, so the author is filtered here
  numbers=$(gh_as "$repo" issue list -R "$repo" --state open --limit 100 --json number,author,labels \
    --jq '.[] | select(.author.login == "app/github-actions")
          | select([.labels[].name] | (index("client-configuration") or index("ops-hold")) | not) | .number' 2>/dev/null)
  for number in $numbers; do
    text=$(gh_as "$repo" issue view "$number" -R "$repo" --json body,comments \
      --jq 'if (.comments | length) > 0 then .comments[-1].body else .body end' 2>/dev/null)
    run=$(grep -oE "https://github.com/$repo/actions/runs/[0-9]+" <<< "$text" | head -n 1)
    [ -n "$run" ] || continue
    workflow=$(gh_as "$repo" api "repos/$repo/actions/runs/${run##*/}" --jq .workflow_id 2>/dev/null) || continue
    default=$(gh_as "$repo" api "repos/$repo" --jq .default_branch 2>/dev/null) || continue
    newest=$(gh_as "$repo" api "repos/$repo/actions/workflows/$workflow/runs?branch=$default&status=completed&per_page=1" \
      --jq '.workflow_runs[0] | "\(.conclusion) \(.html_url) \(.name)"' 2>/dev/null)
    read -r conclusion url name <<< "$newest"
    [ "$conclusion" = success ] || continue
    if [ -n "${DRY_RUN:-}" ]; then
      summary "Would close $repo#$number: the newest run of $name is green ($url)."
      continue
    fi
    if gh_as "$repo" issue close "$number" -R "$repo" \
        --comment "Closed by vanillabp/ops: the newest run of \"$name\" on $default is green: $url" >/dev/null; then
      summary "Closed $repo#$number: the newest run of $name is green ($url)."
    fi
  done
done

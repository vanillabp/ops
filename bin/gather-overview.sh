#!/bin/bash
# Task O of OPERATIONS.md, first half: collects what the daily overview is written from
# into the directory given as $1. Claude reads only these files; it gets no token.
set -uo pipefail
. "$(dirname "$0")/lib.sh"
out=${1:?directory}
mkdir -p "$out"

# Project boards of both organisations, with the status of every item and when it was set
project_query='query($org: String!, $cursor: String) {
  organization(login: $org) {
    projectsV2(first: 30) {
      nodes {
        number title url closed
        items(first: 100, after: $cursor) {
          nodes {
            type
            status: fieldValueByName(name: "Status") {
              ... on ProjectV2ItemFieldSingleSelectValue { name updatedAt }
            }
            content {
              ... on DraftIssue { title body updatedAt }
              ... on Issue { title body url state updatedAt repository { nameWithOwner } }
              ... on PullRequest { title body url state isDraft updatedAt repository { nameWithOwner } }
            }
          }
        }
      }
    }
  }
}'
for org in vanillabp vanillabp-blueprints; do
  gh_as "$org/x" api graphql -f query="$project_query" -F org="$org" \
    --jq '[.data.organization.projectsV2.nodes[] | select(.closed | not) | {
      project: .title, url,
      items: [.items.nodes[] | select(.status.name != "Done") | {
        status: .status.name, statusSince: .status.updatedAt, type,
        title: .content.title, url: .content.url, repository: .content.repository.nameWithOwner,
        isDraft: .content.isDraft,
        hasAcceptanceCriteria: (if .status.name == "Ready" then (.content.body // "" | test("(^|\\n)#+ *(done when|acceptance criteria)"; "i")) else null end)
      }]
    } | select(.items | length > 0)]'
done | jq -s 'add' > "$out/projects.json"

# Open pull requests, red runs on the default branch and runs waiting for approval, per repository
: > "$out/pull-requests.jsonl"
: > "$out/red-runs.jsonl"
: > "$out/runs-waiting-for-approval.jsonl"
for repo in $(repos); do
  gh_as "$repo" pr list -R "$repo" --state open --limit 100 \
    --json number,title,url,author,isDraft,createdAt,updatedAt,reviewDecision,mergeStateStatus,labels \
    --jq ".[] | . + {repository: \"$repo\", author: .author.login, labels: [.labels[].name]}" \
    >> "$out/pull-requests.jsonl" 2>/dev/null

  default=$(gh_as "$repo" api "repos/$repo" --jq .default_branch 2>/dev/null)
  gh_as "$repo" api "repos/$repo/actions/runs?branch=$default&status=completed&per_page=100" \
    --jq "[.workflow_runs[]] | group_by(.workflow_id)[] | max_by(.created_at)
          | select(.conclusion == \"failure\" or .conclusion == \"timed_out\")
          | {repository: \"$repo\", workflow: .name, url: .html_url, attempt: .run_attempt, since: .created_at}" \
    >> "$out/red-runs.jsonl" 2>/dev/null

  gh_as "$repo" api "repos/$repo/actions/runs?status=action_required&per_page=20" \
    --jq ".workflow_runs[] | {repository: \"$repo\", workflow: .name, url: .html_url, actor: .actor.login, since: .created_at}" \
    >> "$out/runs-waiting-for-approval.jsonl" 2>/dev/null
done

# What the workers did: the comments on the open overview issue
previous=$(open_overview)
if [ -n "$previous" ]; then
  gh_as vanillabp/ops issue view "$previous" -R vanillabp/ops --json number,url,comments \
    --jq '{number, url, comments: [.comments[] | {author: .author.login, createdAt, body}]}' > "$out/previous-overview.json"
else
  echo '{}' > "$out/previous-overview.json"
fi

# State of this repository's workflows (task K) and the remaining API quota (task L)
gh_as vanillabp/ops api repos/vanillabp/ops/actions/workflows \
  --jq '[.workflows[] | {name, path, state}]' > "$out/ops-workflows.json"
{
  echo "{"
  echo "\"vanillabp\": $(GH_TOKEN=$GH_TOKEN_VANILLABP gh api rate_limit --jq '.resources.core | {remaining, limit}'),"
  echo "\"vanillabp-blueprints\": $(GH_TOKEN=$GH_TOKEN_BLUEPRINTS gh api rate_limit --jq '.resources.core | {remaining, limit}')"
  echo "}"
} > "$out/rate-limits.json"

jq -n --arg date "$(TZ=Europe/Vienna date +%F)" --arg weekday "$(TZ=Europe/Vienna date +%A)" \
  '{date: $date, weekday: $weekday}' > "$out/today.json"
cp "$ops_root/STOP-LIST.md" "$ops_root/OPERATIONS.md" "$out/"

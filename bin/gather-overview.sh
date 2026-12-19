#!/bin/bash
# Task O of OPERATIONS.md, first half: collects what the daily overview is written from
# into the directory given as $1. Claude reads only these files; it gets no token.
set -uo pipefail
. "$(dirname "$0")/lib.sh"
out=${1:?directory}
mkdir -p "$out"

# Project boards of both organisations, with the status of every item and when it was set.
# A board has more than 100 items with the done ones, so the items are read page by page.
items_query='query($org: String!, $number: Int!, $endCursor: String) {
  organization(login: $org) {
    projectV2(number: $number) {
      items(first: 100, after: $endCursor) {
        pageInfo { hasNextPage endCursor }
        nodes {
          type
          status: fieldValueByName(name: "Status") {
            ... on ProjectV2ItemFieldSingleSelectValue { name updatedAt }
          }
          content {
            ... on DraftIssue { title body }
            ... on Issue { title body url repository { nameWithOwner } }
            ... on PullRequest { title body url isDraft repository { nameWithOwner } }
          }
        }
      }
    }
  }
}'
for org in vanillabp vanillabp-blueprints; do
  gh_as "$org/x" api graphql -F org="$org" \
    -f query='query($org: String!) { organization(login: $org) { projectsV2(first: 50) { nodes { number title url closed } } } }' \
    --jq '.data.organization.projectsV2.nodes[] | select(.closed | not) | "\(.number)\t\(.url)\t\(.title)"' |
  while IFS=$'\t' read -r number url title; do
    gh_as "$org/x" api graphql --paginate -F org="$org" -F number="$number" -f query="$items_query" \
      --jq '.data.organization.projectV2.items.nodes[] | select(.status.name != "Done") | {
        status: .status.name, statusSince: .status.updatedAt, type,
        title: .content.title, url: .content.url, repository: .content.repository.nameWithOwner,
        isDraft: .content.isDraft,
        hasAcceptanceCriteria: (if .status.name == "Ready" then (.content.body // "" | test("(^|\\n)#+ *(done when|acceptance criteria)"; "i")) else null end)
      }' | jq -s --arg project "$title" --arg url "$url" '{project: $project, url: $url, items: .} | select(.items | length > 0)'
  done
done | jq -s '.' > "$out/projects.raw.json"

# Count by script, so the overview does not count by reading: per project the items per status,
# the items in progress or in review for more than 5 working days (7 calendar days), and the
# items in Ready without "Done when" or "Acceptance criteria"
jq --arg limit "$(date -u -d '-7 days' +%FT%TZ)" '[.[] | {
    project, url,
    counts: (reduce ("Backlog", "Ready", "In progress", "In review") as $s ({}; .[$s] = 0)
             + (.items | group_by(.status) | map({(.[0].status // "No status"): length}) | add // {})),
    longInProgressOrReview: [.items[] | select((.status == "In progress" or .status == "In review") and .statusSince < $limit)
                             | {title, url, status, statusSince}],
    readyWithoutAcceptanceCriteria: [.items[] | select(.status == "Ready" and .hasAcceptanceCriteria == false) | {title, url}]
  }]' "$out/projects.raw.json" > "$out/boards.json"
rm "$out/projects.raw.json"

# The table of the boards, rendered here so that it looks the same every day
{
  echo "| Project | Backlog | Ready | In progress | In review |"
  echo "|---------|--------:|------:|------------:|----------:|"
  jq -r '.[] | "| [\(.project)](\(.url)) | \(.counts.Backlog) | \(.counts.Ready) | \(.counts["In progress"]) | \(.counts["In review"]) |"' "$out/boards.json"
  jq -r '"| **All** | \(map(.counts.Backlog) | add) | \(map(.counts.Ready) | add) | \(map(.counts["In progress"]) | add) | \(map(.counts["In review"]) | add) |"' "$out/boards.json"
} > "$out/boards-table.md"

# Open pull requests, red runs on the default branch and runs waiting for approval, per repository
: > "$out/pull-requests.jsonl"
: > "$out/renovate-pull-requests.jsonl"
: > "$out/issues.jsonl"
: > "$out/red-runs.jsonl"
: > "$out/runs-waiting-for-approval.jsonl"
: > "$out/unreadable.jsonl"
# A list which could not be read is written down here with gh's error, so that the overview can
# say so. Without it a failed call and a repository without entries look the same: an empty file.
unreadable() {
  jq -n -c --arg repository "$1" --arg list "$2" --rawfile error "$out/.error" \
    '{repository: $repository, list: $list, error: ($error | rtrimstr("\n"))}' >> "$out/unreadable.jsonl"
}
# A pull request of a maintainer which changed in the last three days comes from ongoing
# development in an interactive session; the overview leaves it out to stay short. Once it
# lies still for three days it shows up, because then it was probably forgotten.
quiet_since=$(date -u -d '-3 days' +%FT%TZ)
for repo in $(repos); do
  # who may write is asked per author (can_write in lib.sh), not read from author_association
  in_development=$(gh_as "$repo" api "repos/$repo/pulls?state=open&per_page=100" \
      --jq ".[] | select(.user.type == \"User\" and .updated_at > \"$quiet_since\")
                | \"\(.number) \(.user.login)\"" 2>/dev/null \
    | while read -r number login; do
        can_write "$repo" "$login" && echo "$number"
      done | jq -s -c . 2>/dev/null)
  gh_as "$repo" pr list -R "$repo" --state open --limit 100 --search "-author:app/renovate" \
    --json number,title,url,author,isDraft,createdAt,updatedAt,reviewDecision,mergeStateStatus,labels \
    --jq ".[] | select(.number as \$n | ${in_development:-[]} | index(\$n) | not)
          | . + {repository: \"$repo\", author: .author.login, labels: [.labels[].name]}" \
    >> "$out/pull-requests.jsonl" 2>"$out/.error" || unreadable "$repo" pull-requests

  gh_as "$repo" pr list -R "$repo" --state open --limit 100 --author app/renovate \
    --json number,title,url,createdAt,mergeStateStatus \
    --jq ".[] | . + {repository: \"$repo\"}" \
    >> "$out/renovate-pull-requests.jsonl" 2>"$out/.error" || unreadable "$repo" renovate-pull-requests

  # Open issues, without the Dependency Dashboard of Renovate. "fromCheck" marks the ones a check
  # opened; they are what the workers take.
  if [ "$repo" != vanillabp/ops ]; then
    gh_as "$repo" issue list -R "$repo" --state open --limit 100 \
      --json number,title,url,author,labels,createdAt,body \
      --jq ".[] | select(.author.login != \"app/renovate\") | (.labels | map(.name)) as \$labels
            | {repository: \"$repo\", number, title, url, author: .author.login, labels: \$labels, createdAt,
               foundIn: ([(.body // \"\") | capture(\"Found in:\\\\*\\\\* *(?<line>[^\\n]+)\")] | .[0].line),
               fromCheck: (.author.login == \"app/github-actions\" or (\$labels | index(\"client-configuration\") != null))}" \
      >> "$out/issues.jsonl" 2>"$out/.error" || unreadable "$repo" issues
  fi

  default=$(gh_as "$repo" api "repos/$repo" --jq .default_branch 2>/dev/null)
  active=$(active_workflows "$repo")
  gh_as "$repo" api "repos/$repo/actions/runs?branch=$default&status=completed&per_page=100" \
    --jq "[.workflow_runs[] | select(.workflow_id | IN($active[]))] | group_by(.workflow_id)[] | max_by(.created_at)
          | select(.conclusion == \"failure\" or .conclusion == \"timed_out\")
          | {repository: \"$repo\", workflow: .name, url: .html_url, attempt: .run_attempt, since: .created_at}" \
    >> "$out/red-runs.jsonl" 2>"$out/.error" || unreadable "$repo" red-runs

  gh_as "$repo" api "repos/$repo/actions/runs?status=action_required&per_page=20" \
    --jq ".workflow_runs[] | {repository: \"$repo\", workflow: .name, url: .html_url, actor: .actor.login, since: .created_at}" \
    >> "$out/runs-waiting-for-approval.jsonl" 2>"$out/.error" || unreadable "$repo" runs-waiting-for-approval
done
rm -f "$out/.error"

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

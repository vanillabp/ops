#!/bin/bash
# Task D of OPERATIONS.md: the merged pull requests which may need a documentation follow-up,
# one JSON object per line. Used by find-work.sh to start a doc-follow-up worker and by
# weekly-report.sh to count the follow-ups. Needs no AI.
#
# A pull request is in scope if all of these hold:
# - it was merged into the default branch in the last DOC_FOLLOW_UP_DAYS days (7 by default),
# - its repository is in repos.txt, but is not a fork (the docs of a fork follow the Camunda 7
#   adapter), not vanillabp/ops, not development-workspace, not one of the places a
#   follow-up goes to (vanillabp/skills, the blueprints), and not one of the showcases, whose
#   code the skills create, so a change there has nothing the docs have to follow,
# - its author is a person, not a bot (Renovate, Dependabot, github-actions, this app),
# - it has no label ops-hold,
# - it changed production code: a file below a src/ folder which is not a test, or an OpenAPI
#   file. A change of tests, build files, CI or docs alone changes nothing a user sees.
#
# Each object has repository, number, title, url, author, merged_at, and follow_up and
# followed_at: the link and time of the app's comment with the marker <!-- doc-follow-up -->,
# or null if there is none yet. That comment is the only state of task D, so nothing else is
# stored. A pull request with such a comment is listed without looking at its files again.
#
# A repository GitHub gives no answer for is printed as {"repository": ..., "unreadable": true},
# never as "nothing merged".
set -uo pipefail
. "$(dirname "$0")/lib.sh"

days=${DOC_FOLLOW_UP_DAYS:-7}
since=$(date -u -d "-$days days" +%FT%TZ)
# The task starts with the merges from the day it went live, not with a backlog of the weeks
# before: about 20 pull requests of earlier waves would each cost a worker run, and their
# documentation was looked after by hand.
not_before=2026-12-22T00:00:00Z
[[ "$since" > "$not_before" ]] || since=$not_before
bot='vanillabp-ops[bot]'
skip=" vanillabp/operaton-adapter vanillabp/cibseven-adapter vanillabp/business-cockpit-operaton-adapter vanillabp/business-cockpit-cibseven-adapter vanillabp/ops vanillabp/development-workspace vanillabp/skills vanillabp-blueprints/blueprints vanillabp-blueprints/showcase-vuejs vanillabp-blueprints/showcase-react "
# What counts as production code, and what is a test although it has a src/ folder: the test
# sources of a Maven module, a test project at the top (like test/angular-cockpit/src in the
# module kit), and the test files of a JavaScript package. Not any folder named test, because a
# Java package may be called so: test-utils/src/main/java/.../test/utils/Await.java is
# production code a user calls.
production='(^|/)(src|openapi)/'
tests='(^|/)src/(test|it)/|^(tests?|e2e)/|(^|/)__tests__/|\.(test|spec)\.[a-z]+$'

unreadable() { jq -cn --arg repo "$1" '{repository: $repo, unreadable: true}'; }

for repo in $(repos); do
  [[ "$skip" == *" $repo "* ]] && continue
  default=$(gh_as "$repo" api "repos/$repo" --jq .default_branch 2>/dev/null) || { unreadable "$repo"; continue; }
  # Sorted by the last update: a pull request merged since $since was updated since then too,
  # so it is on the first page unless more than 100 were updated in that time.
  prs=$(gh_as "$repo" api "repos/$repo/pulls?state=closed&base=$default&sort=updated&direction=desc&per_page=100" \
    --jq "[.[] | select(.merged_at != null and .merged_at > \"$since\")
           | select(.user.type != \"Bot\" and (.user.login | endswith(\"[bot]\") | not))
           | select(.user.login | IN(\"renovate\", \"renovate-bot\", \"dependabot\") | not)
           | select([.labels[].name] | index(\"ops-hold\") | not)
           | {repository: \"$repo\", number, title, url: .html_url, author: .user.login, merged_at}]" 2>/dev/null) \
    || { unreadable "$repo"; continue; }
  jq -c '.[]' <<< "$prs" | while read -r pr; do
    number=$(jq -r .number <<< "$pr")
    follow_up=$(gh_as "$repo" api "repos/$repo/issues/$number/comments?per_page=100" \
      --jq "[.[] | select(.user.login == \"$bot\" and (.body | contains(\"<!-- doc-follow-up -->\")))]
            | first | if . then {follow_up: .html_url, followed_at: .created_at} else {follow_up: null, followed_at: null} end" \
      2>/dev/null) || { unreadable "$repo"; continue; }
    if [ "$(jq -r .follow_up <<< "$follow_up")" = null ]; then
      files=$(gh_as "$repo" api --paginate "repos/$repo/pulls/$number/files?per_page=100" --jq '.[].filename' 2>/dev/null) \
        || { unreadable "$repo"; continue; }
      grep -vE "$tests" <<< "$files" | grep -qE "$production" || continue
    fi
    jq -c -s 'add' <(echo "$pr") <(echo "$follow_up")
  done
done

#!/bin/bash
# Task O of OPERATIONS.md: gives every open pull request of every repository one status and the
# rule behind it, so the daily overview says why each one is still open and who acts next. A
# script decides this, not Claude, and it uses the conditions of the workers (pr_conditions in
# lib.sh), so the overview and the workers cannot drift apart.
#
# Called by gather-overview.sh with its data directory, after it wrote board-items.json and
# runs-waiting-for-approval.jsonl there. Writes into the same directory:
#
#   pull-requests.jsonl                   one line per pull request with its status
#   pull-requests-table.md                all of them grouped by status, as a table
#   update-groups.md                      one block per update of several repositories (task R8)
#   needs-a-human-pull-requests.md        the list items for "Needs a human"
#   slack-pull-requests.txt               the same items as lines for Slack
#
# A repository whose pull requests cannot be read is listed as such, never as "nothing open".
set -uo pipefail
. "$(dirname "$0")/lib.sh"
. "$(dirname "$0")/mark-blocked.sh"
out=${1:?directory}
forks=" vanillabp/operaton-adapter vanillabp/cibseven-adapter vanillabp/business-cockpit-operaton-adapter vanillabp/business-cockpit-cibseven-adapter "

[ -s "$out/board-items.json" ] || echo '[]' > "$out/board-items.json"
touch "$out/runs-waiting-for-approval.jsonl" "$out/unreadable.jsonl"

# When the next worker can take something: the search for work runs on working days from 6:20
# to 20:50 Vienna time (bin/ticker.sh), and workers run one at a time.
read -r day hour minute <<< "$(TZ=Europe/Vienna date '+%u %-H %-M')"
minutes=$((hour * 60 + minute))
if [ "$day" -le 5 ] && [ "$minutes" -ge 380 ] && [ "$minutes" -lt 1250 ]; then
  when="today, one worker at a time until 20:50 Vienna time"
elif [ "$day" -le 5 ] && [ "$minutes" -lt 380 ]; then
  when="today from 6:20 Vienna time"
elif [ "$day" -ge 5 ]; then
  when="Monday from 6:20 Vienna time"
else
  when="$(TZ=Europe/Vienna date -d tomorrow +%A) from 6:20 Vienna time"
fi

# next_run <kind>: when a worker of that kind can start, or that a maintainer paused the kind
next_run() {
  if paused "$1"; then echo "once a maintainer takes $1 out of paused-workers.txt"; else echo "$when"; fi
}

# chain_next: the script of the chain raises runs with the search for work, on working days
chain_next() {
  if paused chain-raise; then next_run chain-raise; else echo "by a script on working days"; fi
}

# Without the list of worker runs nothing counts as taken: the status then says a worker will
# take it, which the search for work checks again anyway. A run which still goes on does not count:
# its worker has left nothing to a person yet.
taken=$(recent_worker_runs ended 2>/dev/null | jq -R . | jq -s -c .)
[ -n "$taken" ] || taken='[]'

# A maintainer's pull request which changed in the last three days comes from ongoing work in an
# interactive session; it gets one line and is no work for anybody else.
quiet_since=$(date -u -d '-3 days' +%FT%TZ)
day_ago=$(date -u -d '-1 day' +%FT%TZ)

# PR_STATUS_RAW=<file> takes the pull requests from a file written before instead of from GitHub,
# to try the rules on chosen cases
all="$out/.pull-requests.raw.jsonl"
: > "$all"
[ -n "${PR_STATUS_RAW:-}" ] && cp "$PR_STATUS_RAW" "$all"
open_prs() {
  gh_as "$1" pr list -R "$1" --state open --limit 100 \
    --json number,title,url,author,isDraft,createdAt,updatedAt,headRefName,headRefOid,body,labels,mergeStateStatus,statusCheckRollup,closingIssuesReferences,comments
}
for repo in $([ -z "${PR_STATUS_RAW:-}" ] && repos); do
  # once more after a failure: GitHub's GraphQL API breaks off a big answer now and then
  if ! prs=$(open_prs "$repo" 2>"$out/.error" || open_prs "$repo" 2>"$out/.error"); then
    jq -n -c --arg repository "$repo" --rawfile error "$out/.error" \
      '{repository: $repository, list: "pull-requests", error: ($error | rtrimstr("\n"))}' >> "$out/unreadable.jsonl"
    continue
  fi
  # What jq cannot find out by itself: who may write (asked per person, see can_write) and which
  # entry of the stop list holds an update back (blocked_by in mark-blocked.sh)
  extra='{}'
  while IFS=$'\t' read -r number kind login; do
    [ -n "$number" ] || continue
    case $kind in
      person) can_write "$repo" "$login" && extra=$(jq -c --arg n "$number" '.[$n].maintainer = true' <<< "$extra") ;;
      stop)
        hit=$(blocked_by "$(jq -r --argjson n "$number" '.[] | select(.number == $n) | .body' <<< "$prs")")
        extra=$(jq -c --arg n "$number" --arg hit "${hit%% (*}" '.[$n].stopEntry = $hit' <<< "$extra") ;;
    esac
  done < <(jq -r '.[] | if .author.is_bot | not then "\(.number)\tperson\t\(.author.login)"
                        elif ([.labels[].name] | index("stop-list")) then "\(.number)\tstop\t-" else empty end' <<< "$prs")
  jq -c --arg repo "$repo" --argjson fork "$([[ "$forks" == *" $repo "* ]] && echo true || echo false)" --argjson extra "$extra" \
    '.[] | . + {repository: $repo, fork: $fork, maintainer: false, stopEntry: null} + ($extra[.number | tostring] // {})' \
    <<< "$prs" >> "$all"
done
rm -f "$out/.error"

# Task R8: the updates which are judged once for several repositories
if ! "$(dirname "$0")/update-groups.sh" "$all" > "$out/.update-groups.jsonl"; then
  : > "$out/.update-groups.jsonl"
fi

jq -s -c --slurpfile groups "$out/.update-groups.jsonl" --arg when_group "$(next_run update-group)" --slurpfile board "$out/board-items.json" --slurpfile approvals <(jq -s . "$out/runs-waiting-for-approval.jsonl") \
  --argjson taken "$taken" --arg when_update "$(next_run minor-update)" --arg when_sync "$(next_run sync-conflict)" --arg when_chain "$(chain_next)" --arg when_chain_worker "$(next_run chain-raise)" --arg quiet_since "$quiet_since" --arg day_ago "$day_ago" \
  "$pr_conditions"'
def ops($path): "https://github.com/vanillabp/ops/blob/main/" + $path;
def playbook($name; $anchor): {name: $name, url: ops("OPERATIONS.md#" + $anchor)};
def r2: playbook("R2"; "r2-what-renovate-merges-by-itself-script");
def r3: playbook("R3"; "r3-minor-and-major-updates-claude");
def r4: playbook("R4"; "r4-red-pull-requests-claude");
def r7: playbook("R7"; "r7-one-version-in-all-repositories-of-the-cockpit-chain-script-claude-for-a-red-build");
def r8: playbook("R8"; "r8-the-same-update-in-several-repositories-script-and-claude");
def b4: playbook("B4"; "b4-fork-syncs-script-claude-for-conflicts");
def workers: playbook("Workers"; "workers");
def task_o: playbook("O"; "o-daily-overview-claude");
def no_rule: {name: "no rule", url: ops("OPERATIONS.md")};
def status($group; $note; $rule): {group: $group, note: $note, rule: $rule, human: false};
# $todo is the short "what to do" of the Slack line
def human($todo; $note; $rule): {group: "Waits for a maintainer", todo: $todo, note: $note, rule: $rule, human: true};
# A pull request a worker opened is reviewed and merged in the interactive sessions of the
# maintainers, like every other one. So it is listed, but nobody is asked for it.
def in_a_session($note; $rule): status("Reviewed in a session"; $note; $rule);
def gap($note; $rule): {group: "No rule applies", todo: "No rule applies", note: $note, rule: $rule, human: true};
def is_taken($title): $taken | index($title) != null;
def comment_bodies: [(.comments // [])[].body];
def days_still: ((now - (.updatedAt | fromdateiso8601)) / 86400 | floor);

$board[0] as $items | $approvals[0] as $waiting | . as $all
| $all[]
| . as $pr
# A pull request belongs to a story when its body links a board item, when it closes an issue
# on a board, or when it is on a board itself
| ((.body // "") | [scan("projects/[0-9]+\\?pane=issue&itemId=([0-9]+)")[0] | tonumber]) as $linked
| [(.closingIssuesReferences // [])[].url] as $closes
| (first(($items[] | select(.id | IN($linked[]))),
         ($items[] | select(.url != null and (.url | IN($closes[])))),
         ($items[] | select(.url == $pr.url))) // null) as $story
| (any($waiting[]; .repository == $pr.repository and .head_sha == $pr.headRefOid)) as $waits_for_approval
| (if $story then
     status("Story: [\($story.title)](\($story.url // "\($story.projectUrl)?pane=issue&itemId=\($story.id)")), \($story.status // "no status")";
            "belongs to the story"; {name: "story", url: ($story.url // "\($story.projectUrl)?pane=issue&itemId=\($story.id)")})
       + {story: {title: $story.title, status: $story.status, project: $story.project}}
   elif .isDraft then
     status("Draft"; "a draft of \(.author.login); its author finishes it"; task_o)

   elif by_renovate then
     if has_label("stop-list") then
       status("Held back by the stop list";
              if .stopEntry != null and .stopEntry != "" then "entry \(.stopEntry)" else "indirect case, see the comment on the pull request" end;
              {name: "STOP-LIST.md", url: ops("STOP-LIST.md")})
     elif has_label("ops-hold") then human("Decide"; "held back with the label ops-hold until a maintainer decides"; workers)
     elif is_chain_update then
       status("Part of a chain raise"; "raised in all repositories of the cockpit chain at once, \($when_chain); Renovate closes this one afterwards"; r7)
     elif .fork then status("Comes with the sync"; "a fork takes its updates only by the sync from the Camunda 7 side"; r4)
     elif renovate_merges_it then
       if left_by_renovate($day_ago) then status("Renovate merges it"; "Renovate left it for a day; R2 merges it when a build slot is free, on working days"; r2)
       elif has_checks | not then gap("no checks ran, so neither Renovate nor R2 merges it"; r2)
       elif checks_running then status("Checks running"; "checks running; then Renovate merges it, or R2 after a day"; r2)
       elif checks_red then gap("red, so Renovate does not merge it, and no worker takes a red update which merges by itself"; r4)
       elif .mergeStateStatus == "CLEAN" then status("Renovate merges it"; "a patch update; Renovate merges it, or R2 after a day"; r2)
       else gap("Renovate would merge it, but GitHub says it cannot be merged (\(.mergeStateStatus))"; r2) end
     elif renovate_leaves_it then
       if has_checks | not then gap("no checks ran, so the R3 worker does not take it"; r3)
       elif checks_running then status("Checks running"; "checks running; then the R3 worker checks the update"; r3)
       elif approved_by_worker then
         if merge_for_worker then status("Approved by the R3 worker"; "the R3 worker checked it; merge-left-updates.sh merges it when a build slot is free, on working days"; r3)
         else human("Look at the approved update"; "the R3 worker approved it, but it cannot be merged (\(if checks_red then "red" else .mergeStateStatus end))"; r3) end
       elif minor_update_for_worker and is_taken("Worker minor-update \(.repository)#\(.number)@\(.headRefOid[0:7])") then
         ([comment_bodies[] | capture("<!-- ops-worker-waits-for: (?<t>[^ ]+) -->").t] | last) as $fix
         | if $fix then status("Waits for a fix"; "the R3 worker waits for \($fix) to be merged"; r3)
           else human("Decide on the update"; "the R3 worker checked it and left it to a maintainer, see its comment"; r3) end
       elif minor_update_for_worker then
         status("Waits for the R3 worker"; if checks_red then "red; the R3 worker finds what our code needs, \($when_update)" else "a minor or major update; the R3 worker checks it, \($when_update)" end; r3)
       else gap("a minor or major update the R3 worker does not take"; r3) end
     else gap("the text of Renovate says nothing about automerge"; r2) end

   elif .author.login == "app/vanillabp-ops" or .author.login == "app/github-actions" then
     if has_label("ops-hold") then human("Decide"; "held back with the label ops-hold until a maintainer decides"; workers)
     elif of_a_chain_raise then
       if checks_red and is_taken("Worker chain-raise \(.repository)#\(.number)@\(.headRefOid[0:7])") then
         human("Look at the red raise"; "the chain-raise worker could not make it green, see its comment"; r7)
       else status("Part of a chain raise"; if checks_red then "red; a chain-raise worker fixes it, \($when_chain_worker)" else "merged together with the pull requests of the other repositories" end; r7) end
     elif .repository == "vanillabp/business-cockpit-camunda8-adapter" and ((.body // "") | contains("<!-- client-api-read -->")) then
       human("Read the client report"; "a client report has to be read before merging (decision 33)";
             {name: "decision 33", url: "https://github.com/vanillabp/business-cockpit-camunda8-adapter/blob/main/DECISIONS.md#33-a-client-change-is-read-here-too-and-a-merged-pull-request-records-it"})
     elif .headRefName == "generated" then
       if ((.body // "") | contains("has conflicts")) then
         (.number | tostring) as $n
         | ([$all[] | select(.repository == $pr.repository and (.headRefName | startswith("sync/"))
                             and ((.body // "") | test("#" + $n + "\\b")))] | first) as $solution
         | if $solution then status("Fork sync"; "its conflicts are solved in #\($solution.number); merging that one merges this one too"; b4)
           elif is_taken("Worker sync-conflict \(.repository)#\(.number)@\(.headRefOid)") then
             human("Solve the conflicts"; "the sync-conflict worker could not solve the conflicts, see its comment"; b4)
           else status("Fork sync"; "a sync with conflicts; the sync-conflict worker solves them, \($when_sync)"; b4) end
       else gap("a sync from generated without conflicts"; b4) end
     elif .headRefName | startswith("sync/") then
       if ((.body // "") | contains("had no conflicts") and contains("**success**")) then
         if any(comment_bodies[]; contains("<!-- ops-sync-hold \($pr.headRefOid) -->")) then
           human("Check the sync"; "a check of the sync found something, see the comment"; b4)
         elif $waits_for_approval then status("Fork sync"; "a run waits for approval; merge-sync-prs.sh approves it"; b4)
         elif checks_running then status("Checks running"; "checks running; then merge-sync-prs.sh checks the sync"; b4)
         elif checks_red then human("Look at the red sync"; "a red sync, a person finds out why"; b4)
         elif checks_green and .mergeStateStatus == "CLEAN" then status("Fork sync"; "merge-sync-prs.sh checks and merges it when a build slot is free, on working days"; b4)
         else gap("a sync merge-sync-prs.sh cannot merge (\(.mergeStateStatus))"; b4) end
       else in_a_session("a worker solved the conflicts of a sync; it is reviewed and merged in an interactive session"; b4) end
     elif has_label("from-user-issue") then
       human("Review under the stricter rules"; "from a user issue, so it is reviewed under the stricter rules";
             playbook("I2, pull requests from a user issue"; "pull-requests-from-a-user-issue"))
     else in_a_session("a pull request of a worker, reviewed and merged in an interactive session\(if checks_red then "; red" else "" end)"; workers) end

   elif .author.is_bot then gap("a pull request of \(.author.login)"; no_rule)
   elif $waits_for_approval then
     human("Approve the run"; "approve the waiting run of \(.author.login), then review it"; playbook("What a worker may do"; "what-a-worker-may-do"))
   elif .maintainer and .updatedAt > $quiet_since then
     status("In development"; "by \(.author.login), changed in the last three days"; task_o)
   elif .maintainer then human("Finish or close"; "no change for \(days_still) days; \(.author.login) finishes, merges or closes it"; task_o)
   else human("Review"; "review the pull request of the contributor \(.author.login)"; playbook("I4"; "i4-pull-requests-from-contributors-claude-human"))
   end) as $rated
# An update of a group has one block of its own. Its line stays where a person has to act on this
# pull request alone, where it belongs to a story, and where another rule has it already.
| (first($groups[] | select(any(.pullRequests[]; .url == $pr.url))) // null) as $group
| (if $group and ($rated.group == "No rule applies" or $rated.group == "Comes with the sync") then
     if $group.assessment and $rated.human then
       human("Read the assessment"; "no rule takes it on, and it was judged together with the other pull requests of \($group.name): [the assessment](\($group.assessment))"; r8)
     elif $group.assessment then status($rated.group; "judged together with the other pull requests of \($group.name), see its block above"; r8)
     elif is_taken("Worker update-group \($group.lead.repository)#\($group.lead.number)@\($group.id)") then
       human("Look at the update group"; "the update-group worker left no assessment of \($group.name)"; r8)
     else status("Waits for the R8 worker"; "judged once for all repositories with \($group.name), \($when_group)"; r8) end
   else $rated end) as $rated
| (if $rated.human and in_hand then status("In hand"; "a maintainer has it already (label in-hand): \($rated.note)"; $rated.rule)
   else $rated end) as $status
| {repository, number, title, url, author: .author.login, headRefOid, isDraft, createdAt, updatedAt, labels: label_names, story: null} + $status
' "$all" > "$out/pull-requests.jsonl"
rm -f "$all"

# The table, in a fixed order of the groups. Pull requests with the same status and reason share
# one row, so the many updates held back by one stop list entry take one line.
jq -s -r --slurpfile unreadable <(jq -s '[.[] | select(.list == "pull-requests")]' "$out/unreadable.jsonl") \
  --argjson board_items "$(jq length "$out/board-items.json")" '
def order: ["Waits for a maintainer", "No rule applies", "Story", "In development", "Checks running",
            "In hand", "Reviewed in a session", "Part of a chain raise", "Approved by the R3 worker", "Waits for the R3 worker", "Waits for the R8 worker", "Waits for a fix", "Renovate merges it", "Fork sync",
            "Comes with the sync", "Draft", "Held back by the stop list"] as $o
  | (.group | if startswith("Story: ") then "Story" else . end) as $g | ($o | index($g)) // 99;
def cell: gsub("\\|"; "\\|");
def name: "\(.repository | sub("^vanillabp/"; ""))#\(.number)";
def prs: if length == 1 then "[\(.[0] | name)](\(.[0].url)) \(.[0].title | cell)"
         else map("[\(name)](\(.url))") | join(", ") end;
(if $board_items == 0 then "The project boards could not be read, so no pull request is matched to a story.\n" else empty end),
"| Status | Pull requests | Why | Rule |",
"|--------|---------------|-----|------|",
($unreadable[0][] | "| Could not be read | \(.repository) | \(.error | split("\n")[0] | cell) | |"),
(sort_by(order, .group) | group_by(.group) | sort_by(.[0] | order) | .[]
 | (group_by([.note, .rule.url]) | sort_by(.[0].repository, .[0].number)) as $rows
 | range(0; $rows | length) as $i | $rows[$i]
 | "| \(if $i == 0 then .[0].group | cell else "" end) | \(prs) | \(.[0].note | cell) | [\(.[0].rule.name)](\(.[0].rule.url)) |"),
"| **All** | \(length) | | |"
' "$out/pull-requests.jsonl" > "$out/pull-requests-table.md"

# "Needs a human" holds only what no automatic path takes on; Slack gets the same, with the rule
{
  jq -r 'select(.list == "pull-requests") | "- The pull requests of \(.repository) could not be read: \(.error | split("\n")[0]). The list is incomplete there."' "$out/unreadable.jsonl"
  jq -r 'select(.human) | "- \(.todo): [\(.repository | sub("^vanillabp/"; ""))#\(.number)](\(.url)) \(.title). Why: \(.note) ([\(.rule.name)](\(.rule.url)))"' "$out/pull-requests.jsonl"
} > "$out/needs-a-human-pull-requests.md"
{
  jq -r 'select(.list == "pull-requests") | "Read the pull requests again: \(.repository) could not be read"' "$out/unreadable.jsonl"
  jq -r 'select(.human) | "\(.todo): \(.repository | sub("^vanillabp/"; ""))#\(.number) \(.title | .[0:50]) (<\(.rule.url)|\(.rule.name)>)"' "$out/pull-requests.jsonl"
} | sort > "$out/slack-pull-requests.txt"

# One block per update of several repositories, with the assessment a worker wrote. It is read from
# its comment, and only a comment of the app counts. A long one is cut, the link has the rest.
: > "$out/update-groups.md"
while read -r group; do
  [ -n "$group" ] || continue
  link=$(jq -r '.assessment // empty' <<< "$group")
  text="Not judged yet. A worker does it, $(next_run update-group)."
  if [ -n "$link" ]; then
    repo=$(sed -E 's|https://github.com/([^/]+/[^/]+)/.*|\1|' <<< "$link")
    text=$(gh_as "$repo" api "repos/$repo/issues/comments/${link##*-}" \
      --jq 'select(.user.login == "vanillabp-ops[bot]") | .body' 2>/dev/null | sed '/^<!-- .* -->$/d' | head -c 3000)
    text="${text:-The assessment could not be read.}"$'\n\n'"[The assessment]($link)"
  fi
  jq -r --slurpfile rated "$out/pull-requests.jsonl" --arg text "$text" '
    "### \(.name)\n",
    (.pullRequests[] | . as $pr | ([$rated[] | select(.url == $pr.url)][0]) as $status
     | "- [\(.repository | sub("^vanillabp/"; ""))#\(.number)](\(.url)) \(.title): \($status.group | gsub("^Story: .*"; "belongs to a story"))"),
    "\n\($text)\n"' <<< "$group" >> "$out/update-groups.md"
done < "$out/.update-groups.jsonl"
rm -f "$out/.update-groups.jsonl"

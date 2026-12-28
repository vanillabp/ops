#!/bin/bash
# Task B4 of OPERATIONS.md: merges a pull request of the nightly fork sync when a person would
# find nothing in it. The sync workflow of a fork opens it from a branch 'sync/...' with the
# code made again from one commit of the Camunda 7 side. CONTRIBUTING.md of each fork lists
# what a person checks before the merge. Three of those checks need no judgment as long as they
# find nothing, and this script runs them:
#
# 1. No new decision. The Camunda 7 side changed no DECISIONS.md and nothing below
#    DECISIONS.pending/ between the commit of the last sync and the one of this sync. A new
#    decision may need one in the fork, and that takes a person.
# 2. No Camunda name where the fork's engine is meant. The search of the fork's CONTRIBUTING.md
#    finds no added line. Each fork has its own search, see FORKS below. An import of the engine
#    or of VanillaBP does not count: the recipe renames it, and one it missed does not compile.
#    An import of another library counts, because it compiles whether it is meant or not.
# 3. The same tests. The build of the pull request runs as many more or fewer tests than the
#    build of main which it starts from, as the Camunda 7 side runs more or fewer between the
#    two commits. So the sync brought every test of the Camunda 7 side and lost none of the
#    fork's own.
#
# Beyond that the pull request must be one of the sync (author vanillabp-ops, branch sync/,
# no conflicts, build of the merge green), mergeable, and every check of its head must be green.
# A pull request without checks is not green.
#
# Where a check finds something, the pull request stays open for a person, and gets one comment
# which says what was found, with a link to each line. The comment names the head, so a new head
# gets a new comment.
#
# One merge per call and only while a build slot is free, as in merge-left-updates.sh, because
# the merge starts a main build. Merge commits only: 'generated' has to stay an ancestor of main.
#
# Before that, a run of a sync pull request which waits for approval is approved
# (approve_waiting_runs).
#
# DRY_RUN=1 only prints what it would do and writes no comment.
# CHECK=<owner/repo>#<number> checks one pull request in any state, prints the verdict and
# changes nothing.
set -uo pipefail
. "$(dirname "$0")/lib.sh"

max=${MAX_BUILDS:-2}

# The forks: the fork, the Camunda 7 side, the prefix of the commits on 'generated' before
# the sha, where the search of step 2 looks, and the search itself (grep -E).
#
# 'upstream' searches the diff of the Camunda 7 side between the two commits, in *.java, *.yaml
# and *.properties, as step 3 of "Running a sync" in the CONTRIBUTING.md of the engine forks
# says. 'generated' searches the diff of 'generated' against its commit before, as step 3 of
# "Following the Camunda 7 extension" in the CONTRIBUTING.md of the Business Cockpit forks says.
#
# CIB seven kept the package names org.camunda.bpm, org.camunda.commons and org.camunda.spin,
# the properties camunda.bpm.* and the path /camunda, so the search of business-cockpit-cibseven-
# adapter leaves those out before it looks for "camunda". A model class below
# org.camunda.bpm.model.bpmn.instance.camunda moved, though, so that one counts.
FORKS=(
  "vanillabp/operaton-adapter|vanillabp/camunda7-adapter|generated from C7 |upstream|getAttributeValueNs|newInstance\\(Camunda|camunda\\.bpm|\"/camunda|camunda-admin|org/camunda|org\\.camunda\\.[a-z]+\\.[A-Za-z.]*\"|ADAPTER_TYPE \\+ \":\""
  "vanillabp/cibseven-adapter|vanillabp/camunda7-adapter|generated from C7 |upstream|camunda\\.bpm|\"/camunda|camunda-admin|org/camunda|org\\.camunda\\.[a-z]+\\.[A-Za-z.]*\"|xstream|ADAPTER_TYPE \\+ \":\"|Camunda's|configuration\\.set"
  "vanillabp/business-cockpit-operaton-adapter|vanillabp/business-cockpit-camunda7-adapter|generated from BC C7 |generated|[Cc]amunda|getAttributeValueNs|attributeNS"
  "vanillabp/business-cockpit-cibseven-adapter|vanillabp/business-cockpit-camunda7-adapter|generated from BC C7 |generated|instance\\.camunda|[Cc]amunda"
)

# approve_waiting_runs <repo>: a run of a sync pull request which waits for a maintainer's
# approval (action_required) is approved. Since the sync workflows open their pull requests with
# the token of the app, this should not happen any more. It still does when a fork falls back to
# the workflow token, whose pull requests come from github-actions[bot], which GitHub counts as a
# first-time contributor. Only runs on a branch of the sync and of one of the two bots.
approve_waiting_runs() {
  local repo=$1 id branch
  gh_as "$repo" api "repos/$repo/actions/runs?status=action_required&event=pull_request&per_page=50" \
    --jq '.workflow_runs[]
          | select(.head_branch == "generated" or (.head_branch | startswith("sync/")))
          | select(.actor.login == "vanillabp-ops[bot]" or .actor.login == "github-actions[bot]")
          | "\(.id) \(.head_branch)"' 2>/dev/null \
    | while read -r id branch; do
        if [ -n "${DRY_RUN:-}" ]; then
          echo "Would approve run $id of $repo ($branch)."
        elif gh_as "$repo" api -X POST "repos/$repo/actions/runs/$id/approve" >/dev/null 2>&1; then
          summary "Approved the waiting run $id of the sync branch $branch of $repo."
        else
          echo "::warning title=Run not approved::$repo run $id ($branch) waits for approval and the app could not approve it."
        fi
      done
}

# fork_field <repo> <n>: field n (1-based) of the entry of the fork, the search being the rest
fork_field() {
  local entry
  for entry in "${FORKS[@]}"; do
    [ "${entry%%|*}" = "$1" ] || continue
    if [ "$2" = 5 ]; then
      cut -d'|' -f5- <<< "$entry"
    else
      cut -d'|' -f"$2" <<< "$entry"
    fi
    return 0
  done
  return 1
}

# tests_of <repo> <sha> <event>: prints how many tests the green runs of the event on the commit
# ran, summed over the summary lines of Surefire and Failsafe in their job logs. Prints nothing
# when there is no green run or no log, so the caller can tell "no number" from zero.
tests_of() {
  local repo=$1 sha=$2 event=$3 runs run job total=0 found=
  # The conclusion is filtered here, not with status=success in the query: GitHub answered
  # head_sha, event=push and status=success together with no run at all for the green main
  # runs of operaton-adapter 0297f1d and cibseven-adapter 46ac35a, while each filter alone
  # found them. So every sync since those merges was held for "a test count is missing".
  runs=$(gh_as "$repo" api "repos/$repo/actions/runs?head_sha=$sha&event=$event&per_page=50" \
    --jq '.workflow_runs[] | select(.conclusion == "success") | .id' 2>/dev/null) || return 0
  for run in $runs; do
    for job in $(gh_as "$repo" api --paginate "repos/$repo/actions/runs/$run/jobs?per_page=100" \
        --jq '.jobs[] | select(.conclusion == "success") | .id' 2>/dev/null); do
      count=$(gh_as "$repo" api --allow-escape-sequences "repos/$repo/actions/jobs/$job/logs" 2>/dev/null \
        | tr -d '\r' \
        | sed -nE 's/.*\] Tests run: ([0-9]+), Failures: [0-9]+, Errors: [0-9]+, Skipped: [0-9]+$/\1/p' \
        | awk '{ s += $1; n++ } END { if (n) print s }')
      if [ -n "$count" ]; then
        total=$((total + count))
        found=1
      fi
    done
  done
  [ -n "$found" ] && echo "$total"
  return 0
}

# added_lines: reads JSON objects with the filename and the patch of a file and prints
# "<file><tab><line in the new file><tab><text>" for each added line which is no import of the
# engine or of VanillaBP
added_lines() {
  jq -r '"\u0001\(.filename)\n\(.patch)"' \
    | awk '/^\001/ { file = substr($0, 2); next }
           /^@@ / { split($3, at, ","); line = substr(at[1], 2) - 1; next }
           /^-/ || /^\\/ { next }
           { line++ }
           /^\+/ && !/^\+import (static )?(org\.(camunda|operaton|cibseven)|io\.vanillabp)\.[A-Za-z0-9_.*]+;/ { print file "\t" line "\t" substr($0, 2) }'
}

# as_list: the reasons as a markdown list. A line which is indented already is a place which
# belongs to the reason above it.
as_list() { sed '/^  /!s/^/- /'; }

# in_short: the reasons in one line, without the places
in_short() { grep -v '^  ' | tr '\n' ' '; }

# hold_reasons <repo> <number> <head>: prints one line for each reason to leave the pull request
# to a person, nothing if it may be merged. An indented line names a place of the reason above
# it. A line which starts with '?' is a GitHub API which
# did not answer: that is no finding, and the next call tries again. Prints the Camunda 7
# commits of the sync on fd 3.
hold_reasons() {
  local repo=$1 number=$2 head=$3 upstream prefix where search
  upstream=$(fork_field "$repo" 2)
  prefix=$(fork_field "$repo" 3)
  where=$(fork_field "$repo" 4)
  search=$(fork_field "$repo" 5)

  # The commit of 'generated' in the pull request names the new Camunda 7 commit, and the
  # commit before it on 'generated' names the old one.
  local generated new old base
  generated=$(gh_as "$repo" api --paginate "repos/$repo/pulls/$number/commits" \
    --jq ".[] | select(.commit.message | startswith(\"$prefix\")) | .sha" 2>/dev/null | tail -n 1)
  if [ -z "$generated" ]; then
    echo "The pull request holds no commit of 'generated', so the Camunda 7 commit is unknown."
    return 0
  fi
  new=$(gh_as "$repo" api "repos/$repo/commits/$generated" --jq '.commit.message' 2>/dev/null \
    | head -n 1 | sed -n "s/^$prefix\([0-9a-f]\{40\}\)$/\1/p")
  old=$(gh_as "$repo" api "repos/$repo/commits/$generated" --jq '.parents[0].sha' 2>/dev/null)
  [ -n "$old" ] && old=$(gh_as "$repo" api "repos/$repo/commits/$old" --jq '.commit.message' 2>/dev/null \
    | head -n 1 | sed -n "s/^$prefix\([0-9a-f]\{40\}\)$/\1/p")
  if [ -z "$new" ] || [ -z "$old" ]; then
    echo "The commit before the sync on 'generated' names no Camunda 7 commit, so there is nothing to compare with."
    return 0
  fi
  echo "$upstream ${old:0:8}..${new:0:8}" >&3

  # 1. No new decision
  local decisions
  decisions=$(gh_as "$upstream" api "repos/$upstream/compare/$old...$new" \
    --jq '.files[].filename | select(test("(^|/)DECISIONS(\\.md$|\\.pending/)"))' 2>/dev/null) \
    || { echo "? GitHub did not compare $upstream ${old:0:8}...${new:0:8}."; return 0; }
  if [ -n "$decisions" ]; then
    echo "$upstream changed its decisions: $(tr '\n' ' ' <<< "$decisions")"
  fi

  # 2. No Camunda name where the engine of the fork is meant
  local files added unread hits count shown=20 searched blob
  if [ "$where" = upstream ]; then
    searched="the [changes of $upstream](https://github.com/$upstream/compare/$old...$new)"
    blob="https://github.com/$upstream/blob/$new"
    files=$(gh_as "$upstream" api "repos/$upstream/compare/$old...$new" \
      --jq '.files | {all: length, read: map(select(.filename | test("\\.(java|yaml|properties)$")))}' 2>/dev/null) \
      || { echo "? GitHub did not give the changes of $upstream ${old:0:8}...${new:0:8}."; return 0; }
  else
    # The recipe and the script which wrote the type renames are copied into 'generated' as
    # they were used. They name Camunda on purpose.
    searched="the [new commit of 'generated'](https://github.com/$repo/commit/$generated)"
    blob="https://github.com/$repo/blob/$generated"
    files=$(gh_as "$repo" api "repos/$repo/commits/$generated" \
      --jq '.files | {all: length, read: map(select(.filename | test("^(rewrite|bin)/") | not))}' 2>/dev/null) \
      || { echo "? GitHub did not give the changes of ${generated:0:8} in $repo."; return 0; }
  fi
  added=$(jq -c '.read[] | select(.patch) | {filename, patch}' <<< "$files" | added_lines) \
    || { echo "? The changes GitHub gave for the search could not be read."; return 0; }
  # GitHub leaves out the diff of a file when it is too big, and names at most 300 files. What
  # the search could not read is no proof that there is nothing. A renamed or binary file has no
  # diff either, but also no changed lines.
  unread=$(jq -r '.read[] | select(.patch | not) | select(.changes > 0) | .filename' <<< "$files")
  if [ -n "$unread" ]; then
    echo "The search for Camunda names could not read these files in $searched, because GitHub gives no diff of them: $(tr '\n' ' ' <<< "$unread")"
  fi
  if [ "$(jq .all <<< "$files")" -ge 300 ]; then
    echo "GitHub names only the first 300 files of $searched, so the search for Camunda names did not read all of them."
  fi
  # "the Camunda 7 extension" and "the Camunda 7 adapter" name the side the code comes from,
  # not the engine, as in "decision 22 in the Camunda 7 extension's DECISIONS.md". The search
  # reads the text only, not the path of the file, and gives the numbers of the lines in $added.
  hits=$(cut -f3- <<< "$added" \
    | sed -E 's/Camunda 7 (extension|adapter|side)//g' \
    | if [ "$repo" = vanillabp/business-cockpit-cibseven-adapter ]; then
        sed -E 's#org\.camunda\.bpm\.model\.bpmn\.instance\.camunda#instance.camunda#g; s#org\.camunda\.(bpm|commons|spin)##g; s#camunda\.bpm##g; s#"/camunda##g'
      else
        cat
      fi \
    | grep -nE "$search" | cut -d: -f1)
  if [ -n "$hits" ]; then
    count=$(wc -l <<< "$hits")
    echo "The search for Camunda names, which CONTRIBUTING.md asks for, finds $count added lines. It reads $searched, not the diff of this pull request:"
    awk -F'\t' -v blob="$blob" -v shown="$shown" '
      NR == FNR { wanted[$1]; next }
      FNR in wanted && n++ < shown {
        file = $1; line = $2; name = file; text = $0
        sub(/^[^\t]*\t[^\t]*\t[ \t]*/, "", text); gsub(/`/, "\047", text); sub(/.*\//, "", name)
        if (length(text) > 160) text = substr(text, 1, 160) "..."
        printf "  - [%s:%s](%s/%s#L%s): `%s`\n", name, line, blob, file, line, text
      }' <(echo "$hits") <(echo "$added")
    [ "$count" -gt "$shown" ] && echo "  - and $((count - shown)) more"
  fi

  # 3. The same tests. The head merges 'generated' into the commit of main the sync branch
  # starts from, its first parent.
  # A commit beyond those two is the work of a person, and a person merges what they changed.
  local commits
  commits=$(gh_as "$repo" api "repos/$repo/pulls/$number" --jq .commits 2>/dev/null)
  if [ "$commits" != 2 ]; then
    echo "The pull request has $commits commits, not the two of the sync. What was added is checked by a person."
    return 0
  fi
  base=$(gh_as "$repo" api "repos/$repo/commits/$head" --jq '.parents[0].sha' 2>/dev/null)
  local pr_tests main_tests old_tests new_tests
  pr_tests=$(tests_of "$repo" "$head" pull_request)
  main_tests=$(tests_of "$repo" "$base" push)
  old_tests=$(tests_of "$upstream" "$old" push)
  new_tests=$(tests_of "$upstream" "$new" push)
  if [ -z "$pr_tests" ] || [ -z "$main_tests" ] || [ -z "$old_tests" ] || [ -z "$new_tests" ]; then
    echo "A test count is missing (pull request: ${pr_tests:-none}, main ${base:0:8}: ${main_tests:-none}, $upstream ${old:0:8}: ${old_tests:-none}, ${new:0:8}: ${new_tests:-none})."
  elif [ $((pr_tests - main_tests)) -ne $((new_tests - old_tests)) ]; then
    echo "The tests do not move together: main ${base:0:8} ran $main_tests and the pull request $pr_tests, $upstream ran $old_tests at ${old:0:8} and $new_tests at ${new:0:8}."
  fi
  return 0
}

if [ -n "${CHECK:-}" ]; then
  repo=${CHECK%#*} number=${CHECK#*#}
  fork_field "$repo" 1 >/dev/null || { echo "$repo is not one of the forks above."; exit 1; }
  head=$(gh_as "$repo" api "repos/$repo/pulls/$number" --jq .head.sha) || exit 1
  hold_reasons "$repo" "$number" "$head" 3>&1
  exit 0
fi

for entry in "${FORKS[@]}"; do
  approve_waiting_runs "${entry%%|*}"
done

for entry in "${FORKS[@]}"; do
  repo=${entry%%|*}
  candidates=$(gh_as "$repo" pr list -R "$repo" --state open --limit 20 --author app/vanillabp-ops \
    --json number,url,body,isDraft,headRefName,headRefOid,mergeStateStatus,statusCheckRollup,labels \
    --jq '.[] | select(.isDraft | not) | select(.headRefName | startswith("sync/"))
          | select([.labels[].name] | index("from-user-issue") | not)
          | select(.body | contains("had no conflicts") and contains("**success**"))
          | select(.mergeStateStatus == "CLEAN")
          | select((.statusCheckRollup | length) > 0)
          | select(all(.statusCheckRollup[]; (.conclusion // .state) as $c
                       | $c == "SUCCESS" or $c == "SKIPPED" or $c == "NEUTRAL"))
          | "\(.number) \(.headRefOid) \(.url)"' 2>/dev/null)
  while read -r number head url; do
    [ -n "$number" ] || continue
    marker="<!-- ops-sync-hold $head -->"
    if gh_as "$repo" api --paginate "repos/$repo/issues/$number/comments" --jq '.[].body' 2>/dev/null \
        | grep -qF "$marker"; then
      continue
    fi
    reasons=$(hold_reasons "$repo" "$number" "$head" 3>/dev/null)
    if grep -q '^?' <<< "$reasons"; then
      summary "Could not check $url, next time: $(grep '^?' <<< "$reasons" | tr '\n' ' ')"
      continue
    fi
    if [ -n "$reasons" ]; then
      summary "Left $url to a person: $(in_short <<< "$reasons")"
      [ -n "${DRY_RUN:-}" ] && continue
      {
        echo "vanillabp/ops does not merge this sync by itself. A person has to look at:"
        echo
        as_list <<< "$reasons"
        echo
        echo "The checks are those of [CONTRIBUTING.md](https://github.com/$repo/blob/main/CONTRIBUTING.md) which this repository lists for a sync."
        echo "Task B4 of vanillabp/ops OPERATIONS.md says which ones run without a person."
        echo
        echo "$marker"
      } | gh_as "$repo" pr comment "$number" -R "$repo" --body-file - >/dev/null
      continue
    fi
    need=$(weight_of "$repo")
    weight=$(running_builds | awk '{ s += $2 } END { print s + 0 }')
    if [ $((weight + need)) -gt "$max" ]; then
      summary "Would merge $url, but no build slot is free; next time."
      exit 0
    fi
    if [ -n "${DRY_RUN:-}" ]; then
      summary "Would merge $url"
      exit 0
    fi
    if gh_as "$repo" api -X PUT "repos/$repo/pulls/$number/merge" -f merge_method=merge -f sha="$head" >/dev/null 2>&1; then
      summary "Merged $url, a sync which passed the checks of B4."
      issue=$(open_overview)
      [ -n "$issue" ] && gh_as vanillabp/ops issue comment "$issue" -R vanillabp/ops \
        --body "Merged $url: a fork sync with no new decision, no Camunda name and the same tests." >/dev/null
    else
      echo "::warning title=Not merged::$url"
    fi
    exit 0
  done <<< "$candidates"
done
summary "No fork sync to merge."

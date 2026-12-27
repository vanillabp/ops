#!/bin/bash
# Task R7 of OPERATIONS.md: raises Spring Boot, Quarkus or JaCoCo in all repositories of the
# Business Cockpit chain at once. The first Renovate pull request which raises one of them in one
# of the six repositories starts a raise. The state of a raise is an issue in
# vanillabp/business-cockpit, with the label chain-raise and the first line
#
#   <!-- chain-raise: <pin> <target version> -->
#
# bin/check-the-chain.sh over there reads that line, so a difference which a raise covers does
# not turn the chain check red. <pin> is the name the check gives the version.
#
# Each call takes one raise of each version one step further, without AI, and starts at most one
# build for it:
#
#   1. open a pull request in each repository which is not a fork, for every POM which names the
#      old version
#   2. once all of them are green: ask a maintainer, if the raise is more than a patch or if it
#      changes more than POMs. The label chain-raise-approved on the issue is the yes.
#   3. merge them one after the other
#   4. wait for the forks, which get the version with their nightly sync, and close the issue
#
# A patch goes first: it is raised before a minor which Renovate offers too, and also while the
# raise of a minor is open and nothing of that is merged or approved yet. The pull requests of
# the minor then get the patch from main, and the question for them is asked again.
#
# A red pull request of a raise goes to a worker of the kind chain-raise (find-work.sh). Closing
# the issue gives the raise up: the same version is not raised again.
#
# DRY_RUN=1 only prints what it would do.
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
. "$(dirname "${BASH_SOURCE[0]}")/mark-blocked.sh"

root=vanillabp/business-cockpit
max=${MAX_BUILDS:-2}
issue_label=chain-raise
asked_label=chain-raise-asks
approved_label=chain-raise-approved

warn() { echo "::warning title=Chain raise::$*"; }

# ---- What is read from GitHub ----

# chain_reads: prints "<pin> <repo> <file>[,<file>] <property>" for each place where a repository
# names a version of the chain. It is the list of check-the-chain.sh itself, so there is no
# second one which could differ from it.
chain_reads() {
  gh_as "$root" api "repos/$root/contents/bin/check-the-chain.sh" -H 'Accept: application/vnd.github.raw' 2>/dev/null \
    | sed -nE 's/^ *"(spring-boot|quarkus|jacoco)\|([^|]+)\|([^|]+)\|property\|([^|]+)\|.*/\1 \2 \3 \4/p'
}

# version_on <repo> <files> <property> <ref>: prints "<file> <version>" from the first of the
# files which has the property. Fails if none has it or GitHub does not answer.
version_on() {
  local file version
  for file in ${2//,/ }; do
    version=$(gh_as "$1" api "repos/$1/contents/$file?ref=$4" -H 'Accept: application/vnd.github.raw' 2>/dev/null \
      | sed -nE "s/.*<${3//./\\.}>([^<]+)<.*/\1/p" | head -n 1)
    [ -n "$version" ] && echo "$file $version" && return 0
  done
  return 1
}

# versions_now <pin>: prints "<repo> <file> <property> <version>" for each repository of the chain.
# Fails if one of them could not be read.
versions_now() {
  local repo files property current
  while read -r -u 3 _ repo files property; do
    current=$(version_on "$repo" "$files" "$property" main) || { warn "$repo: no $property in $files"; return 1; }
    echo "$repo ${current% *} $property ${current#* }"
  done 3< <(grep "^$1 " <<< "$reads")
}

# files_with <repo> <property> <version> <ref>: prints each POM of the repository in which the
# property has this version. The list of check-the-chain.sh names one file for each repository,
# but the property may stand in more, for example in the POM of a coverage report.
files_with() {
  local file files pom
  files=$(gh_as "$1" api "repos/$1/git/trees/$4?recursive=1" \
    --jq 'if .truncated then error("too many files") else .tree[] | select(.type == "blob") | .path | select(test("(^|/)pom\\.xml$")) end' 2>/dev/null) || return 1
  while read -r -u 4 file; do
    [ -n "$file" ] || continue
    pom=$(gh_as "$1" api "repos/$1/contents/$file?ref=$4" -H 'Accept: application/vnd.github.raw' 2>/dev/null) || return 1
    grep -qF "<$2>$3</$2>" <<< "$pom" && echo "$file"
  done 4<<< "$files"
  return 0
}

# renovate_updates: prints "<pin>\t<version>\t<link>" for each update of the chain Renovate offers
renovate_updates() {
  local repo
  for repo in $chain_repos; do
    gh_as "$repo" pr list -R "$repo" --state open --limit 100 --json url,author,labels,body \
      --jq "$pr_conditions"' .[] | select(is_chain_update and (has_label("stop-list") or has_label("ops-hold") | not))
        | .url as $url | chain_updates[] | "\(.pin)\t\(.to)\t\($url)"' 2>/dev/null \
      || warn "The pull requests of $repo could not be read."
  done
}

# raises <state>: prints "<number> <pin> <version> <label>,<label>" for each issue of a raise.
# Only issues of the app count.
raises() {
  gh_as "$root" issue list -R "$root" --state "$1" --label "$issue_label" --limit 100 --json number,author,body,labels \
    --jq '.[] | select(.author.login == "app/vanillabp-ops")
          | .number as $n | ([.labels[].name] | join(",")) as $labels
          | .body | capture("^<!-- chain-raise: (?<pin>[a-z-]+) (?<to>[^ ]+) -->")
          | "\($n) \(.pin) \(.to) \($labels)"'
}

# raise_pr <repo> <branch>: the pull request of a raise as one JSON object, or nothing
raise_pr() {
  gh_as "$1" pr list -R "$1" --state all --head "$2" --limit 5 \
    --json number,url,state,isDraft,body,author,labels,headRefOid,mergeStateStatus,statusCheckRollup,files \
    --jq "$pr_conditions"' map(select(.author.login == "app/vanillabp-ops")) | (map(select(.state == "OPEN")) + . | .[0]) // empty
      | {number, url, state, head: .headRefOid,
         checks: (if has_checks | not then "none" elif checks_running then "running" elif checks_red then "red" else "green" end),
         mergeable: (.mergeStateStatus == "CLEAN"),
         conflict: (.mergeStateStatus == "DIRTY"),
         onlyPoms: (all(.files[].path; test("(^|/)pom\\.xml$")))}'
}

# asked_heads <issue>: the heads a maintainer was asked about last, as "<sha> <sha> ..."
asked_heads() {
  gh_as "$root" api --paginate "repos/$root/issues/$1/comments?per_page=100" \
    --jq '.[] | select(.user.login == "vanillabp-ops[bot]") | .body
          | capture("<!-- chain-raise-asks: (?<heads>[0-9a-f ]+) -->").heads' 2>/dev/null | tail -n 1
}

# other_changes <repo> <number> <property>: prints the lines which a pull request adds beside the
# version of the raise, one after the other
other_changes() {
  gh_as "$1" pr diff "$2" -R "$1" 2>/dev/null | grep -E '^\+' | grep -vE '^\+\+\+ ' | sed -E 's/^\+[[:space:]]*//; s/`//g' \
    | grep -vE "^(<${3//./\\.}>.*)?$" | sort -u | head -n 10 | sed 's/.*/`&`/' | paste -sd ' '
}

slot_free() {
  local weight
  weight=$(running_builds) || return 1
  weight=$(awk '{ s += $2 } END { print s + 0 }' <<< "$weight")
  [ $((weight + $(weight_of "$1"))) -le "$max" ]
}

# ---- What is written ----

create_issue() { # <pin> <version> <link of the Renovate pull request>
  gh_as "$root" label create "$issue_label" -R "$root" --color 1D76DB \
    --description "One version raised in all repositories of the chain" >/dev/null 2>&1 || true
  gh_as "$root" issue create -R "$root" --label "$issue_label" --title "Raise $1 to $2 in all repositories of the chain" --body "$(cat <<EOF
<!-- chain-raise: $1 $2 -->
vanillabp/ops raises $1 to $2 in all repositories of the Business Cockpit chain. Started by $3.

It opens a pull request in each repository and merges them when all are green. The forks follow with their nightly sync. This issue is closed when every repository has the version. While it is open, and for seven days at most, the chain check does not count the difference.

Close this issue to give the raise up. The same version is not raised again then. See task R7 in https://github.com/vanillabp/ops/blob/main/OPERATIONS.md.
EOF
)"
}

# replace_version <repo> <branch> <property> <from> <to> <message>: changes the version in every
# POM of the branch which names the old one, with one commit for each file
replace_version() {
  local repo=$1 branch=$2 property=$3 from=$4 to=$5 message=$6 files file blob pom
  files=$(files_with "$repo" "$property" "$from" "$branch") || return 1
  # through a file, so that a failed read never becomes an empty POM and the last line stays
  pom=$(mktemp)
  while read -r -u 5 file; do
    [ -n "$file" ] || continue
    blob=$(gh_as "$repo" api "repos/$repo/contents/$file?ref=$branch" --jq .sha) || return 1
    gh_as "$repo" api "repos/$repo/contents/$file?ref=$branch" -H 'Accept: application/vnd.github.raw' > "$pom" || return 1
    set_version "$property" "$from" "$to" "$pom"
    grep -qF "<$property>$to</$property>" "$pom" || return 1
    gh_as "$repo" api -X PUT "repos/$repo/contents/$file" -f branch="$branch" -f sha="$blob" \
      -f content="$(base64 -w0 "$pom")" -f message="$message" >/dev/null || return 1
  done 5<<< "$files"
  rm -f "$pom"
}

open_pr() { # <repo> <branch> <file> <property> <from> <version> <pin> <issue>
  local repo=$1 branch=$2 file=$3 property=$4 from=$5 version=$6 pin=$7 issue=$8 base
  base=$(gh_as "$repo" api "repos/$repo/commits/main" --jq .sha) || return 1
  # the branch is there already if an earlier call broke off after it
  gh_as "$repo" api "repos/$repo/git/refs" -f ref="refs/heads/$branch" -f sha="$base" >/dev/null 2>&1 || true
  replace_version "$repo" "$branch" "$property" "$from" "$version" "Raise $pin from $from to $version" || return 1
  [ "$(version_on "$repo" "$file" "$property" "$branch")" = "$file $version" ] || return 1
  gh_as "$repo" label create "$issue_label" -R "$repo" --color 1D76DB \
    --description "One version raised in all repositories of the chain" >/dev/null 2>&1 || true
  gh_as "$repo" pr create -R "$repo" --base main --head "$branch" --label "$issue_label" \
    --title "Raise $pin from $from to $version" \
    --body "Part of the raise of $pin to $version in all repositories of the Business Cockpit chain: $root#$issue.

It is merged together with the pull requests of the other repositories, when all of them are green. See task R7 in https://github.com/vanillabp/ops/blob/main/OPERATIONS.md."
}

# take_main <repo> <branch> <head> <property> <version on main> <version> <pin>: brings main into
# the branch of a raise after a patch was merged there. Both changed the same line, so a plain
# merge has a conflict. So the branch takes the version of main first, then merges main, then
# goes back to its own version. This happens on a branch beside it, so the pull request gets one
# push and one build, and it is only moved forward, so nothing a worker added is lost.
take_main() {
  local repo=$1 branch=$2 head=$3 property=$4 current=$5 version=$6 pin=$7 beside="$2-main" new done=false
  gh_as "$repo" api -X DELETE "repos/$repo/git/refs/heads/$beside" >/dev/null 2>&1 || true
  gh_as "$repo" api "repos/$repo/git/refs" -f ref="refs/heads/$beside" -f sha="$head" >/dev/null || return 1
  replace_version "$repo" "$beside" "$property" "$version" "$current" "Take $pin $current from main" \
    && gh_as "$repo" api "repos/$repo/merges" -f base="$beside" -f head=main -f commit_message="Merge main into $branch" >/dev/null \
    && replace_version "$repo" "$beside" "$property" "$current" "$version" "Raise $pin from $current to $version" \
    && new=$(gh_as "$repo" api "repos/$repo/git/ref/heads/$beside" --jq .object.sha) \
    && gh_as "$repo" api -X PATCH "repos/$repo/git/refs/heads/$branch" -f sha="$new" -F force=false >/dev/null \
    && done=true
  gh_as "$repo" api -X DELETE "repos/$repo/git/refs/heads/$beside" >/dev/null 2>&1 || true
  [ "$done" = true ]
}

# set_version <property> <from> <to> <file>: replaces the value of the property in the file
set_version() {
  sed -i "s|<${1//./\\.}>${2//./\\.}</|<$1>$3</|" "$4"
}

merge_pr() { # <repo> <number> <head> <branch>
  gh_as "$1" api -X PUT "repos/$1/pulls/$2/merge" -f merge_method=merge -f sha="$3" >/dev/null || return 1
  # the branch is of no use any more; GitHub may have deleted it already
  gh_as "$1" api -X DELETE "repos/$1/git/refs/heads/$4" >/dev/null 2>&1 || true
}

ask() { # <issue> <pin> <version> <why> <heads> <links>
  local url number
  gh_as "$root" label create "$asked_label" -R "$root" --color FBCA04 \
    --description "A chain raise waits for a maintainer" >/dev/null 2>&1 || true
  gh_as "$root" label create "$approved_label" -R "$root" --color 0E8A16 \
    --description "A maintainer said yes to the merge of this chain raise" >/dev/null 2>&1 || true
  gh_as "$root" issue edit "$1" -R "$root" --add-label "$asked_label" --remove-label "$approved_label" >/dev/null || return 1
  slack_post "$(printf 'Chain raise needs a human: may %s %s be merged in all repositories?\nhttps://github.com/%s/issues/%s\nReply in this thread or on GitHub (replies here are copied to the GitHub issue).' "$2" "$3" "$root" "$1")"
  gh_as "$root" issue comment "$1" -R "$root" --body "<!-- ops-worker -->
May $2 $3 be merged? All pull requests are green:

$6

I ask because $4. For a yes, add the label \`$approved_label\` to this issue, or answer here and a worker adds it. For a no, close this issue and the pull requests.

<!-- chain-raise-asks: $5 -->${SLACK_TS:+
<!-- slack-ts: $SLACK_TS -->}" >/dev/null
}

finish() { # <issue> <pin> <version>
  gh_as "$root" issue close "$1" -R "$root" --comment "Every repository of the chain has $2 $3 on main." >/dev/null
}

note() { # <text>: one line for the daily overview
  local issue
  issue=$(open_overview)
  [ -n "$issue" ] && gh_as vanillabp/ops issue comment "$issue" -R vanillabp/ops --body "$1" >/dev/null
  return 0
}

# ---- The steps ----

# newer <a> <b>: is a a higher version than b?
newer() { [ "$1" != "$2" ] && at_least "$1" "$2"; }

# is_patch <from> <to>: do only the parts behind major and minor differ?
is_patch() { [ "$(cut -d. -f1,2 <<< "$1")" = "$(cut -d. -f1,2 <<< "$2")" ]; }

# patch_everywhere <version>: is it only a patch for every repository which is behind it?
# Reads the versions from $now.
patch_everywhere() {
  local current
  while read -r _ _ _ current; do
    if newer "$1" "$current" && ! is_patch "$current" "$1"; then return 1; fi
  done <<< "$now"
}

# behind <version>: does a repository in $now have an older version?
behind() {
  local current
  while read -r _ _ _ current; do newer "$1" "$current" && return 0; done <<< "$now"
  return 1
}

# begun <version>: does a repository in $now have this version or a newer one?
begun() {
  local current
  while read -r _ _ _ current; do at_least "$current" "$1" && return 0; done <<< "$now"
  return 1
}

# start_raise <pin> [patch]: opens the issue of a raise if Renovate offers a newer version. The
# highest patch comes before the highest minor. With 'patch' only a patch is started. Fails if
# nothing was started.
start_raise() {
  local pin=$1 only=${2:-} version link known patches="" others=""
  while read -r version link; do
    [ -n "$version" ] && behind "$version" || continue
    if patch_everywhere "$version"; then patches+="$version $link"$'\n'; else others+="$version $link"$'\n'; fi
  done < <(awk -F'\t' -v pin="$pin" '$1 == pin { print $2, $3 }' <<< "$updates" | sort -rV | awk '!seen[$1]++')
  [ "$only" = patch ] && others=""
  [ -n "$patches$others" ] || return 1
  known=$(raises all) || { warn "The issues of earlier raises could not be read."; return 1; }
  while read -r version link; do
    [ -n "$version" ] || continue
    if awk -v pin="$pin" -v v="$version" '$2 == pin && $3 == v { found = 1 } END { exit !found }' <<< "$known"; then
      summary "$pin $version: its raise was started before, so it is not started again."
      continue
    fi
    if [ -n "${DRY_RUN:-}" ]; then summary "Would start the raise of $pin to $version ($link)"; return 0; fi
    create_issue "$pin" "$version" "$link" && summary "Started the raise of $pin to $version."
    return
  done <<< "$patches$others"
  return 1
}

# advance <issue> <pin> <version> <labels>: takes one raise one step further. Reads the versions
# from $now.
advance() {
  local issue=$1 pin=$2 version=$3 labels=$4 branch="ops/chain-$2-$3"
  local repo file property current pr all_green=true forks_behind="" why="" heads="" links="" next="" step
  while read -r -u 3 repo file property current; do
    at_least "$current" "$version" && continue
    if is_fork "$repo"; then forks_behind+=" $repo"; continue; fi
    is_patch "$current" "$version" || why="it is more than a patch"
    pr=$(raise_pr "$repo" "$branch") || { warn "The pull request of $repo could not be read."; return 0; }
    if [ -z "$pr" ]; then
      if ! slot_free "$repo"; then summary "$pin $version: no build slot is free for the pull request of $repo; next time."; return 0; fi
      if [ -n "${DRY_RUN:-}" ]; then summary "Would open the pull request of $repo: $pin $current to $version"; return 0; fi
      if open_pr "$repo" "$branch" "$file" "$property" "$current" "$version" "$pin" "$issue"; then
        summary "Opened the pull request of $repo: $pin $current to $version."
      else
        warn "The pull request of $repo for $pin $version could not be opened."
      fi
      return 0
    fi
    if [ "$(jq -r .state <<< "$pr")" != OPEN ]; then
      warn "$(jq -r .url <<< "$pr") was closed without the version on main, so the raise of $pin to $version stands still."
      all_green=false
      continue
    fi
    if [ "$(jq -r .conflict <<< "$pr")" = true ]; then
      if ! slot_free "$repo"; then summary "$pin $version: no build slot is free to bring main into $(jq -r .url <<< "$pr"); next time."; return 0; fi
      if [ -n "${DRY_RUN:-}" ]; then summary "Would bring main into $(jq -r .url <<< "$pr")"; return 0; fi
      if take_main "$repo" "$branch" "$(jq -r .head <<< "$pr")" "$property" "$current" "$version" "$pin"; then
        summary "Brought main into $(jq -r .url <<< "$pr")."
        return 0
      fi
      warn "$(jq -r .url <<< "$pr") has a conflict with main which the script cannot solve."
    fi
    jq -e '.checks == "green" and .mergeable' <<< "$pr" >/dev/null || {
      all_green=false
      summary "$pin $version waits for $(jq -r '"\(.url) (checks: \(.checks), mergeable: \(.mergeable))"' <<< "$pr")."
    }
    [ "$(jq -r .onlyPoms <<< "$pr")" = true ] || why="${why:+$why, and }a pull request changes more than POMs ($(jq -r .url <<< "$pr"))"
    heads+=" $(jq -r .head <<< "$pr")"
    links+="- $(jq -r .url <<< "$pr")"$'\n'
    [ -n "$next" ] || next="$repo $(jq -r '"\(.number) \(.head) \(.url)"' <<< "$pr") $property"
  done 3<<< "$now"
  [ "$all_green" = true ] || return 0

  if [ -z "$next" ]; then
    if [ -n "$forks_behind" ]; then summary "$pin $version waits for the sync of$forks_behind."; return 0; fi
    if [ -n "${DRY_RUN:-}" ]; then summary "Would close $root#$issue: every repository has $pin $version"; return 0; fi
    finish "$issue" "$pin" "$version" && summary "Finished the raise of $pin to $version."
    return 0
  fi

  if [ -n "$why" ]; then
    # A yes counts for the commits it was given for. After a merge the rest is still among them.
    local asked head new=false
    asked=" $(asked_heads "$issue") "
    for head in $heads; do [[ "$asked" == *" $head "* ]] || new=true; done
    if [ "$new" = true ]; then
      if [ -n "${DRY_RUN:-}" ]; then summary "Would ask on $root#$issue about $pin $version, because $why"; return 0; fi
      ask "$issue" "$pin" "$version" "$why" "${heads# }" "$links" && summary "Asked on $root#$issue about $pin $version."
      return 0
    fi
    if [[ ",$labels," != *",$approved_label,"* ]]; then
      summary "$pin $version waits for a maintainer on $root#$issue."
      return 0
    fi
  fi

  local number sha url others
  read -r repo number sha url property <<< "$next"
  if ! slot_free "$repo"; then summary "Would merge $url, but no build slot is free; next time."; return 0; fi
  if [ -n "${DRY_RUN:-}" ]; then summary "Would merge $url"; return 0; fi
  others=$(other_changes "$repo" "$number" "$property")
  if merge_pr "$repo" "$number" "$sha" "$branch"; then
    summary "Merged $url."
    note "Merged $url: part of the raise of $pin to $version in all repositories of the chain ($root#$issue).${others:+ It also adds: $others}"
  else
    warn "$url could not be merged."
  fi
}

main() {
  local open pin issue version labels
  if paused chain-raise; then summary "chain-raise is paused in paused-workers.txt."; return 0; fi
  reads=$(chain_reads)
  # every pin has to be known for all six repositories, otherwise a raise would skip one unseen
  for pin in $chain_pins; do
    if [ "$(grep -c "^$pin " <<< "$reads")" -ne "$(wc -w <<< "$chain_repos")" ]; then
      echo "::error title=Chain raise::bin/check-the-chain.sh of $root does not name $pin for each repository of the chain"
      return 1
    fi
  done
  open=$(raises open) || { warn "The open raises could not be read."; return 1; }
  updates=$(renovate_updates)
  for pin in $chain_pins; do
    now=$(versions_now "$pin") || continue
    # a patch and a minor may both be open, the lower version goes first
    read -r issue _ version labels < <(grep -E "^[0-9]+ $pin " <<< "$open" | sort -k3,3V | head -n 1)
    if [ -z "${issue:-}" ]; then
      start_raise "$pin" || true
    elif ! patch_everywhere "$version" && ! begun "$version" && [[ ",${labels:-}," != *",$approved_label,"* ]] \
      && start_raise "$pin" patch; then
      : # the raise of the minor goes on after the patch
    else
      advance "$issue" "$pin" "$version" "${labels:-}"
    fi
    issue=""
  done
}

if [ "${BASH_SOURCE[0]}" = "$0" ]; then main; fi

# Sourced by find-work.sh. Task R1 of OPERATIONS.md, the direct case: a Renovate pull request
# which raises a package of STOP-LIST.md to or beyond its blocked version gets the label
# stop-list and one comment which names the entry. The indirect case is left to the worker
# which checks the update (task R3).

# stop_entries: prints "<dependency>\t<package prefix>\t<blocked version>" per package
stop_entries() {
  awk -F'|' 'NR > 2 && /^\|/ {
      dep = $2; blocked = $4; gsub(/^ +| +$/, "", dep); gsub(/^ +| +$/, "", blocked)
      n = split($3, packages, ",")
      for (i = 1; i <= n; i++) { p = packages[i]; gsub(/[ `]/, "", p); if (p != "") print dep "\t" p "\t" blocked }
    }' "$ops_root/STOP-LIST.md"
}

# at_least <version> <minimum>: true if version >= minimum, comparing numbers part by part
at_least() {
  [ "$(printf '%s\n%s\n' "$2" "$1" | sort -V | head -n 1)" = "$2" ]
}

# blocked_by <body>: prints the stop list entry the pull request body hits, or nothing.
# Renovate lists each update as a table row: | [package](...) ... | `from` → `to` |
blocked_by() {
  local body=$1 dep prefix version line package to
  while IFS=$'\t' read -r dep prefix version; do
    while read -r line; do
      package=$(sed -nE 's/^\| \[([^]]+)\].*/\1/p' <<< "$line")
      to=$(sed -nE 's/.*`[^`]+` → `([^`]+)`.*/\1/p' <<< "$line")
      [ -n "$package" ] && [ -n "$to" ] || continue
      case "$package" in
        "$prefix"*) at_least "${to#v}" "$version" && { echo "$dep from $version ($package $to)"; return; } ;;
      esac
    done < <(grep -E '^\| \[' <<< "$body")
  done < <(stop_entries)
}

mark_blocked() {
  local repo number body hit
  for repo in $(repos); do
    [ "$repo" = vanillabp/ops ] && continue
    while read -r number; do
      [ -n "$number" ] || continue
      body=$(gh_as "$repo" pr view "$number" -R "$repo" --json body --jq .body 2>/dev/null) || continue
      hit=$(blocked_by "$body")
      [ -n "$hit" ] || continue
      if [ -n "${DRY_RUN:-}" ]; then
        summary "Would mark $repo#$number: $hit"
        continue
      fi
      gh_as "$repo" label create stop-list -R "$repo" --color B60205 \
        --description "Held back by STOP-LIST.md in vanillabp/ops" >/dev/null 2>&1 || true
      gh_as "$repo" pr edit "$number" -R "$repo" --add-label stop-list >/dev/null \
        && gh_as "$repo" pr comment "$number" -R "$repo" --body "Held back by the stop list: $hit. See https://github.com/vanillabp/ops/blob/main/STOP-LIST.md. This pull request stays open and is not merged until the entry changes." >/dev/null \
        && summary "Marked $repo#$number: $hit"
    done < <(gh_as "$repo" pr list -R "$repo" --state open --limit 100 --json number,author,labels \
      --jq '.[] | select(.author.login == "app/renovate") | select([.labels[].name] | index("stop-list") | not) | .number' 2>/dev/null)
  done
}

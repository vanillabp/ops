#!/bin/bash
# Task U of OPERATIONS.md: the upstream releases and end-of-life dates of the products the
# adapters build on, and whether a Camunda 8 line should enter or leave the build matrix.
# Prints the body of the section "Upstream releases" of the weekly report, in markdown.
#
# Usage: upstream-releases.sh [since], where since is a UTC time like 2026-12-14T06:00:00Z.
# The default is seven days ago. The weekly report hands over the start of its own week, so
# "new" means new in that report's week and no state has to be kept between runs.
#
# Sources, all public:
# - releases: the GitHub releases of each product's repository
# - end of life of Spring Boot and Quarkus: endoflife.date
# - end of maintenance of each Camunda 8 minor: Camunda's release overview page. endoflife.date
#   has no Camunda product, and the overview page is where the README of camunda8-adapter
#   takes the dates its lines end on.
# - the lines of the build matrix: the line-* profiles of the pom.xml of each Camunda 8
#   repository, as bin/release-lines.sh of camunda8-adapter reads them
# Camunda 7, Operaton and CIB seven publish no end-of-life dates in a form a script can read,
# and the report says so instead of guessing.
#
# A source which cannot be read shows up as "could not be read", never as "nothing new".
# Needs no AI.
set -uo pipefail
. "$(dirname "$0")/lib.sh"

since=${1:-$(date -u -d '-7 days' +%FT%TZ)}
today=$(date -u +%F)
horizon=$(date -u -d '+90 days' +%F)
# endoflife.date and docs.camunda.io are asked without any login, so the request carries
# nothing which names this project or a person
agent="Mozilla/5.0 (compatible; release-watch)"

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

fetch() {
  curl -sS --fail -L --max-time 60 -A "$agent" "$1"
}

# ga_releases <owner/repo>: prints "<tag> <published at>" for each release which is no draft,
# no pre-release and has a plain version as its tag (v4.2.1, 8.10.14, 3.40.2.1). That leaves
# out tags like 2.2.4-SNAPSHOT, which Operaton marks as a pre-release, and 4.0.0.CR1.
# Fails if GitHub gives no answer. The first page of 100 is enough: the busiest repository,
# camunda/camunda, publishes about 20 releases a week; a page which does not reach back to
# $since says so on stderr.
ga_releases() {
  local list
  list=$(gh_as vanillabp/ops api "repos/$1/releases?per_page=100" \
    --jq '.[] | select((.draft or .prerelease) | not) | "\(.tag_name) \(.published_at)"') || return 1
  if [ "$(wc -l <<< "$list")" -ge 100 ] && [[ "$(tail -n 1 <<< "$list" | cut -d' ' -f2)" > "$since" ]]; then
    echo "$1 published more than 100 releases since $since; the list is cut." >&2
  fi
  grep -E '^v?[0-9]+(\.[0-9]+)+ ' <<< "$list"
  return 0
}

# new_releases <name> <owner/repo>: one line of the report with the releases since $since
new_releases() {
  local list new
  if ! list=$(ga_releases "$2" 2> "$work/error"); then
    echo "- $1 ([$2](https://github.com/$2/releases)): could not be read."
    return
  fi
  new=$(awk -v since="$since" '$2 >= since { print $1 }' <<< "$list" | sort -V -r | paste -sd, - | sed 's/,/, /g')
  echo "- $1 ([$2](https://github.com/$2/releases)): ${new:-nothing new}$( [ -s "$work/error" ] && echo " ($(cat "$work/error"))")"
}

echo "New releases since $(date -u -d "$since" +%F):"
echo
new_releases "Camunda 8" camunda/camunda
# The Community Edition of Camunda 7 ended with 7.24.0 and its repository is archived. The
# releases of the Enterprise Edition are not public. Should the repository come back, it is
# read like the others.
archived=$(gh_as vanillabp/ops api repos/camunda/camunda-bpm-platform --jq .archived 2>/dev/null)
case "$archived" in
  true) echo "- Camunda 7: the Community Edition has ended, its [repository](https://github.com/camunda/camunda-bpm-platform) is archived. Enterprise releases are not public, so nothing here lists them." ;;
  false) new_releases "Camunda 7" camunda/camunda-bpm-platform ;;
  *) echo "- Camunda 7 ([camunda/camunda-bpm-platform](https://github.com/camunda/camunda-bpm-platform)): could not be read." ;;
esac
new_releases Operaton operaton/operaton
new_releases "CIB seven" cibseven/cibseven
new_releases "Spring Boot" spring-projects/spring-boot
new_releases Quarkus quarkusio/quarkus
echo

# Camunda's release overview has one table row per maintained minor: the version (8.9, or
# 8.10.0 in the table of the newest minor), the release date and the scheduled end of
# maintenance, both written like "13 April 2027". Prints "<minor> <end as YYYY-MM-DD>".
# A page without any such row counts as not readable: its layout changed.
camunda8_ends() {
  fetch https://docs.camunda.io/docs/reference/announcements-release-notes/overview/ \
    | sed -E 's/<td[^>]*>/\n<td>/g' | sed -n -E 's/^<td>([^<]*).*/\1/p' \
    | awk '/^8\.[0-9]+(\.0)?$/ { minor = $0; sub(/\.0$/, "", minor); dates = 0; next }
           minor && /^[0-9]+ [A-Z][a-z]+ 20[0-9][0-9]$/ { if (++dates == 2) { print minor, $0; minor = "" } }' \
    | while read -r minor day month year; do
        echo "$minor $(date -u -d "$day $month $year" +%F)"
      done | sort -u | grep .
}

camunda8_ok=true
camunda8_ends > "$work/camunda8" || camunda8_ok=false

echo "End of life in the next 90 days (until $horizon):"
echo
# endoflife_soon <name> <product> [lts-only]: the cycles whose end of life falls into the next
# 90 days.
# 'eol' is the end of the free support; a date in 'extendedSupport' is paid support and does
# not count. 'eol' can also be true or false instead of a date, and then says nothing about
# when.
# With lts-only, only the dates of LTS cycles count. This is for Quarkus: a minor which is no
# LTS is supported until the next minor is released, and until then endoflife.date fills in an
# estimate, which looks like any other date in its API. So the newest cycle is named with that
# rule instead of the date, also when the estimate has already passed. An older cycle which is
# no LTS has ended and is left out.
endoflife_soon() {
  local cycles
  if ! cycles=$(fetch "https://endoflife.date/api/$2.json" 2>/dev/null \
      | jq -r --arg today "$today" --arg horizon "$horizon" --arg mode "${3:-}" \
        '(max_by(.releaseDate) | select($mode == "lts-only" and .lts == false)
            | "\(.cycle) (no LTS) when the next minor is released"),
         (.[] | select($mode != "lts-only" or .lts != false)
            | select((.eol | type) == "string" and .eol >= $today and .eol <= $horizon)
            | "\(.cycle) on \(.eol)")'); then
    echo "- $1 ([endoflife.date](https://endoflife.date/$2)): could not be read."
    return
  fi
  if [ -n "$cycles" ]; then
    echo "- $1 ([endoflife.date](https://endoflife.date/$2)): $(paste -sd, - <<< "$cycles" | sed 's/,/, /g')"
  else
    echo "- $1 ([endoflife.date](https://endoflife.date/$2)): none"
  fi
}
camunda8_overview="[release overview](https://docs.camunda.io/docs/reference/announcements-release-notes/overview/)"
if $camunda8_ok; then
  soon=$(awk -v today="$today" -v horizon="$horizon" '$2 >= today && $2 <= horizon { print $1 " on " $2 }' "$work/camunda8" \
    | paste -sd, - | sed 's/,/, /g')
  echo "- Camunda 8 (end of maintenance, Camunda's $camunda8_overview): ${soon:-none}"
else
  echo "- Camunda 8 (Camunda's $camunda8_overview): could not be read."
fi
endoflife_soon "Spring Boot" spring-boot
endoflife_soon Quarkus quarkus-framework lts-only
echo "- Camunda 7, Operaton and CIB seven publish no end-of-life dates a script can read. Check their pages by hand when a release of ours is planned."
echo

# The matrix of a Camunda 8 repository is its line-* profiles. A profile which sets
# camunda8.line.preview to true is the preview line, built against a pre-release of the next
# minor. The profiles are cut apart first, the way bin/line-preview.sh of camunda8-adapter
# does it, so a profile written on one line is read right as well. Prints "<line> ga" or
# "<line> preview", and fails if the POM cannot be read or has no line.
lines_of() {
  gh_as "$1" api "repos/$1/contents/pom.xml" -H 'Accept: application/vnd.github.raw' 2>/dev/null \
    | awk '{ gsub(/<profile>/, "\n<profile>\n"); gsub(/<\/profile>/, "\n</profile>\n"); print }' \
    | awk '$0 == "<profile>" { inside = 1; profile = ""; next }
           $0 == "</profile>" {
             if (inside && match(profile, /<id>line-[0-9][^<]*<\/id>/)) {
               line = substr(profile, RSTART + 9, RLENGTH - 14)
               print line, (profile ~ /<camunda8\.line\.preview>[[:space:]]*true[[:space:]]*</ ? "preview" : "ga")
             }
             inside = 0; next
           }
           inside { profile = profile $0 "\n" }' \
    | grep .
}

# The GA minors and the pre-releases of Camunda 8, from the releases of camunda/camunda.
# A minor is GA once its x.y.0 is out. An alpha counts only as 8.y.0-alphaN: the release
# candidates of an alpha (8.11.0-alpha3-rc1) are not meant for users.
camunda8_releases=$(gh_as vanillabp/ops api "repos/camunda/camunda/releases?per_page=100" \
  --jq '.[] | select(.draft | not) | .tag_name' 2>/dev/null)
newest_ga=$(grep -E '^8\.[0-9]+\.[0-9]+$' <<< "$camunda8_releases" | cut -d. -f1,2 | sort -V | tail -n 1)
newest_alpha=$(grep -E '^8\.[0-9]+\.0-alpha[0-9]+$' <<< "$camunda8_releases" | sort -V | tail -n 1)

echo "Camunda 8 build matrix:"
echo
if [ -z "$newest_ga" ] || ! $camunda8_ok; then
  echo "- Cannot say: the releases of camunda/camunda or Camunda's release overview could not be read."
else
  for repo in vanillabp/camunda8-adapter vanillabp/business-cockpit-camunda8-adapter; do
    name="[${repo#*/}](https://github.com/$repo/blob/main/pom.xml)"
    if ! lines=$(lines_of "$repo"); then
      echo "- $name: its lines could not be read."
      continue
    fi
    advice=()
    newest_line=$(cut -d' ' -f1 <<< "$lines" | sort -V | tail -n 1)
    while read -r line kind; do
      end=$(awk -v minor="$line" '$1 == minor { print $2 }' "$work/camunda8")
      if [ "$kind" = preview ]; then
        if grep -qx "$line" <<< "$(grep -E '^8\.[0-9]+\.[0-9]+$' <<< "$camunda8_releases" | cut -d. -f1,2)"; then
          advice+=("$line is GA now: its profile should stop being the preview line.")
        fi
      elif [ -z "$end" ]; then
        advice+=("$line has no end of maintenance on Camunda's overview, which lists only maintained minors. It may have ended: check, and if so it should leave.")
      elif [[ "$end" < "$today" ]]; then
        advice+=("$line should leave: Camunda's maintenance ended on $end.")
      elif [[ ! "$end" > "$horizon" ]]; then
        advice+=("$line should leave on $end, when Camunda's maintenance ends. It needs its last release before.")
      fi
    done <<< "$lines"
    # Only a minor newer than every line enters. An older minor still in maintenance which
    # never got a line (8.7) does not get one now, see "How long a line lives" in the README
    # of camunda8-adapter.
    if [ "$(printf '%s\n%s\n' "$newest_ga" "$newest_line" | sort -V | tail -n 1)" != "$newest_line" ]; then
      advice+=("$newest_ga should enter: Camunda released it as GA, and it has no line yet.")
    fi
    if [ -n "$newest_alpha" ]; then
      alpha_minor=$(cut -d. -f1,2 <<< "$newest_alpha")
      if [ "$(printf '%s\n%s\n' "$alpha_minor" "$newest_line" | sort -V | tail -n 1)" != "$newest_line" ] \
          && [ "$alpha_minor" != "$newest_ga" ]; then
        advice+=("$alpha_minor should enter as the preview line: Camunda published $newest_alpha.")
      fi
    fi
    line_list=$(awk '{ print $1 ($2 == "preview" ? " (preview)" : "") }' <<< "$lines" | sort -V | paste -sd, - | sed 's/,/, /g')
    if [ ${#advice[@]} -eq 0 ]; then
      echo "- $name has the lines $line_list. No line should enter or leave."
    else
      echo "- $name has the lines $line_list."
      printf '  - %s\n' "${advice[@]}"
    fi
  done
fi

#!/bin/bash
# Task B5 of OPERATIONS.md: what changed on the runners since the last weekly report, as markdown:
# the image behind 'ubuntu-latest', its JDKs and its build tools, and new releases of the actions
# which set up a build. All of these can turn a build red without a change in our code.
#
# Usage: runner-changes.sh <since> <file with the body of the last report>
#
# It reads the runner it runs on. GitHub rolls a new image out over some days, so another job of
# the same day can still have the older one. What it found stays in the report as a hidden
# line, and the next report compares with that.
set -uo pipefail
. "$(dirname "$0")/lib.sh"
since=${1:?start of the week}
last_report=${2:-/dev/null}

# "<name>\t<version>" of everything which is compared
versions() {
  local home release
  printf 'image\t%s\n' "${ImageOS:-unknown} ${ImageVersion:-unknown}"
  # JAVA_HOME_25_X64 and so on; setup-java takes these JDKs before it downloads one
  for home in $(compgen -v | grep -E '^JAVA_HOME_[0-9]+_' | sort -V); do
    release=$(sed -n 's/^JAVA_RUNTIME_VERSION="\(.*\)"/\1/p' "${!home}/release" 2>/dev/null)
    printf 'JDK %s\t%s\n' "$(cut -d_ -f3 <<< "$home")" "${release:-unknown}"
  done
  printf 'Maven\t%s\n' "$(mvn -v 2>/dev/null | sed -n 's/^Apache Maven \([^ ]*\).*/\1/p' | head -n 1)"
  printf 'Node.js\t%s\n' "$(node --version 2>/dev/null)"
  printf 'Docker\t%s\n' "$(docker version --format '{{.Server.Version}}' 2>/dev/null)"
}
now=$(versions | jq -R -s -c 'split("\n") | map(select(. != "") | split("\t") | {(.[0]): (if .[1] == "" then "unknown" else .[1] end)}) | add')
before=$(sed -n 's/^<!-- runner: \(.*\) -->\r\{0,1\}$/\1/p' "$last_report" | head -n 1 | jq -c . 2>/dev/null)

if [ -z "$before" ]; then
  echo "The last report did not note the runner, so this is the first state to compare with:"
  echo
  jq -r 'to_entries[] | "- \(.key): \(.value)"' <<< "$now"
elif [ "$before" = "$now" ]; then
  echo "The runner is the same as in the last report: $(jq -r .image <<< "$now")."
else
  jq -r -n --argjson before "$before" --argjson now "$now" '
    ($before + $now | keys_unsorted)[] | select($before[.] != $now[.])
    | "- \(.): \($before[.] // "not there") → \($now[.] // "gone")"'
fi
# ImageVersion has a third part (20261214.36.1) which the tag of the release does not have
image=$(cut -d. -f1,2 <<< "${ImageVersion:-}")
if [ -n "$image" ]; then
  echo
  echo "What the image holds: [release notes](https://github.com/actions/runner-images/releases/tag/${ImageOS}%2F$image)"
fi
echo
echo "New releases of the actions which set up a build:"
echo
for action in actions/checkout actions/setup-java actions/setup-node actions/cache; do
  new_releases "${action#*/}" "$action"
done
echo
echo "<!-- runner: $now -->"

#!/bin/bash
# Task B2 of OPERATIONS.md: starts the periodic builds of nightly.txt at night, in its order,
# so they do not run into the day. The ticker calls it every 15 minutes from 22:00 to 6:00
# Vienna time. Each call starts as many of the next builds as there are free slots: at most
# two builds run at a time across all repositories, and a blueprints run counts as two.
#
# A build counts as done for the night once a run of its workflow was started since 22:00 by
# a schedule or by hand (workflow_dispatch), so a late schedule of GitHub or a run started by
# a person is not repeated. A disabled workflow is left out.
#
# DRY_RUN=1 only prints what it would start.
set -uo pipefail
. "$(dirname "$0")/lib.sh"

max=${MAX_BUILDS:-2}
# the night began at 22:00 Vienna time: today's if it is evening, else yesterday's
if [ "$(TZ=Europe/Vienna date +%-H)" -ge 12 ]; then
  night=$(TZ=Europe/Vienna date +%F)
else
  night=$(TZ=Europe/Vienna date -d yesterday +%F)
fi
since=$(date -u -d "TZ=\"Europe/Vienna\" $night 22:00" +%FT%TZ)
# the weekday of the night, not of the hour: a Monday entry still starts at 1:00 on Tuesday
today=$(date -d "$night" +%u)

# without an answer from GitHub nothing is started: an empty answer is not a free slot
running=$(running_builds) || { summary "GitHub gave no answer; nothing started this time."; exit 0; }
weight=$(awk '{ s += $2 } END { print s + 0 }' <<< "$running")
started=0 waiting=0
while read -r repo file days; do
  [ -n "$repo" ] && [ "${repo:0:1}" != "#" ] || continue
  [ -z "$days" ] || grep -q "$today" <<< "$days" || continue
  state=$(gh_as "$repo" api "repos/$repo/actions/workflows/$file" --jq .state 2>/dev/null)
  [ "$state" = active ] || continue
  ran=$(gh_as "$repo" api "repos/$repo/actions/workflows/$file/runs?created=>=$since&per_page=20" \
    --jq '[.workflow_runs[] | select(.event == "schedule" or .event == "workflow_dispatch")] | length' 2>/dev/null)
  [ "${ran:-0}" -eq 0 ] || continue
  need=1
  [ "$repo" = vanillabp-blueprints/blueprints ] && need=2
  if [ $((weight + need)) -gt "$max" ]; then
    waiting=$((waiting + 1))
    # keep the order: a later build does not overtake one which waits for a slot
    break
  fi
  if [ -n "${DRY_RUN:-}" ]; then
    summary "Would start $repo $file"
  elif gh_as "$repo" workflow run "$file" -R "$repo" >/dev/null 2>&1; then
    summary "Started $repo $file"
  else
    echo "::warning title=Nightly build not started::$repo $file"
    continue
  fi
  weight=$((weight + need))
  started=$((started + 1))
done < "$ops_root/nightly.txt"

if [ "$started" -eq 0 ] && [ "$waiting" -eq 0 ]; then
  summary "All periodic builds of the night since $since are started."
elif [ "$started" -eq 0 ]; then
  summary "No free slot; the next build waits."
fi

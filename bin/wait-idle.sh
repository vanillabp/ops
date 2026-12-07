#!/bin/bash
# Waits until fewer than two builds run in the repositories of repos.txt, at most six hours.
# A worker calls it right before every push and merge. Two builds at a time keep the waits
# short without asking too much of Maven Central (HTTP 429). A blueprints run counts as two,
# so it runs alone. MAX_BUILDS changes the limit.
#
# Several waiters see a free slot in the same moment, and a build needs a minute before GitHub
# lists it. So the waiters line up: each one enters a queue file named after its start time,
# and only the oldest waiter still alive may take a slot. Taking a slot leaves a turn file
# under a lock, and a turn file younger than three minutes counts as a running build. By then
# the build is listed. The queue keeps a script that waits for long from losing every round.
set -uo pipefail
. "$(dirname "$0")/lib.sh"

max=${MAX_BUILDS:-2}
turn_file=${WAIT_IDLE_TURN_FILE:-/tmp/vanillabp-ci-turn}
queue_dir="$turn_file.queue"
turns_dir="$turn_file.turns"
mkdir -p "$queue_dir" "$turns_dir"
my_place="$queue_dir/$(date +%s%N)-$$"
touch "$my_place"
trap 'rm -f "$my_place"' EXIT

first_in_line() {
  local place pid
  for place in $(ls "$queue_dir" | sort); do
    pid=${place##*-}
    if kill -0 "$pid" 2>/dev/null; then
      [ "$queue_dir/$place" = "$my_place" ]
      return
    fi
    rm -f "$queue_dir/$place"
  done
  return 1
}

# take_turn <weight of the running builds>: takes a slot if one is free and this waiter is first
take_turn() {
  (
    flock 9
    first_in_line || exit 1
    find "$turns_dir" -type f -mmin +3 -delete
    recent=$(find "$turns_dir" -type f | wc -l)
    [ $(($1 + recent)) -lt "$max" ] || exit 1
    touch "$turns_dir/$(date +%s%N)-$$"
  ) 9> "$turn_file.lock"
}

for _ in $(seq 180); do
  running=$(running_builds)
  weight=$(awk '{ s += $2 } END { print s + 0 }' <<< "$running")
  if [ "$weight" -lt "$max" ] && take_turn "$weight"; then
    exit 0
  fi
  blocking=$(awk '{ print $1 }' <<< "$running" | paste -sd, -)
  echo "Waiting, ${blocking:-a waiter ahead in line} builds ($(date -u +%H:%M) UTC)"
  sleep $((100 + RANDOM % 40))
done
echo "Still busy after six hours: $blocking" >&2
exit 1

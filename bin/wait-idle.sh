#!/bin/bash
# Waits until no run is queued or in progress in any repository of repos.txt, at most six hours.
# A worker calls it right before every push, because only one build may run at a time.
#
# Several waiters see "idle" in the same moment, and a build needs a minute before GitHub lists it.
# So the waiters line up: each one enters a queue file named after its start time, and only the
# oldest waiter still alive may take the turn. Taking the turn touches a turn file under a lock,
# and every other waiter counts as busy until the turn is five minutes old. By then the build of
# the first one is listed. The queue keeps a script that waits for long from losing every round.
set -uo pipefail
. "$(dirname "$0")/lib.sh"

turn_file=${WAIT_IDLE_TURN_FILE:-/tmp/vanillabp-ci-turn}
queue_dir="$turn_file.queue"
mkdir -p "$queue_dir"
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

take_turn() {
  (
    flock 9
    first_in_line || exit 1
    if [ -f "$turn_file" ] && [ $(($(date +%s) - $(stat -c %Y "$turn_file"))) -lt 300 ]; then
      exit 1
    fi
    touch "$turn_file"
  ) 9> "$turn_file.lock"
}

for _ in $(seq 180); do
  if ! blocking=$(busy); then
    take_turn && exit 0
    blocking="an earlier waiter's"
  fi
  echo "Waiting, $blocking builds ($(date -u +%H:%M) UTC)"
  sleep $((100 + RANDOM % 40))
done
echo "Still busy after six hours: $blocking" >&2
exit 1

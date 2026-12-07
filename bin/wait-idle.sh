#!/bin/bash
# Waits until no run is queued or in progress in any repository of repos.txt, at most two hours.
# A worker calls it right before every push, because only one build may run at a time.
#
# Several waiters see "idle" in the same moment, and a build needs a minute before GitHub lists it.
# So the first waiter takes the turn: it touches a turn file under a lock, and every other waiter
# counts as busy until the turn is five minutes old. By then the build of the first one is listed.
set -uo pipefail
. "$(dirname "$0")/lib.sh"

turn_file=${WAIT_IDLE_TURN_FILE:-/tmp/vanillabp-ci-turn}
take_turn() {
  (
    flock 9
    if [ -f "$turn_file" ] && [ $(($(date +%s) - $(stat -c %Y "$turn_file"))) -lt 300 ]; then
      exit 1
    fi
    touch "$turn_file"
  ) 9> "$turn_file.lock"
}

for _ in $(seq 60); do
  if ! blocking=$(busy); then
    take_turn && exit 0
    blocking="another waiter's"
  fi
  echo "Waiting, $blocking builds ($(date -u +%H:%M) UTC)"
  sleep $((100 + RANDOM % 40))
done
echo "Still busy after two hours: $blocking" >&2
exit 1

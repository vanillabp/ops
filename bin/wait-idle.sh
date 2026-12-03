#!/bin/bash
# Waits until no run is queued or in progress in any repository of repos.txt, at most two hours.
# A worker calls it right before every push, because only one build may run at a time.
set -uo pipefail
. "$(dirname "$0")/lib.sh"

for _ in $(seq 60); do
  if ! blocking=$(busy); then
    exit 0
  fi
  echo "Waiting, $blocking builds ($(date -u +%H:%M) UTC)"
  sleep 120
done
echo "Still busy after two hours: $blocking" >&2
exit 1

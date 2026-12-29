#!/bin/bash
# Waits until fewer than two builds run in the repositories of repos.txt, at most six hours.
#
#   bin/wait-idle.sh ["what the build is for"]
#
# A worker calls it right before every push and merge. Two builds at a time keep the waits
# short without asking too much of Maven Central (HTTP 429). A blueprints run and a run of a
# Camunda 8 repository count as two (weight_of in lib.sh), so they run alone: nothing starts
# beside them, and a waiter for one of them gets its slot only when nothing runs. A waiter
# knows its repository from the sentence below, which names it, for example
# "merge business-cockpit-camunda8-adapter#205". BUILD_REPO=<owner/repo> names it outright.
# MAX_BUILDS changes the limit.
#
# Several waiters see a free slot in the same moment, and a build needs a minute before GitHub
# lists it. So the waiters line up: each one enters a queue file named after its start time,
# and only the oldest waiter still alive may take a slot. Taking a slot leaves a turn file
# under a lock, and a turn file counts as a running build until the list of running builds was
# asked for again at least 75 seconds after the turn was taken, because by then the build is
# listed and would count twice. A turn file never counts for longer than three minutes. The
# queue keeps a script that waits for long from losing every round.
#
# A waiter looks at the shared list every 30 to 45 seconds. That costs no call to GitHub: the
# list is asked for at most every 90 seconds, whatever the number of waiters.
#
# A waiter which takes a slot adds a line to <turn file>.log: the time, the Claude session and the
# sentence below. bin/build-queue.py reads it to name the agent of a running build.
#
# The page BUILD-QUEUE.md next to the checkout of this repository is written by
# bin/build-queue.py. It has stopped without a word before, so every round of a waiter looks at
# the age of the page: if it is older than five minutes, the waiter starts the script again,
# detached. Only a checkout which has the page next to it does that. The script allows one
# instance per machine, a second one ends at once, and what it prints goes to
# /tmp/vanillabp-build-queue.log.
#
# The sentence on the command line is what bin/build-queue.py shows next to a waiter, for
# example "Merge business-cockpit#513, the new rules of the chain check". Without one, the
# subject of the newest commit which the current branch has and origin/main does not.
#
# From 22:00 to 6:59 Vienna time a waiter takes no slot while a build of nightly.txt is still
# to be started by the scheduler (run-nightly.sh). IGNORE_NIGHT=1 lifts that for one call.
#
# Exit code 75: the GitHub tokens of a worker are too old for a push (OPS_TOKENS_UNTIL, seconds
# since 1970, set by worker.yaml). No slot was taken. Nobody else sets that variable.
set -uo pipefail
. "$(dirname "$0")/lib.sh"

max=${MAX_BUILDS:-2}
turn_file=${WAIT_IDLE_TURN_FILE:-/tmp/vanillabp-ci-turn}
queue_dir="$turn_file.queue"
turns_dir="$turn_file.turns"
mkdir -p "$queue_dir" "$turns_dir"
my_place="$queue_dir/$(date +%s%N)-$$"
purpose=${1:-}
if [ -z "$purpose" ]; then
  purpose=$(git log -1 --no-merges --format=%s origin/main..HEAD 2>/dev/null)
fi
printf '%s\n' "$purpose" > "$my_place"

# need: how many slots the build of this waiter takes, from the repository it is for. The
# sentence names it as a whole word, so "camunda8-adapter" is not found in
# "business-cockpit-camunda8-adapter". A sentence which names no repository needs one slot.
need=1
for repo in ${BUILD_REPO:-$(repos)}; do
  name=${repo#*/}
  if [ -n "${BUILD_REPO:-}" ] || [[ "$purpose" =~ (^|[^A-Za-z0-9_-])"$name"([^A-Za-z0-9_-]|$) ]]; then
    w=$(weight_of "$repo")
    [ "$w" -gt "$need" ] && need=$w
  fi
done
# MAX_BUILDS=1 lets every build run alone, a heavy one included
[ "$need" -gt "$max" ] && need=$max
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

# take_turn <weight of the running builds>: takes the slots this waiter needs if they are free
# and this waiter is first
take_turn() {
  (
    flock 9
    first_in_line || exit 1
    find "$turns_dir" -type f -mmin +3 -delete
    # The list was asked for at this second (0 if never). A turn taken at least 75 seconds
    # before that is in the list already, so it does not count a second time.
    asked=$(stat -c %Y "$turn_file.running" 2>/dev/null || echo 0)
    # A turn file is named <nanoseconds>-<pid>-<slots taken>.
    recent=0
    for turn in "$turns_dir"/*; do
      [ -f "$turn" ] || continue
      name=$(basename "$turn")
      taken=${name%%-*}
      slots=${name##*-}
      [[ "$slots" =~ ^[0-9]$ ]] && [ "$name" != "$taken-$slots" ] || slots=1
      [ $((asked - taken / 1000000000)) -ge 75 ] || recent=$((recent + slots))
    done
    [ $(($1 + recent + need)) -le "$max" ] || exit 1
    touch "$turns_dir/$(date +%s%N)-$$-$need"
  ) 9> "$turn_file.lock"
}

# shared_running_builds: running_builds, asked at most every 90 seconds for all waiters together.
# Each round costs one API call per repository, and ten waiters asking on their own used up the
# hourly API limit of the account. A failed answer is not kept, and fails here as well.
shared_running_builds() {
  local cache="$turn_file.running"
  (
    flock 8
    if [ -z "$(find "$cache" -newermt '-90 seconds' 2>/dev/null)" ]; then
      running_builds > "$cache.new" || { rm -f "$cache.new"; exit 1; }
      mv "$cache.new" "$cache"
    fi
    cat "$cache"
  ) 8> "$turn_file.running.lock"
}

# shared_nightly_pending: nightly_pending, asked at most every five minutes for all waiters
# together. Fails if GitHub gave no answer.
shared_nightly_pending() {
  local cache="$turn_file.nightly"
  (
    flock 8
    if [ -z "$(find "$cache" -newermt '-300 seconds' 2>/dev/null)" ]; then
      nightly_pending > "$cache.new" || { rm -f "$cache.new"; exit 1; }
      mv "$cache.new" "$cache"
    fi
    cat "$cache"
  ) 8> "$turn_file.nightly.lock"
}

# keep_the_queue_page_alive: starts bin/build-queue.py again if the page has not been written for
# five minutes. The script writes it every 20 seconds, so an older page means it is not running.
keep_the_queue_page_alive() {
  local root page
  root=$(cd "$(dirname "$0")/.." && pwd)
  page="$(dirname "$root")/BUILD-QUEUE.md"
  [ -f "$page" ] || return 0
  [ -n "$(find "$page" -mmin +5 2>/dev/null)" ] || return 0
  [ -x "$root/bin/build-queue.py" ] || return 0
  (setsid nohup "$root/bin/build-queue.py" >> /tmp/vanillabp-build-queue.log 2>&1 < /dev/null &)
}

blocking=""
said=""
said_at=0
deadline=$(( $(date +%s) + 21600 ))
while [ "$(date +%s)" -lt "$deadline" ]; do
  if [ -n "${OPS_TOKENS_UNTIL:-}" ] && [ "$(date +%s)" -ge "$OPS_TOKENS_UNTIL" ]; then
    echo "Your GitHub tokens are too old for a push, and no slot was taken. Do not push. Commit" \
      "locally, write 'STATUS: new-tokens' as the only line of result.md and end your turn." >&2
    exit 75
  fi
  keep_the_queue_page_alive
  # At night the builds of nightly.txt come first (task B2): a waiter takes no slot while one
  # of them is still to be started. The scheduler starts them every 15 minutes, and a slot
  # which is free between two of its calls is kept for it.
  if [ -z "${IGNORE_NIGHT:-}" ] && in_night_window; then
    if ! pending=$(shared_nightly_pending) || [ -n "$pending" ]; then
      echo "Waiting, the nightly builds come first at night: ${pending%%$'\n'*} ($(date -u +%H:%M) UTC)"
      sleep $((240 + RANDOM % 60))
      continue
    fi
  fi
  if ! running=$(shared_running_builds); then
    # Usually the API limit: it comes back within the hour, and asking again sooner costs more
    echo "GitHub gave no answer, perhaps the API limit; asking again later ($(date -u +%H:%M) UTC)"
    sleep $((240 + RANDOM % 60))
    continue
  fi
  weight=$(awk '{ s += $2 } END { print s + 0 }' <<< "$running")
  if [ $((weight + need)) -le "$max" ] && take_turn "$weight"; then
    # Who took the slot and what for, so that bin/build-queue.py can name the agent next to
    # the build which follows. One line: time in nanoseconds, session, purpose.
    printf '%s\t%s\t%s\n' "$(date +%s%N)" "${CLAUDE_CODE_SESSION_ID:-}" "${purpose//[$'\t\n']/ }" \
      >> "$turn_file.log" 2>/dev/null || true
    exit 0
  fi
  blocking=$(awk '{ print $1 }' <<< "$running" | paste -sd, -)
  # Said when it changes, and otherwise every five minutes, so a long wait does not fill a log
  now=$(date +%s)
  if [ "$blocking" != "$said" ] || [ $((now - said_at)) -ge 300 ]; then
    echo "Waiting, ${blocking:-a waiter ahead in line} builds ($(date -u +%H:%M) UTC)"
    said=$blocking
    said_at=$now
  fi
  sleep $((30 + RANDOM % 16))
done
echo "Still busy after six hours: $blocking" >&2
exit 1

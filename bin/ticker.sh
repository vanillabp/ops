#!/bin/bash
# The clock of this repository. GitHub starts the scheduled workflows of a small repository
# hours late or not at all, so this script starts them itself with workflow_dispatch, on the
# timetable below (Vienna time). It runs for about five hours and 45 minutes, below the six
# hours a job may run, and then starts the workflow "Ticker" again, which takes over.
#
#   every 15 minutes (:07 :22 :37 :52)         Rerun infrastructure failures
#   working days 6:20 to 20:50, every 30 min   Find work for a worker
#   every hour at :15                          Weekly report (it decides itself when to write)
#   3:00                                       Keep the schedules alive
#   8:00                                       Token reminder (it posts only near the end)
#   5:30, or as soon as possible until 12:00   Daily overview, once a day
set -uo pipefail
repo=${GITHUB_REPOSITORY:?}
minutes=${TICKER_MINUTES:-345}

start() {
  if gh workflow run "$1" -R "$repo"; then
    echo "$(TZ=Europe/Vienna date '+%F %H:%M') started $1"
  else
    echo "::warning title=Not started::$1 could not be started"
    return 1
  fi
}

# true if the daily overview ran today (Vienna) already, whoever started it
overview_ran_today() {
  local midnight
  midnight=$(date -u -d "TZ=\"Europe/Vienna\" $(TZ=Europe/Vienna date +%F) 00:00" +%FT%TZ)
  gh run list -R "$repo" -w daily-overview.yaml -L 10 --json createdAt \
    --jq ".[] | select(.createdAt >= \"$midnight\") | .createdAt" | grep -q .
}

overview_done=false
for _ in $(seq "$minutes"); do
  read -r day hour minute <<< "$(TZ=Europe/Vienna date '+%u %-H %-M')"

  case $minute in
    7 | 22 | 37 | 52) start rerun-infra-failures.yaml ;;
  esac

  if [ "$day" -le 5 ] && { [ "$minute" -eq 20 ] || [ "$minute" -eq 50 ]; } \
      && [ "$hour" -ge 6 ] && [ "$hour" -le 20 ]; then
    start find-work.yaml
  fi

  [ "$minute" -eq 15 ] && start weekly-report.yaml

  [ "$hour" -eq 3 ] && [ "$minute" -eq 0 ] && start keep-schedules-alive.yaml

  [ "$hour" -eq 8 ] && [ "$minute" -eq 0 ] && start token-reminder.yaml

  if [ "$overview_done" = false ] && [ "$hour" -ge 5 ] && [ "$hour" -lt 12 ] \
      && { [ "$hour" -gt 5 ] || [ "$minute" -ge 30 ]; }; then
    if overview_ran_today; then
      overview_done=true
    else
      start daily-overview.yaml && overview_done=true
    fi
  fi
  # a new day: the overview is due again
  [ "$hour" -eq 0 ] && overview_done=false

  sleep $(( 60 - $(date +%-S) ))
done

start ticker.yaml

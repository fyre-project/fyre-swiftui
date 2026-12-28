#!/usr/bin/env bash
# limit.sh TIME COMMAND...   Runs a command, and ends it when the time is over, with everything that it has started.
#
# TIME is like 90s or 45m. A command that was stopped counts as "not run", and the exit code is 124. The time limit of a step
# on GitHub only ends the script. What that has started goes on, and takes the processors and the build folder from the next step.
#
# One limit can stand inside of another. It then ends a little earlier, so that the script around it can still say what is missing.
set -euo pipefail

case "$1" in
  *m) seconds=$((${1%m} * 60)) ;;
  *s) seconds="${1%s}" ;;
  *)
    echo "error: '$1' is no time. Use 90s or 45m." >&2
    exit 1
    ;;
esac
shift
started_at="$(date +%s)"
# When a limit around this one says so, it has to end earlier.
if ((started_at + seconds > ${FYRE_STOPS_AT:-started_at + seconds})); then seconds=$((FYRE_STOPS_AT - started_at)); fi
# A limit inside of this one leaves a tenth of the time, but at most three minutes.
reserve=$((seconds / 10 < 180 ? seconds / 10 : 180))
# The whole command can be longer than a screen.
name="$*"
name="${name:0:80}"
if ((seconds <= 0)); then
  echo "NOT RUN: there was no time left for $name" >&2
  exit 124
fi

# Prints a process and everything that it has started. A process group is not enough, because SwiftPM makes new ones.
list_processes() {
  local child
  echo "$1"
  for child in $(pgrep -P "$1"); do list_processes "$child"; done
}

stop_command() {
  local process processes waited
  processes="$(list_processes "$command")"
  # xcodebuild still writes its results after this signal, which takes a while.
  # shellcheck disable=SC2086
  kill -INT $processes 2>/dev/null || true
  for ((waited = 0; waited < 90; waited++)); do
    # shellcheck disable=SC2086
    kill -0 $processes 2>/dev/null || return 0
    sleep 1
  done
  for process in $processes; do
    # shellcheck disable=SC2046
    kill -KILL $(list_processes "$process") 2>/dev/null || true
  done
}

end_timer() {
  kill -KILL -- "-$timer" 2>/dev/null || true
}

# With this, each command in the background gets a process group of its own, and hears the signal INT.
set -m
FYRE_STOPS_AT="$((started_at + seconds - reserve))" "$@" &
command=$!
{ sleep "$seconds" && kill -ALRM $$; } > /dev/null 2>&1 &
timer=$!
set +m

is_over=false
trap 'is_over=true' ALRM
trap 'stop_command; end_timer; exit 130' INT TERM
code=0
wait "$command" || code=$?
if [[ "$is_over" == true ]]; then
  stop_command
  echo "NOT RUN: stopped after $(($(date +%s) - started_at)) s: $name" >&2
  exit 124
fi
end_timer
exit "$code"

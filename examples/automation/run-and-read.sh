#!/bin/sh
# Runs a command in a pane you can watch, waits for it, prints its output and exits with its status.
#   run-and-read.sh NAME PANE COMMAND     (start Kiwi with --control NAME; `kiwi ctl NAME list` shows panes)
set -eu
name=$1 pane=$2 command=$3
ctl() { ${KIWI:-kiwi} ctl "$name" "$@"; }
number() { sed -n "s/.*\"$1\":\([0-9]*\).*/\1/p"; }
cursor=$(ctl events | number cursor) # taken first, so that a quick command is not missed
ctl send-text "$pane" "$command" > /dev/null
ctl send-text "$pane" --no-paste "$(printf '\r')" > /dev/null
ended=$(ctl wait "$pane" command --after "$cursor" --timeout 60)
ctl command-output "$pane" | python3 -c 'import json, sys; print(json.load(sys.stdin)["output"].strip("\n"))'
status=$(printf '%s' "$ended" | number exit_status)
exit "${status:-0}"

#!/bin/sh
# Runs a command in a pane you can watch, prints its output and exits with its status.
#   run-and-read.sh NAME PANE COMMAND     (start Kiwi with --control NAME; `kiwi ctl NAME` shows panes)
set -eu
${KIWI:-kiwi} ctl "$1" run-command "$2" --timeout 60 -- "$3" | python3 -c '
import json, sys
ran = json.load(sys.stdin)
print(ran["output"], end="")
sys.exit(ran.get("exit_status", 0) if ran["finished"] else "still running")'

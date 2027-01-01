#!/bin/sh
# Opens a tab for working on a web project: the server on the left, its tests on the right once it is ready, and a
# shell of your own below them.
#   work-layout.sh NAME WINDOW FOLDER [SERVER_COMMAND] [READY_TEXT] [TEST_COMMAND]
set -eu
name=$1 window=$2 folder=$3 server=${4:-npm run dev} ready=${5:-http://} tests=${6:-npm test}
ctl() { ${KIWI:-kiwi} ctl "$name" "$@"; }
pane() { sed -n 's/.*"pane_id":\([0-9]*\).*/\1/p'; }
left=$(ctl new-tab "$window" --cwd "$folder" | pane)
right=$(ctl split "$left" right --cwd "$folder" | pane)
below=$(ctl split "$right" down --cwd "$folder" | pane)
ctl rename "$left" Server > /dev/null
ctl rename "$right" Tests > /dev/null
ctl run-command "$left" --until "$ready" --timeout 60 -- "$server" > /dev/null
ctl run-command "$right" --timeout 0 -- "$tests" > /dev/null # goes on by itself
ctl focus "$below"

#!/bin/bash
#
# What happens when a Call of Duty server's game ends, with and without an agent
# of Plulocity's. Runs the real functions, with a script in the game's place and
# without containers. In the image, or anywhere with bash 5 and GNU tools:
#
#   docker run --rm -v "$PWD:/repo:ro" --entrypoint bash ghcr.io/ayymoss/plutainer:latest /repo/tools/test-game-end.sh
#
set -uo pipefail
LIB="$(cd "$(dirname "${BASH_SOURCE[0]}")/../scripts/lib" && pwd)"
WORK="$(mktemp -d)"; trap 'rm -rf "$WORK"' EXIT
failed=0

# run NAME EXPECTED SETUP GAME: EXPECTED is a pattern for what it prints and how it ends
run() {
  local out code
  (  # into a file, as what the watcher leaves behind would keep a pipe open
    exec > "$WORK/out" 2>&1; set -euo pipefail
    export PLUTAINER_APP_DIR="$WORK/app"; rm -rf "$WORK/app"; mkdir -p "$WORK/app/runtime"
    source "$LIB/core.sh"; source "$LIB/cod.sh"
    PLUTAINER_RUNTIME_DIR="$WORK/app/runtime"; PLULOCITY_AGENTS_DIR="$PLUTAINER_RUNTIME_DIR/.plulocity"
    PLULOCITY_GOOD_DIR="$PLULOCITY_AGENTS_DIR.good"; PLULOCITY_FAILED_FILE="$PLULOCITY_AGENTS_DIR.failed"; PLUTAINER_PLUTONIUM_DIR="$WORK/none"
    GAME_NAME=cod2 BASE_GAME=cod2 COD_ENGINE=activision COD_LABEL="Call of Duty 2"
    unset PLULOCITY_PROXY PLULOCITY_RESTART _PLUTAINER_STARTED_OVER
    sleep() { [[ "$1" == 30 || "$1" == 5 ]] && echo "sleep $1" >&2 || command sleep "$1"; }
    plutainer_start_over() { echo "START OVER ${1:-0}"; exit 77; }
    plutainer_end_the_rest() { echo "END THE REST"; }
    cod_can_start_over() { true; }
    agent() { mkdir -p "$1"; echo "$2" > "$1/plulocity-agent.so"; echo cod2 > "$1/GAME"; echo "$2" > "$1/VERSION"; }
    installed() { mkdir -p "$PLUTAINER_RUNTIME_DIR/gamefiles"; cp "$PLULOCITY_AGENTS_DIR/plulocity-agent.so" "$PLUTAINER_RUNTIME_DIR/gamefiles/"; sha256sum < "$PLULOCITY_AGENTS_DIR/plulocity-agent.so" | cut -d' ' -f1 > "$PLUTAINER_RUNTIME_DIR/.plulocity-agent"; }
    eval "$3"
    cod_offer_plulocity_restart
    launch_game bash -c "$4"
  )
  code=$?; out="$(cat "$WORK/out") [$code]"; out="${out//$'\n'/ | }"
  if [[ "$out" == $2 ]]; then echo "PASS $1"; else echo "FAIL $1: $out"; failed=1; fi
}

as_ever='\[INFO\] Game process exited (rc=*). | \[INFO\] Sleeping 30s before container exit to throttle restart. | sleep 30 \[*\]'
proxy='PLULOCITY_PROXY=a.b; agent "$PLULOCITY_AGENTS_DIR" new; installed;'
good='agent "$PLULOCITY_GOOD_DIR" old;'

run "without Plulocity: a crash"            "${as_ever/rc=\*/rc=3}"  ''  'exit 3'
run "without Plulocity: a normal end"       "${as_ever/rc=\*/rc=0}"  ''  'exit 0'
run "with an agent of the user's own"       "$as_ever"  'PLULOCITY_PROXY=a.b; agent "$PLUTAINER_RUNTIME_DIR/gamefiles" own'  'exit 3'
run "under another init"                    "*not restarted for newer agents*$as_ever"  "$proxy cod_can_start_over() { false; }"  'exit 3'
run "the first agent, and no last one"      "$as_ever"  "$proxy"  'exit 3'
run "asked to start again"                  "*Starting again*START OVER 0 \[77\]"  "$proxy"  'touch "$PLULOCITY_RESTART"'
run "a file from an earlier start"          "$as_ever"  "$proxy mkdir -p /tmp/plulocity-restart.old; touch /tmp/plulocity-restart.old/restart"  'exit 3'
run "a new agent, once"                     "*Trying it again (1 of 4)*sleep 5 | START OVER 1 \[77\]"  "$proxy $good"  'exit 3'
run "a new agent, for the last time"        "*Going back to the last one*sleep 5 | START OVER 0 \[77\]"  "$proxy $good _PLUTAINER_STARTED_OVER=3"  'exit 3'
run "World at War gets more tries"          "*Trying it again (4 of 8)*"  "$proxy $good BASE_GAME=t4 _PLUTAINER_STARTED_OVER=3"  'exit 3'
run "a proven agent, long after its start"  "$as_ever"  "$proxy $good PLULOCITY_PROVEN_AFTER=1"  'touch "$PLULOCITY_RESTART.runs"; sleep 1.7; exit 3'
run "a new agent with which the game hangs"  "*has not run a frame*END THE REST*START OVER 0 \[77\]"  "$proxy $good PLULOCITY_PROVEN_AFTER=1"  'sleep 1.7'
run "an end just before the watcher looks"  "*Trying it again (1 of 4)*START OVER 1 \[77\]"  "$proxy $good PLULOCITY_PROVEN_AFTER=2; sleep() { command sleep \"\${1/#5/3}\"; }"  'sleep 1; exit 3'
run "started again, and it ends early"      "*Trying again (2 of 4)*START OVER 2 \[77\]"  "$proxy _PLUTAINER_STARTED_OVER=1"  'exit 3'
run "but not for ever"                      "$as_ever"  "$proxy _PLUTAINER_STARTED_OVER=4"  'exit 3'
run "one that failed is not taken again"    "*staying on version old*$as_ever"  "$proxy $good cod_plulocity_sum \"\$PLULOCITY_AGENTS_DIR\" > \"\$PLULOCITY_FAILED_FILE\"; cod_choose_plulocity_agent; installed; [[ \$(cat \"\$PLULOCITY_AGENTS_DIR/VERSION\") == old ]]"  'exit 3'
run "no room for a copy of the last one"    "*could not bring back*Trying it again (1 of 4)*"  "$proxy $good cod_plulocity_sum \"\$PLULOCITY_AGENTS_DIR\" > \"\$PLULOCITY_FAILED_FILE\"; cp() { return 1; }; cod_choose_plulocity_agent; [[ \$(cat \"\$PLULOCITY_AGENTS_DIR/VERSION\") == new ]]"  'exit 3'

(( ! failed )) && echo PASS
exit "$failed"

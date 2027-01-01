#!/bin/bash
#
# What happens when a Call of Duty server's game ends, with and without an agent
# of Plulocity's, and when there is none to start it with. Runs the real functions, with a script in the game's place and
# without containers. In the image, or anywhere with bash 5 and GNU tools:
#
#   docker run --rm -v "$PWD:/repo:ro" --entrypoint bash ghcr.io/ayymoss/plutainer:latest /repo/tools/test-game-end.sh
#
set -uo pipefail
LIB="$(cd "$(dirname "${BASH_SOURCE[0]}")/../scripts/lib" && pwd)"
WORK="$(mktemp -d)"; trap 'rm -rf "$WORK"' EXIT
failed=0

# The pauses are only named, and take no time. All others are real.
mkdir "$WORK/bin"; real="$(command -v sleep)"
cat > "$WORK/bin/sleep" <<SHIM
#!/bin/bash
echo \$\$ >> "$WORK/sleeps"
case "\$1" in 30|5) echo "sleep \$1" >&2; exec "$real" 0.05;; *) exec "$real" "\$1";; esac
SHIM
printf '#!/bin/bash\nexit "$(cat "%s/health")"\n' "$WORK" > "$WORK/healthcheck.sh"
chmod +x "$WORK/bin/sleep" "$WORK/healthcheck.sh"; export PATH="$WORK/bin:$PATH" WORK TMPDIR="$WORK/tmp"; mkdir "$TMPDIR"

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
    eval "real_$(declare -f cod_nap)"
    cod_nap() { case "$1" in 5|30) sleep 0.2;; *) real_cod_nap "$1";; esac; }
    PLUTAINER_ROOT="$WORK"; echo 1 > "$WORK/health"
    plutainer_start_over() { echo "START OVER ${1:-0}"; exit 77; }
    plutainer_end_the_rest() { echo "END THE REST"; kill -KILL "$(cat "$WORK/game")"; }
    cod_can_start_over() { true; }
    eval "real_$(declare -f cod_is_whole_library)"; cod_is_whole_library() { true; }  # what stands for agents in here is text
    PLULOCITY_AGENT_PORT=28970
    agent() { mkdir -p "$1"; echo "$2 ${3-plulocity tells that it runs}" > "$1/plulocity-agent.so"; echo cod2 > "$1/GAME"; echo "$2" > "$1/VERSION"; }
    installed() { mkdir -p "$PLUTAINER_RUNTIME_DIR/gamefiles"; cp "$PLULOCITY_AGENTS_DIR/plulocity-agent.so" "$PLUTAINER_RUNTIME_DIR/gamefiles/"; sha256sum < "$PLULOCITY_AGENTS_DIR/plulocity-agent.so" | cut -d' ' -f1 > "$PLUTAINER_RUNTIME_DIR/.plulocity-agent"; }
    eval "$3"
    cod_offer_plulocity_restart
    cod_watch_quit
    launch_game bash -c "echo \$\$ > $WORK/game; await() { for _ in {1..600}; do [ ! -e \"\$1\" ] || return 0; sleep .1; done; echo GAVE UP; }; $4"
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
run "a file from an earlier start"          "$as_ever"  "$proxy mkdir -p \"\$TMPDIR/plulocity-restart.old\"; touch \"\$TMPDIR/plulocity-restart.old/restart\""  'exit 3'
run "a new agent, once"                     "*Trying it again (1 of 4)*sleep 5 | START OVER 1 \[77\]"  "$proxy $good"  'exit 3'
run "a new agent, for the last time"        "*Going back to the last one*sleep 5 | START OVER 0 \[77\]"  "$proxy $good _PLUTAINER_STARTED_OVER=3"  'exit 3'
run "World at War gets more tries"          "*Trying it again (4 of 8)*"  "$proxy $good BASE_GAME=t4 _PLUTAINER_STARTED_OVER=3"  'exit 3'
soon="PLULOCITY_PROVEN_AFTER=1 PLULOCITY_HANGS_AFTER=20; cod_plulocity_port_listens() { return 0; };"  # the agent is in, whatever else
proven='await "${PLULOCITY_RESTART%/*}/proven"; exit 3'
run "one that works, however soon it ends"  "$as_ever"  "$proxy $good PLULOCITY_PROVEN_AFTER=1"  "touch \"\$PLULOCITY_RESTART.runs\"; $proven"
run "one that has yet to run, a while later"  "*Trying it again (1 of 4)*START OVER 1 \[77\]"  "$proxy $good PLULOCITY_PROVEN_AFTER=1 PLULOCITY_HANGS_AFTER=100000"  'sleep 1.5; exit 3'
run "one with which the game hangs"         "*has not run a frame*END THE REST*START OVER 0 \[77\]"  "$proxy $good $soon"  'exec sleep 60'
run "the same, but people may be playing"   "*but the game answers. So this goes on, and*Trying it again (1 of 4)*START OVER 1 \[77\]"  "$proxy $good $soon echo 0 > \"\$WORK/health\""  'await "${PLULOCITY_RESTART%/*}/judged"; sleep 1; exit 3'
run "the same, with the health check off"    "*is not known, as PLUTAINER_HEALTHCHECK is off*Trying it again (1 of 4)*"  "$proxy $good $soon echo 0 > \"\$WORK/health\"; export PLUTAINER_HEALTHCHECK=false"  'await "${PLULOCITY_RESTART%/*}/judged"; sleep 1; exit 3'
run "one that ran, and then stands still"   "*Trying it again (1 of 4)*START OVER 1 \[77\]"  "$proxy $good $soon"  'touch -d "-1 hour" "$PLULOCITY_RESTART.runs"; sleep 3; exit 3'
run "one from before that says nothing"     "$as_ever"  "PLULOCITY_PROXY=a.b; agent \"\$PLULOCITY_AGENTS_DIR\" new ''; installed; $good PLULOCITY_PROVEN_AFTER=1"  "$proven"
run "started again, and it ends early"      "*Trying again (2 of 4)*START OVER 2 \[77\]"  "$proxy _PLUTAINER_STARTED_OVER=1"  'exit 3'
run "but not for ever"                      "$as_ever"  "$proxy _PLUTAINER_STARTED_OVER=4"  'exit 3'
run "one that failed is not taken again"    "*staying on version old*$as_ever"  "$proxy $good cod_plulocity_sum \"\$PLULOCITY_AGENTS_DIR\" > \"\$PLULOCITY_FAILED_FILE\"; cod_choose_plulocity_agent; installed; [[ \$(cat \"\$PLULOCITY_AGENTS_DIR/VERSION\") == old ]]"  'exit 3'
run "no room for a copy of the last one"    "*could not bring back*Trying it again (1 of 4)*"  "$proxy $good cod_plulocity_sum \"\$PLULOCITY_AGENTS_DIR\" > \"\$PLULOCITY_FAILED_FILE\"; cp() { return 1; }; cod_choose_plulocity_agent; [[ \$(cat \"\$PLULOCITY_AGENTS_DIR/VERSION\") == new ]]"  'exit 3'
refuses='echo -n "too new" > "$PLULOCITY_RESTART.refused"; exit 1'
run "a new agent that cannot work"          "*agent cannot work in it: too new | *Going back to the last one. | sleep 5 | START OVER 0 \[77\]"  "$proxy $good"  "$refuses"
run "nor can the last one"                  "*agent cannot work in it: too new | $as_ever"  "PLULOCITY_PROXY=a.b; agent \"\$PLULOCITY_AGENTS_DIR\" old; installed; $good echo x > \"\$PLULOCITY_FAILED_FILE\"; _PLUTAINER_STARTED_OVER=0; trap '[[ ! -e \"\$PLULOCITY_FAILED_FILE\" && ! -e \"\$PLULOCITY_GOOD_DIR\" ]] || echo LEFT BEHIND' EXIT"  "$refuses"
run "the first agent, and it cannot work"   "*agent cannot work in it: too new | $as_ever"  "$proxy"  "$refuses"
run "going back does not help"              "*agent cannot work in it: too new | $as_ever"  "$proxy $good cod_plulocity_sum \"\$PLULOCITY_AGENTS_DIR\" > \"\$PLULOCITY_FAILED_FILE\""  "$refuses"

# What comes before the game. hands TIMES RC: the proxy hands an agent over at that try, and before that receive-agent.py ends with RC
receive='hold_indefinitely() { echo "HOLD $1"; exit 78; }; tries=0
hands() { local at=$1 rc=$2; eval "python3() { tries=\$((tries + 1)); (( tries == $at )) || return $rc; agent \"\$PLULOCITY_AGENTS_DIR\" new; }"; }
export PLULOCITY_PROXY=a.b PLULOCITY_AGENT_PORT=28970; hands 1 1;'
steps='cod_receive_plulocity_agent; cod_sync_plulocity_agent;'
held='*HOLD \[ERROR\]*'
run "without Plulocity: nothing is asked"   "$as_ever"  "$receive unset PLULOCITY_PROXY PLULOCITY_AGENT_PORT; $steps"  'exit 3'
run "a port, and an empty line"             "${held}PLULOCITY_PROXY is empty*\[78\]"  "$receive PLULOCITY_PROXY=; $steps"  'echo RUNS'
run "an agent from the proxy"               "*Plulocity agent new: runtime/*$as_ever"  "$receive $steps"  'exit 3'
run "the proxy is away, but was here"       "*using the one from an earlier start*Plulocity agent new: runtime/*$as_ever"  "$proxy $receive hands 0 1; $steps"  'exit 3'
run "none yet, as the port is taken"        "*Trying again in 30 seconds. | sleep 30 | *Trying again in 30 seconds. | sleep 30 | *Plulocity agent new: runtime/*$as_ever"  "$receive hands 3 2; $steps"  'exit 3'
run "a line that is cut short"              "${held}cut short*\[78\]"  "$proxy $receive hands 0 3; $steps"  'echo RUNS'
for port in "''" 0 70000 x; do
  run "no port: $port"                      "${held}is not a port*\[78\]"  "$receive PLULOCITY_AGENT_PORT=$port; $steps"  'echo RUNS'
done
run "a game that has no agent"              "${held}has no agent*\[78\]"  "$receive COD_ENGINE=other; $steps"  'echo RUNS'
run "it cannot be installed"                "${held}Could not install*\[78\]"  "$receive cp() { return 1; }; $steps"  'echo RUNS'
run "a newer one cannot be installed"       "*from an earlier start stays*$as_ever"  "PLULOCITY_PROXY=a.b; agent \"\$PLULOCITY_AGENTS_DIR\" old; installed; $receive cp() { return 1; }; $steps"  'exit 3'
run "the user's own, and nothing is asked"  "*using your own*$as_ever"  "$receive agent \"\$PLUTAINER_RUNTIME_DIR/gamefiles\" own; hands 0 3; $steps"  'exit 3'

broken='real_cod_is_whole_library "$PLUTAINER_RUNTIME_DIR/gamefiles/plulocity-agent.so" && echo WHOLE; cod_is_whole_library() { real_cod_is_whole_library "$@"; };'
run "half a file in the agent's place"      "*is no library*Plulocity agent new: runtime/*$as_ever"  "$receive mkdir -p \"\$PLUTAINER_RUNTIME_DIR/gamefiles\"; head -c 5000 /bin/bash > \"\$PLUTAINER_RUNTIME_DIR/gamefiles/plulocity-agent.so\"; $broken $steps"  'exit 3'
run "the user's own, and all of it"         "WHOLE*using your own*$as_ever"  "$receive mkdir -p \"\$PLUTAINER_RUNTIME_DIR/gamefiles\"; cat /bin/bash > \"\$PLUTAINER_RUNTIME_DIR/gamefiles/plulocity-agent.so\"; $broken $steps"  'exit 3'
# tables TCP TCP6: what the system tells about ports, each a port that something listens on, "no" for nothing, "-" for no such table, or "odd"
tables='tables() { local n=tcp; mkdir -p "$WORK/net"; rm -f "$WORK"/net/*; for is in "$@"; do case "$is" in
    -) ;; odd) echo "Permission denied" > "$WORK/net/$n";; no) echo "  sl  local_address" > "$WORK/net/$n";;
    *) printf "  sl  local_address\n   0: 00000000:%04X 00000000:0000 0A\n" "$is" > "$WORK/net/$n";; esac; n=tcp6; done
  eval "$(declare -f cod_plulocity_port_listens | sed "s#/proc/net/#$WORK/net/#g")"; };'
quick="$tables hold_indefinitely() { echo \"HOLD \$1\"; exit 78; }; cod_nap() { sleep 0.2; }; echo 0 > \"\$WORK/health\";"
left="*has not loaded runtime/gamefiles/plulocity-agent.so*"
run "the game leaves the agent out"         "${left}END THE REST*HOLD*had not loaded runtime/*\[78\]"  "$proxy $quick tables no no"  'exec sleep 60'
run "the same, without IPv6"                "${left}END THE REST*HOLD*\[78\]"  "$proxy $quick tables no -"  'exec sleep 60'
run "the same, and there is a last one"     "${left}END THE REST*Going back to the last one*START OVER 0 \[77\]"  "$proxy $good $quick tables no no"  'exec sleep 60'
run "nor does the last one help"            "${left}END THE REST*HOLD*\[78\]"  "$proxy $good $quick tables no no; cod_plulocity_sum \"\$PLULOCITY_AGENTS_DIR\" > \"\$PLULOCITY_FAILED_FILE\""  'exec sleep 60'
run "the same, with the user's own"         "${left}END THE REST*HOLD*\[78\]"  "PLULOCITY_PROXY=a.b; agent \"\$PLUTAINER_RUNTIME_DIR/gamefiles\" own; $quick tables no no"  'exec sleep 60'
if [[ -r /proc/net/tcp ]]; then  # Linux, where a process shows the environment that it was started with
  run "the same, under another init"        "${left}HOLD*\[78\]"  "$proxy $quick tables no no; cod_can_start_over() { false; }"  'sleep 61 & echo $! > "$WORK/child"; wait'
  ! kill -0 "$(cat "$WORK/child")" 2>/dev/null || { echo "FAIL what the game started is still there"; failed=1; }
fi
for is in "28970 no" "28970 -" "no 28970" "- 28970" "- -" "odd no" "no odd" "odd -"; do
  run "a game that goes on, with ports $is" "$as_ever"  "$proxy $quick tables $is"  'sleep 4; exit 3'
done
run "one that runs, whatever the ports"     "$as_ever"  "$proxy $quick tables no no"  'touch "$PLULOCITY_RESTART.runs"; sleep 4; exit 3'
run "a game that takes long to start"       "$as_ever"  "$proxy $quick tables no no; echo 1 > \"\$WORK/health\""  'sleep 4; exit 3'
if [[ -r /proc/net/tcp ]]; then
  run "an agent that listens"               "$as_ever"  "$proxy PLULOCITY_AGENT_PORT=28973; $quick"  'exec python3 -c "import socket,time; s = socket.create_server((\"\", 28973)); time.sleep(4)"'
fi

# Black Ops, which may hang when it quits. "open" has an archive open, and "shut" closes it, as when it quits
if [[ -r /proc/self/fd ]]; then
  t5='BASE_GAME=t5; cod_game_pid() { cat "$WORK/game"; }; cod_nap() { sleep 0.2; };'
  open='exec 9> "$WORK/iw_00.iwd"; sleep 1;' shut='exec 9>&-;'
  run "a quit that hangs"                   "*was quitting, but hangs. Ending it.*${as_ever/rc=\*/rc=0}"  "$t5"  "$open $shut exec sleep 60"
  run "the same, with the health check off" "*was quitting, but hangs. Ending it.*${as_ever/rc=\*/rc=0}"  "$t5 export PLUTAINER_HEALTHCHECK=false"  "$open $shut exec sleep 60"
  run "the same, asked for by an agent"     "*was quitting, but hangs. Ending it.*Starting again*START OVER 0 \[77\]"  "$proxy PLULOCITY_AGENT_PORT=28970; cod_plulocity_port_listens() { return 0; }; $t5"  "$open $shut touch \"\$PLULOCITY_RESTART\"; exec sleep 60"
  run "the same, with a new agent"          "*was quitting, but hangs. Ending it.*The game ended (rc=0)*Trying it again (1 of 4)*"  "$proxy $good cod_plulocity_port_listens() { return 0; }; $t5"  "$open $shut exec sleep 60"
  # Real pauses, as the time between two looks is what matters here
  run "told to quit as it starts"           "*was quitting, but hangs. Ending it.*${as_ever/rc=\*/rc=0}"  "$t5 cod_nap() { real_cod_nap \"\$1\"; };"  "exec 9> \"\$WORK/iw_00.iwd\"; sleep 0.8; $shut exec sleep 60"
  run "a quit that ends"                  "${as_ever/rc=\*/rc=0}"  "$t5"  "$open $shut exit 0"
  run "silent, with its archives open"      "$as_ever"  "$t5"  "$open sleep 3; exit 3"
  run "silent, and never had any open"      "$as_ever"  "$t5"  'sleep 4; exit 3'
  run "none open, but it answers"           "$as_ever"  "$t5 echo 0 > \"\$WORK/health\""  "$open $shut sleep 3; exit 3"
  run "none open for a moment"              "$as_ever"  "$t5"  "$open $shut sleep 0.3; $open sleep 2; exit 3"
  run "another game that does the same"     "$as_ever"  "$t5 BASE_GAME=t6"  "$open $shut sleep 3; exit 3"
fi

"$real" 1.5  # as long as the watcher sleeps at a time
while read -r pid; do
  ! kill -0 "$pid" 2>/dev/null || { echo "FAIL a sleep stayed behind"; failed=1; break; }
done < "$WORK/sleeps"
(( ! failed )) && echo PASS
exit "$failed"

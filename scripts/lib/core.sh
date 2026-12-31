#!/bin/bash
#
# Shared core library: volume paths, family detection, process lifecycle.
# Sourced by entrypoint scripts, healthcheck, and rcon-cli.
#
# There are three families, and they are *platforms* rather than engines:
#
#   cod     Quake-derived servers Plutainer installs and runs itself
#           (Plutonium, IW4x, Ezz BOIII, CoD4x, and the original CoD1,
#           United Offensive and CoD2 servers). You supply the game files.
#   steam   Servers SteamCMD installs (7DTD, CS2, L4D2, HL2:DM). You supply
#           nothing.
#   nebula  Dyson Sphere Program under Wine with the Nebula multiplayer mod.
#           You supply the owned game files; Plutainer installs the mod stack.
#
# Engine variation lives *below* the family, as a field in that family's game
# table, because it does not change how Plutainer treats the server: a
# Plutonium T6 and a CoD4x server differ far less from each other than either
# does from a SteamCMD install.
#
# Each family owns one file, one entry script, and one game table:
#   lib/fs.sh     symlink/mirroring helpers, shared by all families
#   lib/cod.sh    the cod family
#   lib/steam.sh  the steam family
#   lib/nebula.sh the nebula family
#
# Volume layout (v2):
#   /home/plutainer/app/
#     configs/                         # User-facing config files (flat).
#                                      # Real files unless PLUTAINER_USE_RAW_CONFIGS=true.
#     logs/                            # Stable symlinks to active *.log files
#                                      # (maintained by log-watcher.sh).
#     runtime/
#       gamefiles/                     # Symlinks into host /home/plutainer/gamefiles
#                                      # plus writable game state.  [CoD families]
#       plutonium/                     # Plutonium binaries + storage state.
#       steam/<game>/                  # SteamCMD-managed install.   [Steam family]
#       gamedata/<game>/               # Worlds, saves, mods — never
#                                      # touched by SteamCMD.        [Steam family]
#       nebula/<game>/                 # Writable DSP + BepInEx overlay.
#     .plutainer-version               # Layout marker (contains "3").
#

# Volume layout version, written to app/.plutainer-version and shown beside the
# logo as the major version: the two move together. 3 adds app/scripts,
# app/usermaps and app/mods (adopt_user_dir). The last v2 build (:v2-final)
# accepts a 3 marker and runs the volume through the links, so rolling back
# still works; v2 builds older than that refuse it.
PLUTAINER_VOLUME_VERSION=3
PLUTAINER_APP_DIR="/home/plutainer/app"
PLUTAINER_CONFIGS_DIR="$PLUTAINER_APP_DIR/configs"
PLUTAINER_RUNTIME_DIR="$PLUTAINER_APP_DIR/runtime"
PLUTAINER_GAMEFILES_DIR="$PLUTAINER_RUNTIME_DIR/gamefiles"
PLUTAINER_PLUTONIUM_DIR="$PLUTAINER_RUNTIME_DIR/plutonium"
PLUTAINER_SOURCE_DIR="/home/plutainer/gamefiles"

# SteamCMD family. The install and the persistent data are kept apart on
# purpose: SteamCMD owns everything under steam/ and may delete or replace any
# of it on an update, so nothing the user cares about is allowed to live there.
PLUTAINER_STEAM_DIR="$PLUTAINER_RUNTIME_DIR/steam"
PLUTAINER_GAMEDATA_DIR="$PLUTAINER_RUNTIME_DIR/gamedata"
PLUTAINER_NEBULA_DIR="$PLUTAINER_RUNTIME_DIR/nebula"

# Where hold_indefinitely leaves its reason for healthcheck.sh. Under /tmp, so
# it is the container's own and never the volume's; entrypoint.sh deletes it
# first thing, because `docker restart` keeps the container's /tmp.
PLUTAINER_HOLD_FILE="/tmp/plutainer-hold"
# Created by the first passing health check; see Step 5 of healthcheck.sh.
PLUTAINER_HEALTHY_ONCE_FILE="/tmp/plutainer-healthy-once"

# Halt without exiting. Container stays in the "running" state, docker
# restart policies won't fire a loop, healthchecks mark it unhealthy with the
# reason below — user fixes config and starts it again.
hold_indefinitely() {
  local msg="${1:-Refusing to start.}"
  echo "-------------------------------------------------" >&2
  echo "$msg" >&2
  echo "[INFO] Holding container running (sleep infinity) to prevent a restart loop." >&2
  echo "[INFO] Fix the issue, then:" >&2
  echo "[INFO]   changed the compose file or .env?  docker compose up -d" >&2
  echo "[INFO]   changed files in the volume?       docker restart <container>" >&2
  # `docker restart` does not re-read a compose file, so it cannot pick up an
  # environment fix; `up -d` recreates the container when the config changed.
  printf '%s\n' "$msg" > "$PLUTAINER_HOLD_FILE" 2>/dev/null || true
  exec sleep infinity
}

# --- Boolean settings ---------------------------------------------------------
#
# Every on/off variable, with its default. Accepted values are true/false,
# 1/0, yes/no and on/off in any case; empty means the default, since an unfilled
# ${VAR} in a compose file arrives as an empty string.
#
# An unrecognised value also means the default. That is what every flag did
# before this helper existed (each compared against one exact string, so
# anything else fell through to the default branch), and an auto-updated
# container must keep running exactly as it did. plutainer_warn_settings says
# so at startup instead.
declare -A PLUTAINER_FLAG_DEFAULTS=(
  [PLUTAINER_AUTO_UPDATE]=true
  [PLUTAINER_HEALTHCHECK]=true
  [PLUTAINER_SKIP_SEED]=false
  [PLUTAINER_MAP_ROTATE]=true
  [PLUTAINER_USE_RAW_CONFIGS]=false
  [PLUTAINER_RCON_WHITELIST_GATEWAY]=true
  [PLUTAINER_LOG_SYMLINKS]=true
  [PLUTAINER_LOG_ROTATE]=true
  [PLUTAINER_STEAM_VALIDATE]=false
  [PLUTAINER_NEBULA_NEW_GAME]=false
  [PLUTAINER_GAME_BETA]=false
)

# Prints "true", "false", or nothing for an unrecognised value.
plutainer_flag_value() {
  case "${1,,}" in
    true|1|yes|on)  echo true ;;
    false|0|no|off) echo false ;;
  esac
}

# Succeeds when the flag is on. Never holds: healthcheck.sh and the
# backgrounded log-watcher.sh call this too.
# Args: <VARIABLE_NAME> [default, else the table's]
plutainer_flag() {
  local name="$1" default="${2:-${PLUTAINER_FLAG_DEFAULTS[$1]:-false}}" v
  v="$(plutainer_flag_value "${!name:-}")"
  [[ "${v:-$default}" == true ]]
}

# Every variable this image reads. A set PLUTAINER_* outside this list is
# almost always a typo, and a typo is otherwise silently ignored.
PLUTAINER_KNOWN_VARS=(
  PLUTAINER_GAME PLUTAINER_CONFIG_FILE PLUTAINER_PORT PLUTAINER_QUERY_PORT
  PLUTAINER_MOD PLUTAINER_SERVER_NAME PLUTAINER_EXTRA_ARGS PLUTAINER_RCON_PASSWORD
  PLUTAINER_RCON_WHITELIST PLUTAINER_MAX_CLIENTS PLUTAINER_START_MAP
  PLUTAINER_LOG_KEEP PLUTAINER_LOG_MAX_SIZE PLUTAINER_LOG_POLL_INTERVAL
  PLUTAINER_LOG_PRUNE_DIRS PLUTAINER_DEDICATED PLUTAINER_IW4MADMIN_SCRIPTS
  PLUTAINER_COD4X_AUTHORIZE_MODE PLUTAINER_COD4X_AUTH_TOKEN
  PLUTAINER_STEAM_APP_ID PLUTAINER_STEAM_ATTEMPTS PLUTAINER_STEAM_BETA
  PLUTAINER_STEAM_BETA_PASSWORD PLUTAINER_STEAM_GSLT
  PLUTAINER_CS2_GSLT PLUTAINER_CS2_GAME_ALIAS PLUTAINER_CS2_LAN
  PLUTAINER_SANDSTORM_MODE
  PLUTAINER_NEBULA_VERSION PLUTAINER_NEBULA_MODS PLUTAINER_NEBULA_SAVE
  PLUTAINER_NEBULA_UPS PLUTAINER_NEBULA_AUTO_PAUSE
  PLUTAINER_NEBULA_SERVER_PASSWORD PLUTAINER_NEBULA_REMOTE_PASSWORD
  "${!PLUTAINER_FLAG_DEFAULTS[@]}"
)

# Startup warnings for settings that would otherwise be silently ignored.
# Warns, never holds (see the note on the flag table).
plutainer_warn_settings() {
  local name v known suggestion
  for name in "${!PLUTAINER_FLAG_DEFAULTS[@]}"; do
    [[ "$name" == PLUTAINER_GAME_BETA ]] && continue   # holds on its own
    v="${!name:-}"
    [[ -n "$v" && -z "$(plutainer_flag_value "$v")" ]] || continue
    echo "[WARN] ${name}='${v}' is not true or false; using the default (${PLUTAINER_FLAG_DEFAULTS[$name]})." >&2
    echo "       Accepted: true/false, 1/0, yes/no, on/off." >&2
  done

  while read -r name; do
    for known in "${PLUTAINER_KNOWN_VARS[@]}"; do
      [[ "$name" == "$known" ]] && continue 2
    done
    suggestion="$(plutainer_closest_var "$name")"
    echo "[WARN] ${name} is set but Plutainer does not read it${suggestion:+; did you mean ${suggestion}?}" >&2
  done < <(compgen -e | grep '^PLUTAINER_' || true)
}

# The known variable nearest to a misspelt one: same name with underscores
# ignored, else the smallest edit distance under a third of its length.
plutainer_closest_var() {
  NAME="$1" KNOWN="${PLUTAINER_KNOWN_VARS[*]}" python3 - <<'PY'
import os
name, known = os.environ["NAME"], os.environ["KNOWN"].split()
def dist(a, b):
    prev = list(range(len(b) + 1))
    for i, ca in enumerate(a, 1):
        cur = [i]
        for j, cb in enumerate(b, 1):
            cur.append(min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (ca != cb)))
        prev = cur
    return prev[-1]
squash = lambda s: s.replace("_", "")
for k in known:
    if squash(k) == squash(name):
        print(k); raise SystemExit
best = min(known, key=lambda k: dist(k, name))
if dist(best, name) <= max(2, len(name) // 3):
    print(best)
PY
}

# --- Secrets in output --------------------------------------------------------
#
# Users are asked to post `docker logs` when they need help, so nothing that
# prints a command line may print a credential. Masking is by value, which also
# covers a secret passed through PLUTAINER_EXTRA_ARGS, plus by position for
# arguments whose value comes from a config file rather than the environment.
PLUTAINER_SECRET_VARS=(
  PLUTO_SERVER_KEY PLUTAINER_RCON_PASSWORD PLUTAINER_COD4X_AUTH_TOKEN
  PLUTAINER_STEAM_GSLT PLUTAINER_CS2_GSLT PLUTAINER_STEAM_BETA_PASSWORD
  PLUTAINER_NEBULA_SERVER_PASSWORD PLUTAINER_NEBULA_REMOTE_PASSWORD
  PLULOCITY_PROXY
)

# Print "[INFO] Command: ..." for a command array with every secret masked.
# Args: the command and its arguments.
plutainer_print_command() {
  local -a shown=()
  local arg name secret redact_next=false
  for arg in "$@"; do
    if [[ "$redact_next" == true ]]; then
      shown+=( "<redacted>" ); redact_next=false; continue
    fi
    for name in "${PLUTAINER_SECRET_VARS[@]}"; do
      secret="${!name:-}"
      [[ -n "$secret" ]] || continue
      if [[ "$arg" == "$secret" ]]; then
        arg="<redacted>"
      elif (( ${#secret} >= 4 )); then
        # Inside a longer argument (-Token=..., "pw"). Short values are only
        # masked whole, or a one-letter password would blank every argument.
        arg="${arg//"$secret"/<redacted>}"
      fi
    done
    case "$arg" in
      -GSLTToken=*) arg="-GSLTToken=<redacted>" ;;
      +sv_setsteamaccount|+rcon_password|+rconPassword|+sv_password|-password) redact_next=true ;;
    esac
    shown+=( "$arg" )
  done
  echo "[INFO] Command: ${shown[*]}"
}

# --- Version ------------------------------------------------------------------
#
# Written by the Dockerfile in its last layer from build args CI passes.
plutainer_version_line() {
  local f="/home/plutainer/.plutainer/VERSION" version="dev" revision="unknown"
  if [[ -r "$f" ]]; then
    version="$(sed -n 1p "$f")"
    revision="$(sed -n 2p "$f")"
  fi
  echo "Plutainer ${version:-dev} (${revision:0:7}, $(uname -m))"
}

# Run the game binary in the foreground, then sleep 30s before letting the
# container exit.
# Restart policies (e.g. `restart: unless-stopped`) react to container exit
# but docker compose has no native min-delay knob — the in-script sleep is
# how we throttle real crashes to one restart per ~30s.
#
# The image's STOPSIGNAL is SIGKILL, so `docker stop` never reaches this
# function: docker kills the container outright and the CoD engines lose
# nothing by it. A game that DOES have state to flush on shutdown uses
# launch_game_graceful below instead, and asks for SIGTERM in its compose file.
# Args: command + its arguments (e.g. wine ...).
launch_game() {
  set +e
  "$@"
  local rc=$?
  set -e

  if declare -F plutainer_game_ended >/dev/null 2>&1; then
    plutainer_game_ended "$rc"
  fi
  echo "[INFO] Game process exited (rc=$rc)." >&2
  echo "[INFO] Sleeping 30s before container exit to throttle restart." >&2
  sleep 30
  exit "$rc"
}

# Ends all that runs in the container but the script itself and whoever calls
# this. Whoever came in by `docker exec` has no ancestor in here, and stays. Only
# for when the first process is our own init: otherwise that would go as well, and
# processes of others.
plutainer_end_the_rest() {
  local attempt pid parent stat left
  [[ "$PPID" == 1 && "$(cat /proc/1/comm 2>/dev/null)" == catatonit ]] || return 0
  disown -a  # or the shell reports each that is its own
  for attempt in 1 2 3 4 5 6 7 8 9 10; do
    left=""
    for stat in /proc/[0-9]*/stat; do
      pid="${stat#/proc/}"; pid="${pid%/stat}"
      [[ "$pid" == 1 || "$pid" == "$$" || "$pid" == "$BASHPID" ]] && continue
      parent="$pid"
      while (( parent > 1 )); do
        parent="$(sed -n 's/^PPid:[[:space:]]*//p' "/proc/$parent/status" 2>/dev/null || true)"
        parent="${parent:-0}"
      done
      (( parent == 1 )) && ! grep -q '^State:[[:space:]]*Z' "/proc/$pid/status" 2>/dev/null || continue
      kill -KILL "$pid" 2>/dev/null && left+=" $pid"
    done
    [[ -n "$left" ]] || return 0
    sleep 0.2
  done
  echo "[WARN] Still running from before:$left" >&2
}

# Runs everything from the entrypoint on again, in the same container, so that it
# does not take a restart policy. With the environment the container was made
# with, as the scripts have changed theirs. The game is not updated: whoever asks
# for this wants the same one.
# Args: how many times in a row the game has ended early.
plutainer_start_over() {
  local -a environment=()
  plutainer_end_the_rest
  mapfile -d '' -t environment < /proc/1/environ 2>/dev/null || true
  cd "$PLUTAINER_ROOT"
  if (( ${#environment[@]} )); then
    exec env -i "${environment[@]}" _PLUTAINER_STARTED_OVER="${1:-0}" ./entrypoint.sh
  fi
  _PLUTAINER_STARTED_OVER="${1:-0}" exec ./entrypoint.sh
}

# As launch_game, but forwards SIGTERM to the game so it can shut down cleanly.
#
# The image stops with SIGTERM under catatonit (see the Dockerfile). launch_game
# sets no trap, so SIGTERM simply ends the script and the container with it:
# the Call of Duty servers have nothing to save. This wrapper is for the games
# that do: it backgrounds the child, traps TERM/INT, forwards the signal and
# waits for the save.
#
# The hang case needs no code: docker sends SIGKILL itself once
# stop_grace_period expires, so a game that ignores SIGTERM cannot wedge a stop.
#
# Args: command + its arguments.
launch_game_graceful() {
  launch_game_graceful_signal TERM "$@"
}

# Graceful wrapper with an explicit signal for the child. Most native servers
# want SIGTERM; Wine-hosted Nebula documents Ctrl+C/SIGINT as its save-and-exit
# path, while the container still receives the compose service's SIGTERM.
# Args: <child-signal> <command> [arguments...]
launch_game_graceful_signal() {
  local child_signal="$1"
  shift
  set +e
  "$@" &
  local game_pid=$!
  local rc=0
  local stopping=false
  local stop_guard_pid=""

  # `wait` is interrupted by a trapped signal even while the child lives, so the
  # loop below re-enters it until the child has actually gone.
  # shellcheck disable=SC2317
  _forward_stop() {
    stopping=true
    trap - TERM INT
    if declare -F plutainer_graceful_stop_prepare >/dev/null 2>&1; then
      plutainer_graceful_stop_prepare
    fi
    echo "[INFO] Stop requested — forwarding SIG${child_signal} to ${GAME_NAME} (pid ${game_pid})."
    kill "-${child_signal}" "$game_pid" 2>/dev/null || true
    if declare -F plutainer_graceful_stop_finish >/dev/null 2>&1; then
      plutainer_graceful_stop_finish "$game_pid" &
      stop_guard_pid=$!
    fi
  }
  trap _forward_stop TERM INT

  while true; do
    wait "$game_pid"
    rc=$?
    kill -0 "$game_pid" 2>/dev/null || break
  done

  trap - TERM INT
  if [[ -n "$stop_guard_pid" ]]; then
    kill "$stop_guard_pid" 2>/dev/null || true
    wait "$stop_guard_pid" 2>/dev/null || true
  fi
  set -e

  if [[ "$stopping" == "true" ]]; then
    echo "[INFO] ${GAME_NAME} shut down cleanly."
    exit 0
  fi

  echo "[INFO] Game process exited (rc=$rc)." >&2
  echo "[INFO] Sleeping 30s before container exit to throttle restart." >&2
  sleep 30
  exit "$rc"
}

# Derive the game family from PLUTAINER_GAME.
# Returns 1 if unknown.
# Nothing is hardcoded here: each family owns its own game list, so adding a
# game is a one-file change that never has to be mirrored into the core.
derive_family() {
  cod_is_known_game   "$1" && { echo "cod";   return 0; }
  steam_is_known_game "$1" && { echo "steam"; return 0; }
  nebula_is_known_game "$1" && { echo "nebula"; return 0; }
  return 1
}

# --- Hooks ------------------------------------------------------------------
#
# Each family runs one entry script driven by a game table, and expresses
# per-game behaviour as functions named <family>_<hook>_<suffix>. Suffixes are
# tried most-specific first, so a game inherits its engine's behaviour and
# overrides only what genuinely differs:
#
#   cod_stage_t6zm   ->  cod_stage_t6
#   steam_seed_cs2   ->  steam_seed_srcds
#
# Run <family>_<hook>_<suffix> for the first suffix that exists; return 1 if
# none do.
plutainer_hook() {
  local family="$1" hook="$2"
  shift 2
  local suffix fn
  for suffix in "$@"; do
    [[ -n "$suffix" ]] || continue
    fn="${family}_${hook}_${suffix}"
    if declare -F "$fn" >/dev/null 2>&1; then
      "$fn"
      return 0
    fi
  done

  # Say so. Callers run under `set -e`, so a bare non-zero return here would
  # kill the entry script with no output at all — which is exactly how a
  # mis-passed suffix list once looked like a silent crash.
  echo "[WARN] No ${family}_${hook}_* hook for: $*" >&2
  return 1
}

# For a step most games do not need. No hook is a silent success, where
# plutainer_hook would warn on every healthy start.
#
# A hook that fails is reported and then ignored, exactly as the `|| true` this
# replaces ignored it, minus the silence. It is deliberately still called from
# an `||` list: that is what keeps `set -e` off inside the hook, as it always
# has been, so a command inside one that returns non-zero cannot start killing a
# server that ran fine before. A hook that must stop the start holds itself.
plutainer_hook_optional() {
  plutainer_hook_exists "$@" || return 0
  local rc=0
  plutainer_hook "$@" || rc=$?
  if (( rc != 0 )); then
    echo "[WARN] The ${2} step for ${GAME_NAME} returned ${rc}; carrying on. Output above may say why." >&2
  fi
  return 0
}

plutainer_hook_exists() {
  local family="$1" hook="$2"
  shift 2
  local suffix
  for suffix in "$@"; do
    [[ -n "$suffix" ]] || continue
    declare -F "${family}_${hook}_${suffix}" >/dev/null 2>&1 && return 0
  done
  return 1
}

# Fail loudly at startup for a hook nobody implemented, instead of silently
# doing nothing at the point it was needed. Hook names are strings, so a typo is
# otherwise invisible until someone notices a server ignoring its config — which
# is exactly how the CS2 depot-config bug hid.
# Args: <family> <comma-separated suffixes> <required hook>...
plutainer_require_hooks() {
  local family="$1" suffixes="$2"
  shift 2
  local -a candidates
  IFS=',' read -ra candidates <<< "$suffixes"

  local hook
  local -a missing=()
  for hook in "$@"; do
    plutainer_hook_exists "$family" "$hook" "${candidates[@]}" || missing+=("$hook")
  done

  [[ ${#missing[@]} -eq 0 ]] && return 0

  echo "[ERROR] ${GAME_NAME}: nothing implements hook(s): ${missing[*]}" >&2
  echo "  Looked for ${family}_<hook>_<suffix> with suffix in: ${suffixes}" >&2
  echo "  This is a bug in Plutainer, not a problem with your configuration." >&2
  return 1
}

# --- Beta channels ----------------------------------------------------------
#
# PLUTAINER_GAME_BETA=true asks for the game client's pre-release builds (the
# game's, not Plutainer's). Only clients that publish such a channel honour it.
# Everywhere else it refuses to start: running stable while the user believes
# they are testing a beta would send them reporting the wrong build's bugs
# upstream.
plutainer_beta_requested() {
  [[ -z "${PLUTAINER_GAME_BETA:-}" ]] && return 1
  case "$(plutainer_flag_value "$PLUTAINER_GAME_BETA")" in
    true)  return 0 ;;
    false) return 1 ;;
    *) hold_indefinitely "PLUTAINER_GAME_BETA must be true or false, not '${PLUTAINER_GAME_BETA}'." ;;
  esac
}

# With updates off nothing is fetched, so the channel cannot change either: a
# volume holding a stable build keeps running it. Say so, rather than leave the
# "channel: beta" line to claim otherwise.
plutainer_warn_beta_skipped() {
  plutainer_beta_requested || return 0
  echo "[WARN] PLUTAINER_GAME_BETA=true has no effect while PLUTAINER_AUTO_UPDATE=false: the build already in the volume is used, whichever channel it came from." >&2
}

# Args: <what to do instead>
plutainer_refuse_beta() {
  plutainer_beta_requested || return 0
  hold_indefinitely "PLUTAINER_GAME_BETA=true, but ${GAME_NAME} has no beta channel for Plutainer to select.
  $1"
}

# A tag that used to work is not the same as one that never did, and the
# difference is the whole message: "unknown" sends someone hunting for a typo.
# Returns 0 when it recognised and explained the tag.
plutainer_explain_retired_game() {
  case "$1" in
    t7x)
      echo "[ERROR] 't7x' is no longer supported. Black Ops III is served by" >&2
      echo "        Ezz BOIII now: set PLUTAINER_GAME=boiii." >&2
      echo "        Nothing else changes — same gamefiles mount, same" >&2
      echo "        app/configs/, same zone/ config directory." >&2
      return 0
      ;;
  esac
  return 1
}

# Populate GAME_TYPE, GAME_NAME, BASE_GAME, CONFIG_FILE, CUSTOM_PORT from
# PLUTAINER_*.
detect_game_type() {
  if [[ -z "${PLUTAINER_GAME:-}" ]]; then
    echo "[ERROR] No game specified. Set PLUTAINER_GAME (e.g. t6zm, iw4x, boiii)." >&2
    return 1
  fi

  GAME_NAME="${PLUTAINER_GAME}"
  GAME_TYPE="$(derive_family "$GAME_NAME")" || {
    plutainer_explain_retired_game "$GAME_NAME" ||
      echo "[ERROR] Unknown PLUTAINER_GAME value: '${GAME_NAME}'." >&2
    return 1
  }

  # Cleared first so a value can never leak in from a previous resolve — these
  # are globals, and healthcheck/rcon-cli resolve more than one thing per run.
  BASE_GAME=""
  COD_ENGINE=""
  STEAM_ENGINE=""
  NEBULA_ENGINE=""
  ENGINE_CONFIG_DIR=""
  MOD_CONFIG_DIR=""

  case "$GAME_TYPE" in
    cod)   cod_resolve_game   || return 1 ;;
    steam) steam_resolve_game || return 1 ;;
    nebula) nebula_resolve_game || return 1 ;;
  esac

  # Resolved here, once, so the entry script, healthcheck.sh and rcon-cli cannot
  # disagree about which file the server runs. The SteamCMD and Nebula tables
  # apply their own defaults further down; the cod table's is applied here.
  CONFIG_FILE="${PLUTAINER_CONFIG_FILE:-}"
  CONFIG_FILE_DEFAULTED=false
  if [[ -z "$CONFIG_FILE" && "$GAME_TYPE" == cod && -n "${COD_DEFAULT_CONFIG:-}" ]]; then
    CONFIG_FILE="$COD_DEFAULT_CONFIG"
    CONFIG_FILE_DEFAULTED=true
  fi
  CUSTOM_PORT="${PLUTAINER_PORT:-}"
}

# Set DEFAULT_PORT based on BASE_GAME (or the arg). SteamCMD games carry their
# port in the family table rather than here.
# Every family keeps its default port in its own table, so this is a lookup
# through whichever table is active rather than a second copy of the data.
resolve_default_port() {
  case "${GAME_TYPE}" in
    cod)   DEFAULT_PORT="$COD_DEFAULT_PORT" ;;
    steam) DEFAULT_PORT="$STEAM_DEFAULT_PORT" ;;
    nebula) DEFAULT_PORT="$NEBULA_DEFAULT_PORT" ;;
    *)
      echo "[ERROR] Could not determine default port for '${GAME_NAME}'." >&2
      return 1
      ;;
  esac
}

# The port this server actually uses. Resolved in one place so the entry script,
# the health check and rcon-cli cannot disagree about it.
resolve_active_port() {
  if [[ -n "${CUSTOM_PORT:-}" ]]; then
    if [[ ! "$CUSTOM_PORT" =~ ^[0-9]+$ ]] || (( CUSTOM_PORT < 1 || CUSTOM_PORT > 65535 )); then
      echo "[ERROR] PLUTAINER_PORT must be a port number between 1 and 65535, got '${CUSTOM_PORT}'." >&2
      return 1
    fi
    ACTIVE_PORT="$CUSTOM_PORT"
  else
    resolve_default_port || return 1
    ACTIVE_PORT="$DEFAULT_PORT"
  fi
}

# The port the server answers its unauthenticated status query on. For almost
# every game that is the game port itself. Some engines listen for queries on a
# port of their own (Insurgency: Sandstorm answers A2S on its -QueryPort and
# nothing on the game port), and the family table says so by giving a default
# query port; only those games honour PLUTAINER_QUERY_PORT. Resolved here for
# the same reason ACTIVE_PORT is: one answer for the entry script and the health
# check.
resolve_query_port() {
  resolve_active_port || return 1
  QUERY_PORT="$ACTIVE_PORT"

  local default=""
  [[ "${GAME_TYPE}" == "steam" ]] && default="${STEAM_DEFAULT_QUERY_PORT:-}"
  [[ -n "$default" ]] || return 0

  QUERY_PORT="${PLUTAINER_QUERY_PORT:-$default}"
  if [[ ! "$QUERY_PORT" =~ ^[0-9]+$ ]] || (( QUERY_PORT < 1 || QUERY_PORT > 65535 )); then
    echo "[ERROR] PLUTAINER_QUERY_PORT must be a port number between 1 and 65535, got '${QUERY_PORT}'." >&2
    return 1
  fi
}

# Resolve CONFIG_PATH (and the surrounding CONFIG_SOT_DIR/ALT_CONFIG_DIR) for
# whichever family is active. This is the entry point healthcheck.sh and
# rcon-cli use; entry scripts call the family functions directly.
resolve_config_path() {
  case "${GAME_TYPE}" in
    cod)   cod_resolve_config_path ;;
    steam) steam_resolve_config_path ;;
    nebula) nebula_resolve_config_path ;;
  esac
}

# Addresses worth trying when talking to our own server, in order.
#
# Loopback is right for everything except Source dedicated servers, which bind
# their query and RCON sockets to the container's interface address and simply
# do not answer on 127.0.0.1 — measured on HL2:DM: identical A2S query, timeout
# on loopback, full reply on the container IP, with the server perfectly
# healthy throughout. Rather than encode which engines behave which way, try
# loopback first (cheap, and correct for every other family) and fall back.
# `ip` rather than `hostname -i`: iproute2 is already a dependency here (the T5/T6
# gateway detection uses it) whereas Arch's `hostname` comes from inetutils,
# which this image does not install.
plutainer_query_hosts() {
  local -a hosts=("127.0.0.1")
  local addr
  while read -r addr; do
    [[ -n "$addr" && "$addr" != "127.0.0.1" ]] && hosts+=("$addr")
  done < <(ip -4 -o addr show scope global 2>/dev/null | awk '{split($4, a, "/"); print a[1]}')
  echo "${hosts[@]}"
}

# Resolve how rcon-cli should talk to this server, setting:
#
#   ADMIN_PROTOCOL   quake3 | source-rcon | telnet | none
#   ADMIN_PORT       TCP or UDP port, per protocol
#   ADMIN_PASSWORD   credential, possibly empty
#   ADMIN_HOSTS      addresses to try, in order (see plutainer_query_hosts)
#
# "none" is a legitimate answer — a game with no remote console at all — and
# rcon-cli says so rather than failing obscurely. Returns non-zero only if the
# game itself could not be resolved.
resolve_admin_endpoint() {
  ADMIN_PROTOCOL="none"
  ADMIN_PORT=""
  ADMIN_PASSWORD=""
  ADMIN_HOSTS="$(plutainer_query_hosts)"

  case "${GAME_TYPE}" in
    cod)   cod_resolve_admin_endpoint ;;
    steam) steam_resolve_admin_endpoint ;;
    nebula) nebula_resolve_admin_endpoint ;;
  esac
}
# Scan environment for v1-era legacy env var names. Populates
# LEGACY_ENVS_FOUND with each name that is set+non-empty. Returns 0 if none
# found (clean v2 env), 1 if any are present. Caller is responsible for
# printing the unified refusal block.
detect_legacy_env_vars() {
  LEGACY_ENVS_FOUND=()
  local v
  local legacy_names=(
    PLUTO_GAME PLUTO_CONFIG_FILE PLUTO_PORT PLUTO_HEALTHCHECK
    PLUTO_SKIP_SEED PLUTO_AUTO_UPDATE PLUTO_MOD PLUTO_SERVER_NAME PLUTO_EXTRA_ARGS
    IW4X_GAME IW4X_CONFIG_FILE IW4X_PORT IW4X_HEALTHCHECK
    IW4X_AUTO_UPDATE IW4X_MOD IW4X_SERVER_NAME IW4X_EXTRA_ARGS
    ALTER_GAME ALTER_CONFIG_FILE ALTER_PORT ALTER_HEALTHCHECK
    ALTER_SKIP_SEED ALTER_AUTO_UPDATE ALTER_MOD ALTER_SERVER_NAME ALTER_EXTRA_ARGS
  )
  for v in "${legacy_names[@]}"; do
    if [[ -n "${!v:-}" ]]; then
      LEGACY_ENVS_FOUND+=("$v")
    fi
  done
  [[ ${#LEGACY_ENVS_FOUND[@]} -eq 0 ]]
}

# Check the mounted app/ volume's layout state.
# Outcomes (silent on v1 detection — the unified refusal block is printed by
# entrypoint.sh via print_v1_migration_block):
#   - Marker present + matches PLUTAINER_VOLUME_VERSION: ensure expected dirs
#     exist, return 0.
#   - Marker present but version mismatch (e.g. future v3 marker under v2
#     image): print specific error, return 1.
#   - Marker absent + v1 layout dirs present: set V1_VOLUME_DETECTED=true,
#     return 1. No print.
#   - Marker absent + no v1 dirs: fresh volume — initialise as v2, return 0.
#   - Volume not writable by the container (either marker case): explain the
#     ownership fix, return 1.
check_volume_version() {
  V1_VOLUME_DETECTED=false
  VOLUME_CHECK_REASON=""
  local marker="$PLUTAINER_APP_DIR/.plutainer-version"

  if [[ -f "$marker" ]]; then
    local v
    v="$(cat "$marker" 2>/dev/null || echo "")"
    # A v2 volume upgrades in place: the layout change itself (user files into
    # app/) is adopt_user_dir's, on every start, so all that happens here is the
    # marker. :v2-final accepts 3, so this does not strand a rollback.
    if [[ "$v" == 2 ]]; then
      ensure_volume_dirs || return 1
      if ! { echo "$PLUTAINER_VOLUME_VERSION" > "$marker"; } 2>/dev/null; then
        explain_unwritable_volume
        return 1
      fi
      echo "[INFO] Upgraded volume layout 2 -> $PLUTAINER_VOLUME_VERSION. To roll back, use ghcr.io/ayymoss/plutainer:v2-final." >&2
      return 0
    fi
    if [[ "$v" != "$PLUTAINER_VOLUME_VERSION" ]]; then
      echo "[ERROR] Volume marker reports version '$v'; this image expects '$PLUTAINER_VOLUME_VERSION'." >&2
      VOLUME_CHECK_REASON="This volume is layout version '$v'; this image needs '$PLUTAINER_VOLUME_VERSION'."
      if [[ "$v" =~ ^[0-9]+$ ]] && (( v > PLUTAINER_VOLUME_VERSION )); then
        VOLUME_CHECK_REASON="A newer Plutainer has already upgraded this volume (layout $v); this image needs layout $PLUTAINER_VOLUME_VERSION. Use ghcr.io/ayymoss/plutainer:latest."
        # The last v2 build is frozen and will meet volumes that a newer image
        # has already upgraded, typically after someone pins back to :v2-final.
        echo "[ERROR] A newer Plutainer has already upgraded this volume, and the upgrade is one way." >&2
        echo "[ERROR] Use the image that upgraded it (ghcr.io/ayymoss/plutainer:latest), or restore" >&2
        echo "[ERROR] the volume from a backup taken before the upgrade. Anything the upgrade moved" >&2
        echo "[ERROR] is listed in $PLUTAINER_APP_DIR/.plutainer-moves.log." >&2
      else
        echo "[ERROR] You appear to be running an older image against a newer volume, or vice-versa." >&2
      fi
      return 1
    fi
    ensure_volume_dirs
    return
  fi

  # Marker missing. Distinguish v1 volume vs fresh volume.
  if [[ -d "$PLUTAINER_APP_DIR/plutonium" || -d "$PLUTAINER_APP_DIR/gamefiles" ]]; then
    V1_VOLUME_DETECTED=true
    return 1
  fi

  # Fresh volume — initialise at the current layout.
  ensure_volume_dirs || return 1
  if ! { echo "$PLUTAINER_VOLUME_VERSION" > "$marker"; } 2>/dev/null; then
    explain_unwritable_volume
    return 1
  fi
  echo "[INFO] Initialised fresh layout $PLUTAINER_VOLUME_VERSION volume at $PLUTAINER_APP_DIR"
}

# Create the v2 top-level dirs, or explain why the volume is not writable.
# Callers run check_volume_version as `... || hold`, which suspends `set -e`
# inside it, so a failed mkdir was printed and then ignored, and the volume
# was announced as initialised anyway.
ensure_volume_dirs() {
  if mkdir -p "$PLUTAINER_CONFIGS_DIR" "$PLUTAINER_APP_DIR/logs" "$PLUTAINER_RUNTIME_DIR" 2>/dev/null \
    && [[ -w "$PLUTAINER_CONFIGS_DIR" && -w "$PLUTAINER_RUNTIME_DIR" ]]; then
    return 0
  fi
  explain_unwritable_volume
  return 1
}

explain_unwritable_volume() {
  local owner
  owner="$(stat -c '%u:%g' "$PLUTAINER_APP_DIR" 2>/dev/null || echo unknown)"
  echo "[ERROR] The app volume at $PLUTAINER_APP_DIR is not writable by this container." >&2
  echo "[ERROR] The server runs as uid:gid $(id -u):$(id -g); the mounted directory is owned by $owner." >&2
  echo "[ERROR] Give it to the container's user on the host, then restart:" >&2
  echo "[ERROR]   sudo chown -R $(id -u):$(id -g) <host directory mounted at $PLUTAINER_APP_DIR>" >&2
}

# Combined v1-deployment refusal block. Adapts to what was detected.
# Args: $1=has_legacy_env (true/false), $2=has_v1_volume (true/false).
# Reads LEGACY_ENVS_FOUND[] populated by detect_legacy_env_vars.
print_v1_migration_block() {
  local has_legacy_env="${1:-false}" has_v1_volume="${2:-false}"

  cat >&2 <<'HEADER'
========================================================================
[ERROR] This Plutainer cannot start against a v1 deployment.

Detected on this container:
HEADER

  if [[ "$has_legacy_env" == "true" ]]; then
    echo "  - Legacy env vars set: ${LEGACY_ENVS_FOUND[*]}" >&2
  fi
  if [[ "$has_v1_volume" == "true" ]]; then
    echo "  - v1 volume layout (app/plutonium/ or app/gamefiles/ present, no .plutainer-version marker)" >&2
  fi

  cat >&2 <<'PATHS'

You have two paths. Pick one.

────────────────────────────────────────────────────────────────────────
PATH A — Stay on v1 (frozen, no further updates)

  In your compose file, pin:
    image: ghcr.io/ayymoss/plutainer:v1-final

  Then: docker compose up -d
  Server starts as before. A deprecation banner will appear on every
  start until you migrate.

────────────────────────────────────────────────────────────────────────
PATH B — Migrate (recommended)

  1. docker compose down

  2. Migrate the volume layout (no data is deleted; --dry-run previews):
       docker run --rm \
         -v <YOUR_APP_VOLUME>:/home/plutainer/app \
         --entrypoint /home/plutainer/.plutainer/migrate-v1-to-v2.sh \
         ghcr.io/ayymoss/plutainer:latest

     This brings it to the v2 layout; the server's first start then
     finishes the upgrade to the current one by itself.

     <YOUR_APP_VOLUME> is the host path bound to /home/plutainer/app
     in your compose (e.g. ./t6zm-1).

  3. Rename env vars in your compose (mapping table — anything not listed
     here keeps its old name, e.g. PLUTO_SERVER_KEY is unchanged):
       PLUTO_GAME          → PLUTAINER_GAME
       PLUTO_CONFIG_FILE   → PLUTAINER_CONFIG_FILE
       PLUTO_PORT          → PLUTAINER_PORT
       PLUTO_HEALTHCHECK   → PLUTAINER_HEALTHCHECK
       PLUTO_MOD           → PLUTAINER_MOD
       PLUTO_SKIP_SEED     → PLUTAINER_SKIP_SEED
       PLUTO_AUTO_UPDATE   → PLUTAINER_AUTO_UPDATE
       PLUTO_SERVER_NAME   → PLUTAINER_SERVER_NAME
       PLUTO_EXTRA_ARGS    → PLUTAINER_EXTRA_ARGS
       IW4X_GAME           → PLUTAINER_GAME=iw4x
       IW4X_CONFIG_FILE    → PLUTAINER_CONFIG_FILE
       IW4X_PORT           → PLUTAINER_PORT
       IW4X_HEALTHCHECK    → PLUTAINER_HEALTHCHECK
       IW4X_MOD            → PLUTAINER_MOD
       IW4X_AUTO_UPDATE    → PLUTAINER_AUTO_UPDATE
       IW4X_SERVER_NAME    → PLUTAINER_SERVER_NAME
       IW4X_EXTRA_ARGS     → PLUTAINER_EXTRA_ARGS
       ALTER_GAME          → PLUTAINER_GAME (now boiii)
       ALTER_CONFIG_FILE   → PLUTAINER_CONFIG_FILE
       ALTER_PORT          → PLUTAINER_PORT
       ALTER_HEALTHCHECK   → PLUTAINER_HEALTHCHECK
       ALTER_MOD           → PLUTAINER_MOD
       ALTER_SKIP_SEED     → PLUTAINER_SKIP_SEED
       ALTER_AUTO_UPDATE   → PLUTAINER_AUTO_UPDATE
       ALTER_SERVER_NAME   → PLUTAINER_SERVER_NAME
       ALTER_EXTRA_ARGS    → PLUTAINER_EXTRA_ARGS

     Full guide: https://github.com/Ayymoss/Plutainer/blob/main/MIGRATION.md

  4. docker compose up -d
========================================================================
PATHS
}

# --- Family libraries -------------------------------------------------------
#
# Sourced last so they can rely on everything above. All are always loaded:
# healthcheck.sh and rcon-cli dispatch on GAME_TYPE at runtime and need each
# set available. Keeping them in separate files is about where code is allowed
# to live, not about loading less of it — a CoD change should never require
# reading the Steam helpers, and vice versa.
PLUTAINER_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$PLUTAINER_LIB_DIR/fs.sh"
source "$PLUTAINER_LIB_DIR/cod.sh"
source "$PLUTAINER_LIB_DIR/steam.sh"
source "$PLUTAINER_LIB_DIR/nebula.sh"

# Every game tag this image accepts, for error messages. Assembled after the
# family libraries load so neither list has to be restated here.
PLUTAINER_KNOWN_GAMES="$(printf '%s, ' "${COD_GAMES[@]}" "${STEAM_GAMES[@]}" "${NEBULA_GAMES[@]}" | sed 's/, $//')"

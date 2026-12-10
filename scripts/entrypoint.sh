#!/bin/bash
#
# Top-level entrypoint. Detects the game family, validates the volume
# version, then delegates to the appropriate game-specific entry script.
#
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/lib/core.sh"

# A hold from the previous run must not outlive it: `docker restart` keeps the
# container's /tmp, and healthcheck.sh reports whatever is in this file.
rm -f "$PLUTAINER_HOLD_FILE" "$PLUTAINER_HEALTHY_ONCE_FILE"

# --- Branding ---
# The major version is drawn to the right of the logo. Major versions and
# volume layouts have always moved together (v1, v2, v3), so it is read from
# PLUTAINER_VOLUME_VERSION and changes when that does. Glyphs are figlet's
# "standard" font, the same as the logo; add a digit here before it is needed.
plutainer_banner() {
  local -a logo=(
    ' ____  _       _        _                  '
    '|  _ \| |_   _| |_ __ _(_)_ __   ___ _ __  '
    "| |_) | | | | | __/ _\` | | '_ \ / _ \ '__| "
    '|  __/| | |_| | || (_| | | | | |  __/ |    '
    '|_|   |_|\__,_|\__\__,_|_|_| |_|\___|_|    '
  )
  local -a v=( '       ' '__   __' '\ \ / /' ' \ V / ' '  \_/  ' )
  local -a d
  case "$PLUTAINER_VOLUME_VERSION" in
    2) d=( ' ____  ' '|___ \ ' '  __) |' ' / __/ ' '|_____|' ) ;;
    3) d=( ' _____ ' '|___ / ' '  |_ \ ' ' ___) |' '|____/ ' ) ;;
    4) d=( ' _  _   ' '| || |  ' '| || |_ ' '|__   _|' '   |_|  ' ) ;;
    5) d=( ' ____  ' '| ___| ' '|___ \ ' ' ___) |' '|____/ ' ) ;;
    *) d=( '' '' '' '' '' ) ;;
  esac
  local i
  echo
  for i in 0 1 2 3 4; do
    printf '%s%s%s\n' "${logo[$i]}" "${v[$i]}" "${d[$i]}" | sed 's/ *$//'
  done
  echo
}
plutainer_banner

echo
echo "Brought to you by Ayymoss"
plutainer_version_line
echo

# arm64 images end with v3. Said on every start, because it is the only
# channel to the people it affects: the registry cannot say who pulls arm64.
if [[ "$(uname -m)" == aarch64 ]]; then
  echo "[WARN] arm64 images end with Plutainer v3. To stay on this release after that, pin" >&2
  echo "[WARN]   image: ghcr.io/ayymoss/plutainer:v2-final" >&2
  echo "[WARN] If you rely on arm64, say so at https://github.com/Ayymoss/Plutainer/issues" >&2
fi

plutainer_warn_settings

# --- v1 deployment detection (combined env + volume) ---
# Order matters: run BOTH detectors before deciding to hold, so the user sees
# every reason for refusal in a single block instead of fixing one thing,
# restarting, and hitting the next refusal.
HAS_LEGACY_ENV=false
HAS_V1_VOLUME=false

detect_legacy_env_vars || HAS_LEGACY_ENV=true

# check_volume_version handles fresh-init and v2 marker validation as side
# effects. It sets V1_VOLUME_DETECTED=true when v1 dirs are present without
# a marker (without printing); any other return-1 path means a real volume
# state error (e.g. unknown future-version marker), which already printed.
VOLUME_CHECK_RC=0
check_volume_version || VOLUME_CHECK_RC=$?
if [[ "${V1_VOLUME_DETECTED:-false}" == "true" ]]; then
  HAS_V1_VOLUME=true
elif [[ $VOLUME_CHECK_RC -ne 0 ]]; then
  # Non-v1 volume error (already printed its own message).
  hold_indefinitely "${VOLUME_CHECK_REASON:-Volume layout check failed. See the [ERROR] lines above.}"
fi

if [[ "$HAS_LEGACY_ENV" == "true" || "$HAS_V1_VOLUME" == "true" ]]; then
  print_v1_migration_block "$HAS_LEGACY_ENV" "$HAS_V1_VOLUME"
  hold_indefinitely "v1 deployment detected. Pick one of the paths above, then restart."
fi

# --- Detect game type from PLUTAINER_GAME ---
if ! detect_game_type; then
  hold_indefinitely "Set PLUTAINER_GAME to one of: ${PLUTAINER_KNOWN_GAMES}"
fi

# --- Dispatch to the family entry script ---
#
# Three families, three entry scripts. Each is table-driven over its own game list,
# so adding a game never adds a branch here.
case "$GAME_TYPE" in
  cod)
    echo "Call of Duty game detected (${GAME_NAME}). Handing off to the CoD entrypoint..."
    exec "$SCRIPT_DIR/games/codentry.sh"
    ;;
  steam)
    echo "SteamCMD game detected (${GAME_NAME}). Handing off to the SteamCMD entrypoint..."
    exec "$SCRIPT_DIR/games/steamentry.sh"
    ;;
  nebula)
    echo "Nebula game detected (${GAME_NAME}). Handing off to the Nebula entrypoint..."
    exec "$SCRIPT_DIR/games/nebulaentry.sh"
    ;;
esac

hold_indefinitely "No entry script is wired up for family '${GAME_TYPE}'. This is a bug in Plutainer."

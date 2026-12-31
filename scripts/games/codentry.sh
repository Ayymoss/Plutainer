#!/bin/bash
#
# Entry script for the `cod` family — every Plutonium, IW4x, BOIII, CoD4x,
# CoD1, UO and CoD2 game. Nothing in here is specific to one of them: the per-game facts
# live in the table in lib/cod.sh, and the per-engine steps are hooks it
# defines.
#
# The order of these steps is load-bearing and was arrived at the hard way:
#
#   preflight environment-only checks (server key, config name, gamefiles
#             mount), so a mistake is reported before a ~500 MB download
#   stage     mirror the read-only game files into the volume, because the
#             engine needs to write next to them
#   agent     behind Plulocity's proxy only: receive the agent, which says what
#             builds of the game it works with
#   update    fetch the server binaries (Plutonium updater, iw4x-launcher,
#             boiii.exe, or CoD4x's staged binary)
#   scripts   IW4MAdmin's game scripts, only if asked for
#   auto-lift a real cfg the user left at the engine path is the strongest
#             signal of intent, so it is moved into configs/ BEFORE seeding,
#             or the seed's cp -n would paper over it
#   seed      bundled community configs, first run only
#   link      fan configs/*.cfg out to the engine (and mod) directory
#   validate  refuse with an explanation rather than starting broken
#   launch    with the 30s crash throttle
#
set -euo pipefail

PLUTAINER_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$PLUTAINER_ROOT/lib/core.sh"

cod_default_script_mod
detect_game_type     || hold_indefinitely "detect_game_type failed."
check_volume_version || hold_indefinitely "check_volume_version failed."

# Hook lookup order, most specific first. A game inherits its engine's
# behaviour and overrides only what genuinely differs.
declare -a COD_HOOKS=("$GAME_NAME" "$BASE_GAME" "$COD_ENGINE")

# Catch a mis-named or missing hook now, with a clear message, rather than
# silently skipping the step later.
plutainer_require_hooks cod "$(IFS=,; echo "${COD_HOOKS[*]}")" stage update launch \
  || hold_indefinitely "Plutainer is missing an implementation for ${GAME_NAME}."

resolve_config_layout
resolve_active_port || hold_indefinitely "Could not resolve the server port."

echo "[INFO] ${COD_LABEL} — ${GAME_NAME}"
echo "[INFO]   gamefiles : $PLUTAINER_GAMEFILES_DIR"
if [[ "$CONFIG_FILE_DEFAULTED" == true ]]; then
  echo "[INFO]   config    : $CONFIG_PATH (default for ${GAME_NAME}; PLUTAINER_CONFIG_FILE picks another)"
else
  echo "[INFO]   config    : $CONFIG_PATH"
fi
echo "[INFO]   port      : $ACTIVE_PORT"
if [[ -z "$COD_BETA" ]]; then
  plutainer_refuse_beta "Of the Call of Duty games, only iw4x and boiii publish beta builds."
elif plutainer_beta_requested; then
  echo "[INFO]   channel   : beta"
fi

# --- Preflight ----------------------------------------------------------------
# Everything that needs only the environment and the mount, before anything is
# downloaded.
if [[ -z "$CONFIG_FILE" ]]; then
  hold_indefinitely "PLUTAINER_CONFIG_FILE is not set. ${GAME_NAME} has two seeded configs; name the one to run:
  ${COD_DEFAULT_CONFIG_CHOICES:-e.g. server.cfg}"
fi
plutainer_hook_optional cod preflight "${COD_HOOKS[@]}"
cod_check_gamefiles

mkdir -p "$PLUTAINER_GAMEFILES_DIR" "$PLUTAINER_CONFIGS_DIR" "$PLUTAINER_APP_DIR/logs"

# --- User directories -------------------------------------------------------
# Scripts and Workshop maps live in app/ and the engine path links there. On a
# volume from v2 this moves them once. Before staging, so a stage hook that
# fills one of these paths writes into app/. From an || list on purpose: a
# failure here must leave the server running from the old path, never stop it.
for _entry in $COD_USER_DIRS; do
  adopt_user_dir "${_entry%%=*}" "${_entry#*=}" || true
done

# --- Game files -------------------------------------------------------------
echo "[INFO] Linking game files..."
plutainer_hook cod stage "${COD_HOOKS[@]}"

# --- Started over ------------------------------------------------------------
# For another agent, so with the same game. Plutonium asks the agent's list before
# it updates, and the others would take whatever is out.
if [[ -n "${_PLUTAINER_STARTED_OVER:-}" && "$COD_ENGINE" != plutonium ]]; then
  export PLUTAINER_AUTO_UPDATE=false
fi

# --- Plulocity agent, part one ----------------------------------------------
# With PLULOCITY_PROXY set, this gets it from the proxy.
cod_receive_plulocity_agent

# --- Server binaries --------------------------------------------------------
plutainer_hook cod update "${COD_HOOKS[@]}"

# --- Plulocity agent, part two ----------------------------------------------
# After the update, which may bring the directory it goes in. Only with
# PLULOCITY_PROXY set; without it, this removes one installed earlier.
cod_sync_plulocity_agent
cod_enable_plulocity_agent

# --- IW4MAdmin's scripts -----------------------------------------------------
# After the update, which may bring the directories they go in. Only with
# PLUTAINER_IW4MADMIN_SCRIPTS set; without it, this removes those installed
# earlier.
cod_sync_iw4madmin_scripts

# --- Configs ----------------------------------------------------------------
auto_lift_user_config

if ! plutainer_flag PLUTAINER_SKIP_SEED && [[ -n "$COD_SEED_KEY" ]]; then
  seed_configs "$COD_SEED_KEY" "$COD_SEED_ASSET_ROOT" "$COD_SEED_CFG_ROOT"
fi

link_configs "$ENGINE_CONFIG_DIR" "$MOD_CONFIG_DIR"
for _glob in $COD_EXTRA_CONFIGS; do
  lift_and_link_extra_configs "$ENGINE_CONFIG_DIR" "$_glob"
done

# --- Validate ---------------------------------------------------------------
# Optional: per-engine checks that need the staged and updated files.
plutainer_hook_optional cod validate "${COD_HOOKS[@]}"

ensure_config_present || hold_indefinitely "Config file not found. See [ERROR] above."

# Opt-in; a no-op unless PLUTAINER_RCON_PASSWORD is set to something non-empty.
apply_rcon_password

# --- Launch -----------------------------------------------------------------
declare -a COD_LAUNCH_CMD=()
COD_WORKDIR="$PLUTAINER_GAMEFILES_DIR"
plutainer_hook cod launch "${COD_HOOKS[@]}"

(( ${#COD_LAUNCH_CMD[@]} )) || hold_indefinitely \
  "No launch command was built for ${GAME_NAME}. This is a bug in Plutainer."

if plutainer_flag PLUTAINER_LOG_SYMLINKS; then
  "$PLUTAINER_ROOT/log-watcher.sh" &
fi

cod_offer_plulocity_restart
cod_watch_quit
cd "$COD_WORKDIR"

echo "[INFO] Starting ${PLUTAINER_SERVER_NAME:-$COD_LABEL}..."
plutainer_print_command "${COD_LAUNCH_CMD[@]}"
launch_game "${COD_LAUNCH_CMD[@]}"

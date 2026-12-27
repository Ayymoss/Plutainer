#!/bin/bash
#
# The `cod` family: Quake-derived servers Plutainer installs and runs itself —
# Plutonium (T4/T5/T6/IW5), IW4x, Ezz BOIII and CoD4x.
#
# One entry script (games/codentry.sh) serves all ten games; what differs
# between them lives in the table below and in the hook functions beneath it.
# Adding a game should mean a table row and a couple of hooks, not a new entry
# script.
#
# What the family has in common:
#   - the user supplies the game files, mounted read-only at
#     /home/plutainer/gamefiles, and Plutainer mirrors them into the volume
#   - plain-text *.cfg files the engine `+exec`s from a fixed directory, with
#     app/configs/ as the source of truth and symlinks fanned out to the engine
#   - an `rcon_password` cvar, and the Quake3 connectionless query protocol
#   - Wine, with CoD4x the sole exception (native 32-bit Linux binary)
#
# None of that applies to the steam family, which is why the two live in
# separate files.
#

# Decide the config source-of-truth. Default: configs/ (symlink fan-out to
# engine dir). With PLUTAINER_USE_RAW_CONFIGS=true: engine dir IS the SOT
# (no symlinks, cfgs live where the game reads them).
# Requires ENGINE_CONFIG_DIR, which cod_resolve_game sets from the table.
# Sets CONFIG_SOT_DIR, ALT_CONFIG_DIR, CONFIG_PATH.
resolve_config_layout() {
  if plutainer_flag PLUTAINER_USE_RAW_CONFIGS; then
    CONFIG_SOT_DIR="$ENGINE_CONFIG_DIR"
    ALT_CONFIG_DIR="$PLUTAINER_CONFIGS_DIR"
  else
    CONFIG_SOT_DIR="$PLUTAINER_CONFIGS_DIR"
    ALT_CONFIG_DIR="$ENGINE_CONFIG_DIR"
  fi
  CONFIG_PATH="$CONFIG_SOT_DIR/$CONFIG_FILE"
}

# Convenience for callers (healthcheck.sh, rcon-cli) that only need
# CONFIG_PATH set. Runs the chain end-to-end. Reached through the family
# dispatcher resolve_config_path() in lib/core.sh.
cod_resolve_config_path() {
  cod_resolve_game || return 1
  resolve_config_layout
}

# Copy bundled community seed configs into the volume on first run.
# Strategy:
#   - Top-level *.cfg files inside the seed's "config root" subdir
#     (cfg_root_rel within the seed bundle) land in CONFIG_SOT_DIR.
#   - Everything else (assets, mod scripts, nested cfgs, etc) lands under
#     asset_root, preserving the seed's relative path.
# Always idempotent: never overwrites a file that already exists.
#
# Args: <game-key> <asset_root> <cfg_root_rel>
seed_configs() {
  local game="$1" asset_root="$2" cfg_root_rel="${3:-}"
  local src="/home/plutainer/.plutainer/seed-configs/${game}"
  [[ -d "$src" ]] || return 0
  mkdir -p "$asset_root" "$CONFIG_SOT_DIR"

  local rel parent dest
  while IFS= read -r -d '' relpath; do
    rel="${relpath#./}"
    # Provenance metadata for the vendored seed (upstream repo + commit). It
    # belongs to the image, not the user's volume.
    [[ "$rel" == "SOURCE" ]] && continue
    parent="$(dirname "$rel")"
    [[ "$parent" == "." ]] && parent=""
    if [[ "$rel" == *.cfg && "$parent" == "$cfg_root_rel" ]]; then
      dest="$CONFIG_SOT_DIR/$(basename "$rel")"
      refresh_seed_default "$src/$rel"
    else
      dest="$asset_root/$rel"
    fi
    mkdir -p "$(dirname "$dest")"
    [[ -e "$dest" ]] || cp "$src/$rel" "$dest"
  done < <(cd "$src" && find . -type f -print0)
}

# If the user has placed a REAL (non-symlink) cfg file at the engine path,
# treat that as authoritative and move it into the SOT location. Engine-path
# real file is the strongest signal of user intent: they manually wrote it
# where the game reads from. Overrides anything already in SOT.
# Runs BEFORE seed_configs so seed (cp -n) doesn't paper over user intent.
# Requires CONFIG_SOT_DIR, ALT_CONFIG_DIR, CONFIG_FILE set.
auto_lift_user_config() {
  local cfg="${CONFIG_FILE:-}"
  [[ -z "$cfg" ]] && return 0
  plutainer_flag PLUTAINER_USE_RAW_CONFIGS && return 0

  local alt_path="$ALT_CONFIG_DIR/$cfg"
  local sot_path="$CONFIG_SOT_DIR/$cfg"

  if [[ -f "$alt_path" && ! -L "$alt_path" ]]; then
    echo "[INFO] Auto-lift: real file at $alt_path — moving to $sot_path (v2 SOT)."
    mkdir -p "$CONFIG_SOT_DIR"
    # The engine-path file wins, but a different copy already in configs/ is
    # someone's work too: keep it rather than overwrite it without a trace. The
    # .bak-* name does not match *.cfg, so the fan-out ignores it.
    if [[ -f "$sot_path" && "$(sha1sum < "$alt_path")" != "$(sha1sum < "$sot_path")" ]]; then
      local backup
      backup="${sot_path}.bak-$(date +%Y%m%d-%H%M%S)"
      cp -p "$sot_path" "$backup"
      echo "[INFO] Auto-lift: the previous $sot_path is kept as $backup."
    fi
    mv -f "$alt_path" "$sot_path"
  fi
}

# Verify $CONFIG_FILE exists at the SOT location. Returns 1 with a
# case-insensitive find hint if absent. Run AFTER seed_configs + link_configs
# so any gap-fill has had its chance.
# Requires CONFIG_SOT_DIR, ALT_CONFIG_DIR, CONFIG_FILE set.
ensure_config_present() {
  local cfg="$CONFIG_FILE"
  local sot_path="$CONFIG_SOT_DIR/$cfg"

  if [[ -e "$sot_path" ]]; then
    return 0
  fi

  echo "[ERROR] PLUTAINER_CONFIG_FILE='$cfg' but no such file exists." >&2
  echo "  Looked at:" >&2
  echo "    $sot_path" >&2
  echo "    $ALT_CONFIG_DIR/$cfg" >&2
  local match
  match=$(find "$CONFIG_SOT_DIR" "$ALT_CONFIG_DIR" -maxdepth 1 -type f -iname "$cfg" 2>/dev/null | head -1)
  if [[ -n "$match" ]]; then
    echo "  Did you mean: $(basename "$match") ? (filenames are case-sensitive on Linux)" >&2
  else
    echo "  Available cfgs in $CONFIG_SOT_DIR/:" >&2
    if compgen -G "$CONFIG_SOT_DIR/*.cfg" > /dev/null; then
      (cd "$CONFIG_SOT_DIR" && ls -1 *.cfg) | sed 's/^/    /' >&2
    else
      echo "    (none)" >&2
    fi
  fi
  return 1
}

_rcon_missing_warning() {
  echo "[WARN] Could not parse rcon_password from ${CONFIG_PATH}." >&2
  echo "  Healthcheck and rcon-cli will not work until this is set." >&2
  echo "  Expected format in your cfg file:" >&2
  echo "    set rcon_password \"your_password_here\"" >&2
  echo "  Single quotes and unquoted values are accepted; commented (//) lines are ignored." >&2
  echo "  Do NOT set rcon_password via PLUTAINER_EXTRA_ARGS — Plutainer cannot read it back." >&2
}

# Extract the RCON password from the user's config file. Handles:
#   set  rcon_password "value"      (double-quoted, default)
#   seta rcon_password 'value'      (single-quoted)
#   set  rcon_password value        (unquoted; value is first token)
#   rcon_password "value"           (bare; T6/T7 community cfgs do this)
# Strips line comments (//...) before searching. Picks the last uncommented
# match, in case the cfg overrides itself.
# Sets RCON_PASSWORD on success; returns 1 + warning on failure.
extract_rcon_password() {
  RCON_PASSWORD=""
  if [[ ! -f "${CONFIG_PATH}" ]]; then
    echo "[WARN] Config file not found at ${CONFIG_PATH} — cannot extract rcon_password." >&2
    return 1
  fi

  local line
  line=$(sed -e 's|//.*$||' "${CONFIG_PATH}" \
    | grep -iE '^[[:space:]]*(set[a]?[[:space:]]+)?rcon_password[[:space:]]+' \
    | tail -1)

  if [[ -z "$line" ]]; then
    _rcon_missing_warning
    return 1
  fi

  local dq_pat='"([^"]*)"'
  local sq_pat="'([^']*)'"
  if [[ "$line" =~ $dq_pat ]]; then
    RCON_PASSWORD="${BASH_REMATCH[1]}"
  elif [[ "$line" =~ $sq_pat ]]; then
    RCON_PASSWORD="${BASH_REMATCH[1]}"
  else
    # Unquoted: value is the token immediately after 'rcon_password'.
    # Strip optional 'set'/'seta' prefix so $2 is always the value.
    RCON_PASSWORD=$(echo "$line" | awk '{ if ($1 ~ /^[Ss][Ee][Tt][Aa]?$/) print $3; else print $2 }')
  fi

  if [[ -z "$RCON_PASSWORD" ]]; then
    _rcon_missing_warning
    return 1
  fi
}

# Build the `+rconWhitelistAdd` launch args that let an admin tool in another
# container reach RCON, and populate RCON_WHITELIST_ARGS with them.
#
# T5 and T6 gate *unauthenticated* queries — `getinfo` and `getstatus` — on the
# RCON whitelist, not just RCON commands, and an empty whitelist does NOT mean
# "everyone" for those (it does for RCON commands). Since IW4MAdmin's T5/T6
# parsers open with `getinfo`, a sidecar admin container can complete the RCON
# handshake and still fail to attach. Measured on T6 zombies, off-loopback:
#
#   whitelist state          RCON      getinfo
#   upstream placeholders    blocked   blocked
#   empty                    works     blocked
#   gateway whitelisted      works     works
#
# Traffic from a container on another Docker network arrives from this
# container's own bridge gateway, whose address is assigned at run time and so
# cannot be baked into a config file — hence detecting it here. Passed as a
# launch arg rather than written into the user's cfg, so nothing is mutated and
# the value tracks the network on every start.
#
# T4 and IW5 do not gate queries this way and are left alone: adding an entry
# makes their whitelist non-empty, which would newly restrict RCON to the
# listed addresses for no benefit. iw4x and boiii have no such command at all.
#
# Adding entries does mean T5/T6 RCON becomes "whitelisted + loopback only",
# which is the same posture upstream's placeholder entries intended (and what
# a working IW4MAdmin deployment ends up doing by hand). An admin tool on
# another machine needs its address in PLUTAINER_RCON_WHITELIST.
resolve_rcon_whitelist_args() {
  RCON_WHITELIST_ARGS=()

  case "${BASE_GAME:-}" in
    t5|t6) ;;
    *) return 0 ;;
  esac

  local -a addresses=()

  if plutainer_flag PLUTAINER_RCON_WHITELIST_GATEWAY; then
    local gateway
    gateway=$(ip route 2>/dev/null | awk '/^default/ {print $3; exit}')
    if [[ -n "$gateway" ]]; then
      addresses+=("$gateway")
    else
      echo "[WARN] Could not determine the container's default gateway; RCON from a sidecar admin tool may be refused." >&2
    fi
  fi

  # Extra hosts (an admin tool on another machine, say). Comma or space separated.
  if [[ -n "${PLUTAINER_RCON_WHITELIST:-}" ]]; then
    local entry
    for entry in ${PLUTAINER_RCON_WHITELIST//,/ }; do
      [[ -n "$entry" ]] && addresses+=("$entry")
    done
  fi

  [[ ${#addresses[@]} -gt 0 ]] || return 0

  local address
  for address in "${addresses[@]}"; do
    RCON_WHITELIST_ARGS+=(+rconWhitelistAdd "$address")
  done

  echo "[INFO] RCON whitelist: ${addresses[*]} (loopback is always permitted)."
}

# Write PLUTAINER_RCON_PASSWORD into the source-of-truth config file.
#
# Opt-in only. Unset (or set to the empty string, which is what an unfilled
# compose variable looks like) means "leave the config alone" — it never nulls
# out a password the user already put there by hand. There is deliberately no
# default value: a shipped placeholder would be a known credential on a UDP
# port that anyone can find by scanning for `getstatus` responders.
#
# Rewrites the value in place, keeping the rest of the line (upstream seeds put
# an explanatory // comment after it), or appends a line if the config has none.
apply_rcon_password() {
  local desired="${PLUTAINER_RCON_PASSWORD:-}"
  [[ -n "$desired" ]] || return 0

  local target="${CONFIG_SOT_DIR}/${CONFIG_FILE}"
  if [[ ! -f "$target" ]]; then
    echo "[WARN] PLUTAINER_RCON_PASSWORD is set but ${target} does not exist — skipping." >&2
    return 0
  fi

  # Python rather than sed: the password is arbitrary user input and would need
  # escaping against sed's replacement metacharacters (& \ and the delimiter).
  local result
  result=$(RCON_TARGET="$target" RCON_DESIRED="$desired" python3 - <<'PY'
import os
import re
import sys

path = os.environ['RCON_TARGET']
desired = os.environ['RCON_DESIRED']

with open(path, 'r', encoding='utf-8', errors='surrogateescape') as fh:
    lines = fh.read().split('\n')

# Same forms extract_rcon_password() reads back, so a value written here is
# always one it can find again.
pattern = re.compile(
    r'^(?P<lead>\s*(?:set[a]?\s+)?rcon_password\s+)'
    r'(?P<value>"[^"]*"|\'[^\']*\'|\S+)'
    r'(?P<rest>.*)$',
    re.IGNORECASE,
)

replacement = '"%s"' % desired.replace('"', '')
changed = False
matched = False

for i, line in enumerate(lines):
    # Ignore fully commented lines; a commented-out password is not in effect.
    if line.lstrip().startswith('//'):
        continue
    m = pattern.match(line)
    if not m:
        continue
    matched = True
    if m.group('value') == replacement:
        continue
    lines[i] = m.group('lead') + replacement + m.group('rest')
    changed = True

if not matched:
    if lines and lines[-1] == '':
        lines.pop()
    lines.extend([
        '',
        '// Added by Plutainer from PLUTAINER_RCON_PASSWORD.',
        'set rcon_password %s' % replacement,
        '',
    ])
    changed = True

if changed:
    with open(path, 'w', encoding='utf-8', errors='surrogateescape') as fh:
        fh.write('\n'.join(lines))

print('changed' if changed else 'unchanged')
PY
  ) || {
    echo "[WARN] Could not apply PLUTAINER_RCON_PASSWORD to ${target}." >&2
    return 0
  }

  if [[ "$result" == "changed" ]]; then
    echo "[INFO] rcon_password set from PLUTAINER_RCON_PASSWORD (${#desired} chars) in ${CONFIG_FILE}."
  else
    echo "[INFO] rcon_password in ${CONFIG_FILE} already matches PLUTAINER_RCON_PASSWORD."
  fi

  if [[ "$desired" == *'"'* ]]; then
    echo "[WARN] PLUTAINER_RCON_PASSWORD contained double quotes; they were stripped before writing." >&2
  fi
}


# Every Quake-derived engine here answers RCON on its own game port, over the
# same connectionless UDP protocol used for status queries.
cod_resolve_admin_endpoint() {
  ADMIN_PROTOCOL="quake3"

  if [[ -n "${CUSTOM_PORT:-}" ]]; then
    ADMIN_PORT="$CUSTOM_PORT"
  else
    resolve_default_port || return 1
    ADMIN_PORT="$DEFAULT_PORT"
  fi

  cod_resolve_config_path || return 1
  # A missing or unreadable password is not fatal here: rcon-cli reports it in
  # terms the user can act on, and extract_rcon_password has already explained
  # the accepted forms.
  extract_rcon_password || true
  ADMIN_PASSWORD="${RCON_PASSWORD:-}"
}

# ---------------------------------------------------------------------------
# Game table
# ---------------------------------------------------------------------------
#
# Fields set by cod_resolve_game:
#
#   COD_ENGINE            plutonium | iw4x | ezz | cod4x
#   BASE_GAME             t4 | t5 | t6 | iw5 | iw4x | boiii | cod4x
#   COD_DEFAULT_PORT      port when PLUTAINER_PORT is unset
#   COD_SEED_KEY          seed-configs/<key>, empty for no seed bundle
#   COD_SEED_ASSET_ROOT   where non-cfg seed files land
#   COD_SEED_CFG_ROOT     subdir within the bundle whose top-level *.cfg lift
#   COD_LABEL             name used in log lines
#   COD_BETA              1 when the client publishes a beta channel that
#                         PLUTAINER_GAME_BETA=true can select, empty otherwise
#
# ENGINE_CONFIG_DIR and MOD_CONFIG_DIR are set here too, since they are per-game
# facts rather than logic.
#
# Games this family serves. derive_family() consults this, so adding a game is
# a change to this file and nothing else.
COD_GAMES=(t4mp t4sp t5mp t5sp t6mp t6zm iw5mp iw4x boiii cod4x)

cod_is_known_game() {
  local candidate="$1" game
  for game in "${COD_GAMES[@]}"; do
    [[ "$game" == "$candidate" ]] && return 0
  done
  return 1
}

cod_resolve_game() {
  local game="${1:-$GAME_NAME}"

  COD_SEED_KEY=""
  COD_SEED_ASSET_ROOT=""
  COD_SEED_CFG_ROOT=""
  COD_BETA=""
  # The seeded config this tag runs when PLUTAINER_CONFIG_FILE is unset. Empty
  # where one tag serves two modes and neither is the obvious choice.
  COD_DEFAULT_CONFIG=""
  COD_DEFAULT_CONFIG_CHOICES=""
  # What must be in the gamefiles mount for this game to start at all. Kept to
  # the minimum the stage hook cannot do without: a false refusal is worse than
  # the crash loop it replaces. Checked by cod_check_gamefiles.
  COD_REQUIRED_PATHS=""
  # User-owned directories kept in app/ and linked from where the engine reads
  # them, as "<engine path>=<name under app/>" (adopt_user_dir in lib/fs.sh).
  # Only paths measured to load through a link, and only where no updater
  # writes: Plutonium's updater fills storage/<game>/raw/scripts, so T4, whose
  # user scripts live in raw/scripts, gets only mp/ (the updater ships sp/).
  # mods/ is where PLUTAINER_MOD=mods/<name> points (cod_resolve_mod_config_dir),
  # adopted where the engine was measured reading a mod through the link.
  COD_USER_DIRS=""
  # Non-cfg files users edit that live beside the cfgs, as globs: kept in
  # configs/ and linked into the engine config dir (lift_and_link_extra_configs).
  COD_EXTRA_CONFIGS=""

  case "$game" in
    t4mp|t4sp)
      COD_ENGINE="plutonium"; BASE_GAME="t4";  COD_DEFAULT_PORT=28960
      [[ "$game" == t4mp ]] && COD_DEFAULT_CONFIG="server.cfg"
      COD_DEFAULT_CONFIG_CHOICES="server_zm.cfg (zombies) or server_coop.cfg (co-op)"
      COD_REQUIRED_PATHS="zone main"
      COD_LABEL="Plutonium T4 (World at War)"
      COD_USER_DIRS="$PLUTAINER_PLUTONIUM_DIR/storage/t4/mods=mods"
      [[ "$game" == t4mp ]] && COD_USER_DIRS+=" $PLUTAINER_PLUTONIUM_DIR/storage/t4/raw/scripts/mp=scripts"
      COD_SEED_KEY="t4";  COD_SEED_ASSET_ROOT="$PLUTAINER_GAMEFILES_DIR/main"
      ENGINE_CONFIG_DIR="$PLUTAINER_GAMEFILES_DIR/main"
      ;;
    t5mp|t5sp)
      COD_ENGINE="plutonium"; BASE_GAME="t5";  COD_DEFAULT_PORT=28960
      if [[ "$game" == t5mp ]]; then COD_DEFAULT_CONFIG="dedicated.cfg"; else COD_DEFAULT_CONFIG="dedicated_sp.cfg"; fi
      COD_REQUIRED_PATHS="zone main"
      COD_LABEL="Plutonium T5 (Black Ops)"
      COD_USER_DIRS="$PLUTAINER_PLUTONIUM_DIR/storage/t5/scripts=scripts $PLUTAINER_PLUTONIUM_DIR/storage/t5/mods=mods"
      COD_SEED_KEY="t5";  COD_SEED_ASSET_ROOT="$PLUTAINER_PLUTONIUM_DIR/storage/t5"
      ENGINE_CONFIG_DIR="$PLUTAINER_PLUTONIUM_DIR/storage/t5"
      ;;
    t6mp|t6zm)
      COD_ENGINE="plutonium"; BASE_GAME="t6";  COD_DEFAULT_PORT=4976
      if [[ "$game" == t6mp ]]; then COD_DEFAULT_CONFIG="dedicated.cfg"; else COD_DEFAULT_CONFIG="dedicated_zm.cfg"; fi
      COD_REQUIRED_PATHS="zone"
      COD_LABEL="Plutonium T6 (Black Ops II)"
      COD_USER_DIRS="$PLUTAINER_PLUTONIUM_DIR/storage/t6/scripts=scripts $PLUTAINER_PLUTONIUM_DIR/storage/t6/mods=mods"
      COD_SEED_KEY="t6";  COD_SEED_ASSET_ROOT="$PLUTAINER_PLUTONIUM_DIR/storage/t6"
      ENGINE_CONFIG_DIR="$PLUTAINER_PLUTONIUM_DIR/storage/t6"
      ;;
    iw5mp)
      COD_ENGINE="plutonium"; BASE_GAME="iw5"; COD_DEFAULT_PORT=27016
      COD_DEFAULT_CONFIG="server.cfg"
      COD_REQUIRED_PATHS="zone main"
      COD_LABEL="Plutonium IW5 (Modern Warfare 3)"
      # No mods/: neither IW5 mods folder was measured to be read (an exec'd cfg
      # was found in neither), so it stays where v2 had it.
      COD_USER_DIRS="$PLUTAINER_PLUTONIUM_DIR/storage/iw5/scripts=scripts"
      COD_SEED_KEY="iw5"; COD_SEED_ASSET_ROOT="$PLUTAINER_GAMEFILES_DIR/admin"
      ENGINE_CONFIG_DIR="$PLUTAINER_GAMEFILES_DIR/admin"
      ;;
    iw4x)
      COD_ENGINE="iw4x";      BASE_GAME="iw4x"; COD_DEFAULT_PORT=28960
      COD_DEFAULT_CONFIG="server.cfg"
      COD_REQUIRED_PATHS="main zone/english"
      COD_LABEL="IW4x (Modern Warfare 2)"
      COD_USER_DIRS="$PLUTAINER_GAMEFILES_DIR/userraw/scripts=scripts $PLUTAINER_GAMEFILES_DIR/mods=mods"
      COD_EXTRA_CONFIGS="*.info"   # playlists (party mode); seeded beside server.cfg
      COD_SEED_KEY="iw4x"; COD_SEED_ASSET_ROOT="$PLUTAINER_GAMEFILES_DIR"
      COD_SEED_CFG_ROOT="userraw"
      COD_BETA=1
      ENGINE_CONFIG_DIR="$PLUTAINER_GAMEFILES_DIR/userraw"
      ;;
    boiii)
      COD_ENGINE="ezz";       BASE_GAME="boiii"; COD_DEFAULT_PORT=27017
      COD_DEFAULT_CONFIG_CHOICES="server.cfg (multiplayer) or server_zm.cfg (zombies)"
      COD_REQUIRED_PATHS="zone"
      COD_LABEL="Ezz BOIII (Black Ops III)"
      COD_USER_DIRS="$PLUTAINER_GAMEFILES_DIR/usermaps=usermaps"
      COD_SEED_KEY="boiii"; COD_SEED_ASSET_ROOT="$PLUTAINER_GAMEFILES_DIR"
      COD_SEED_CFG_ROOT="zone"
      COD_BETA=1
      ENGINE_CONFIG_DIR="$PLUTAINER_GAMEFILES_DIR/zone"
      ;;
    cod4x)
      COD_ENGINE="cod4x";     BASE_GAME="cod4x"; COD_DEFAULT_PORT=28960
      COD_DEFAULT_CONFIG="server.cfg"
      COD_REQUIRED_PATHS="main zone/english"
      COD_LABEL="CoD4x (Modern Warfare)"
      COD_USER_DIRS="$PLUTAINER_GAMEFILES_DIR/mods=mods"
      COD_SEED_KEY="cod4x"; COD_SEED_ASSET_ROOT="$PLUTAINER_GAMEFILES_DIR"
      COD_SEED_CFG_ROOT="main"
      ENGINE_CONFIG_DIR="$PLUTAINER_GAMEFILES_DIR/main"
      ;;
    *)
      echo "[ERROR] '${game}' is not a known Call of Duty game." >&2
      return 1
      ;;
  esac

  cod_resolve_mod_config_dir
}

# Where the game looks for cfg files inside the active mod (fs_game), if
# PLUTAINER_MOD is set. Empty when no mod, or when the family has no such
# concept — on Black Ops III the MOD is a Steam Workshop ID, not a path.
cod_resolve_mod_config_dir() {
  MOD_CONFIG_DIR=""
  [[ -z "${PLUTAINER_MOD:-}" ]] && return 0
  case "$COD_ENGINE" in
    plutonium)
      case "$BASE_GAME" in
        # T4 searches storage/t4/<mod>, not the game dir: a cfg only in
        # gamefiles/mods/<mod> was not found by exec, one in storage/t4/mods/<mod>
        # was. v2 linked mod configs into the game dir, where T4 never read them.
        iw5) MOD_CONFIG_DIR="$PLUTAINER_GAMEFILES_DIR/$PLUTAINER_MOD" ;;
        *)      MOD_CONFIG_DIR="$PLUTAINER_PLUTONIUM_DIR/storage/$BASE_GAME/$PLUTAINER_MOD" ;;
      esac
      ;;
    iw4x)  MOD_CONFIG_DIR="$PLUTAINER_GAMEFILES_DIR/$PLUTAINER_MOD" ;;
    cod4x) MOD_CONFIG_DIR="$PLUTAINER_GAMEFILES_DIR/$PLUTAINER_MOD" ;;
  esac
}

# ---------------------------------------------------------------------------
# Hooks
#
# Resolved most-specific-first by games/codentry.sh:
#     cod_<hook>_<game>  ->  cod_<hook>_<base game>  ->  cod_<hook>_<engine>
#
#   stage    put the game files where the engine expects them
#   update   fetch/refresh the server binaries
#   launch   populate COD_LAUNCH_CMD with the command and its arguments
#   preflight optional; environment-only checks, run before anything is
#             downloaded so a missing key is reported in seconds, not after
#             a ~500 MB update
#   validate optional; checks that need the staged/updated files
# ---------------------------------------------------------------------------

# Refuse before staging when the gamefiles mount is plainly not this game's.
# Without it a wrong mount produces "missing ... skipping symlink" warnings,
# then an engine crash every 30 seconds. Two cases read differently: nothing
# mounted at all, and the right files one folder down (the commonest mistake).
cod_check_gamefiles() {
  [[ -n "$COD_REQUIRED_PATHS" ]] || return 0
  local p missing=()
  for p in $COD_REQUIRED_PATHS; do
    [[ -e "$PLUTAINER_SOURCE_DIR/$p" ]] || missing+=("$p")
  done
  (( ${#missing[@]} )) || return 0

  local found
  found="$(ls -A "$PLUTAINER_SOURCE_DIR" 2>/dev/null | head -20 | tr '\n' ' ' || true)"
  if [[ -z "$found" ]]; then
    hold_indefinitely "Nothing is mounted at $PLUTAINER_SOURCE_DIR, so there are no ${COD_LABEL} game files.
  Check the left-hand side of the gamefiles volume line in your compose file:
    - /path/to/your/game/files:$PLUTAINER_SOURCE_DIR:ro"
  fi

  # The required paths are few, so several sibling games can match (zone/ alone
  # is in most of them): name every candidate rather than guess one.
  local sub ok hint=""
  local -a candidates=()
  for sub in "$PLUTAINER_SOURCE_DIR"/*/; do
    [[ -d "$sub" ]] || continue
    ok=true
    for p in $COD_REQUIRED_PATHS; do
      [[ -e "$sub$p" ]] || { ok=false; break; }
    done
    [[ "$ok" == true ]] && candidates+=("$(basename "$sub")")
  done
  if (( ${#candidates[@]} == 1 )); then
    hint="
  The files look one folder down, in '${candidates[0]}'. Mount that folder instead."
  elif (( ${#candidates[@]} > 1 )); then
    hint="
  You may have mounted the folder above your game files. These subfolders have the
  right layout: ${candidates[*]}. Mount the ${COD_LABEL} one itself."
  fi

  hold_indefinitely "The gamefiles mount does not look like ${COD_LABEL}: missing ${missing[*]}.
  Expected at $PLUTAINER_SOURCE_DIR: ${COD_REQUIRED_PATHS}
  Found: ${found}${hint}"
}

# --- Plutonium -------------------------------------------------------------

# Which files each base game needs out of the read-only mount. Everything else
# in the mount is client-side and ignored.
cod_stage_t4() {
  link_files "$PLUTAINER_SOURCE_DIR" "$PLUTAINER_GAMEFILES_DIR" \
    zone binkw32.dll localization.txt cod.bmp codlogo.bmp
  # main/ must stay a real writable dir: cfg symlinks and game logs land there.
  mkdir -p "$PLUTAINER_GAMEFILES_DIR/main"
  link_files "$PLUTAINER_SOURCE_DIR/main" "$PLUTAINER_GAMEFILES_DIR/main" \
    iw_00.iwd iw_14.iwd iw_21.iwd iw_22.iwd iw_24.iwd iw_26.iwd \
    localized_english_iw00.iwd localized_english_iw04.iwd
}

cod_stage_t5() {
  link_files "$PLUTAINER_SOURCE_DIR" "$PLUTAINER_GAMEFILES_DIR" \
    main zone binkw32.dll localization.txt
}

cod_stage_t6() {
  link_files "$PLUTAINER_SOURCE_DIR" "$PLUTAINER_GAMEFILES_DIR" \
    zone binkw32.dll codlogo.bmp
}

cod_stage_iw5() {
  link_files "$PLUTAINER_SOURCE_DIR" "$PLUTAINER_GAMEFILES_DIR" \
    main miles zone binkw32.dll localization.txt mss32.dll
}

cod_update_plutonium() {
  mkdir -p "$PLUTAINER_PLUTONIUM_DIR"
  local marker="$PLUTAINER_PLUTONIUM_DIR/cdn_info.json"

  if [[ -f "$marker" ]] && ! plutainer_flag PLUTAINER_AUTO_UPDATE; then
    echo "Skipping Plutonium update because PLUTAINER_AUTO_UPDATE is set to 'false'."
    return 0
  fi
  if [[ -f "$marker" ]] && cod_plulocity_holds_update; then
    return 0
  fi
  if [[ -f "$marker" ]]; then
    echo "Checking for Plutonium updates..."
  else
    echo "First container run detected. Downloading Plutonium initial files..."
  fi
  /home/plutainer/.plutainer/plutonium-updater --directory "$PLUTAINER_PLUTONIUM_DIR"
}

cod_preflight_plutonium() {
  [[ -n "${PLUTO_SERVER_KEY:-}" ]] || hold_indefinitely \
    "PLUTO_SERVER_KEY is not set. Get a server key from https://platform.plutonium.pw/serverkeys"
}

cod_launch_plutonium() {
  COD_WORKDIR="$PLUTAINER_PLUTONIUM_DIR"
  COD_LAUNCH_CMD=(
    wine bin/plutonium-bootstrapper-win32.exe
    "$GAME_NAME"
    "$PLUTAINER_GAMEFILES_DIR"
    -dedicated
    +set key "${PLUTO_SERVER_KEY}"
    +set net_port "$ACTIVE_PORT"
  )

  # IW5 spells both of these differently to the rest of the family.
  if [[ "$BASE_GAME" == "iw5" ]]; then
    COD_LAUNCH_CMD+=(+set sv_config "$CONFIG_FILE")
  else
    COD_LAUNCH_CMD+=(+exec "$CONFIG_FILE")
  fi

  [[ -n "${PLUTAINER_MOD:-}" ]]    && COD_LAUNCH_CMD+=(+set fs_game "$PLUTAINER_MOD")
  [[ -n "${PLUTO_MAX_CLIENTS:-}" ]] && COD_LAUNCH_CMD+=(+set sv_maxclients "$PLUTO_MAX_CLIENTS")

  # Must come after +exec: the cfg's own rconWhitelistAdd lines are additive,
  # and these entries are what let an admin tool in another container query
  # T5/T6 at all. No-op for the other base games.
  resolve_rcon_whitelist_args
  (( ${#RCON_WHITELIST_ARGS[@]} )) && COD_LAUNCH_CMD+=("${RCON_WHITELIST_ARGS[@]}")

  cod_append_extra_args
  cod_append_map_rotate "$([[ "$BASE_GAME" == "iw5" ]] && echo '+start_map_rotate' || echo '+map_rotate')"
}

# --- IW4x ------------------------------------------------------------------

cod_stage_iw4x() {
  link_files "$PLUTAINER_SOURCE_DIR" "$PLUTAINER_GAMEFILES_DIR" localization.txt

  # The current Steam release ships none of these: it is 64-bit (bink2w64.dll,
  # which the launcher supplies too) and has no usermaps/. Older installs do,
  # and they are still linked when present, but their absence is normal and not
  # worth a warning on every start.
  local f
  for f in usermaps binkw32.dll mss32.dll; do
    [[ -e "$PLUTAINER_SOURCE_DIR/$f" ]] &&
      link_files "$PLUTAINER_SOURCE_DIR" "$PLUTAINER_GAMEFILES_DIR" "$f"
  done

  # Since 1.1.9 (upstream fca48b1e) the launcher refuses to run unless
  # iw4mp.exe is next to it: "no iw4mp.exe in '...'". It is only a marker that
  # this is the MW2 directory (is_regular_file, nothing reads it; upstream's own
  # tests use an empty file), and the server runs iw4x.exe, not iw4mp.exe. The
  # documented mount never listed iw4mp.exe, so a mount without one gets an
  # empty marker rather than every such server breaking on an image update.
  #
  # A link left from a mount that had one dangles once the mount stops having
  # it, and writing the marker through it lands in the read-only mount and kills
  # the start ("iw4mp.exe: Read-only file system"). So drop that link first.
  local marker="$PLUTAINER_GAMEFILES_DIR/iw4mp.exe"
  if [[ -f "$PLUTAINER_SOURCE_DIR/iw4mp.exe" ]]; then
    link_files "$PLUTAINER_SOURCE_DIR" "$PLUTAINER_GAMEFILES_DIR" iw4mp.exe
  else
    [[ -L "$marker" ]] && rm -f "$marker"
    [[ -e "$marker" ]] || : > "$marker"
  fi

  # main/ is mirrored, not linked: IW4x now moves its own files into
  # main/iw4x/x86/ (the launcher's assets archive, then the game's zone
  # conversion on first start), and through a symlinked main/ both writes land
  # in the read-only mount:
  #   [E] exception caught in main: failed to create directory: .../main/iw4x/x
  #   "main/iw4x/x86/html/img" could not be created: Access denied..
  link_dir_contents "$PLUTAINER_SOURCE_DIR" "$PLUTAINER_GAMEFILES_DIR" main

  # userraw/ is the engine config dir, so it must be a real writable directory
  # for the cfg fan-out to land in. A Steam install has none of its own.
  link_dir_contents "$PLUTAINER_SOURCE_DIR" "$PLUTAINER_GAMEFILES_DIR" userraw optional

  # zone/ is split by how the launcher writes, not by who owns the content.
  #
  # Its rawfiles component unpacks release.zip by writing straight through each
  # destination path, so a symlink there — at the directory OR the leaf —
  # resolves into the read-only mount and aborts the whole run:
  #   [E] failed to extract file: zone/patch/iw4_credits_load.ff
  # That also skips sync_dlc and sync_helper and leaves rawfiles unstamped, so
  # every later start fails identically and client updates never apply. The zip
  # covers all of zone/patch/ and zone/zonebuilder/, so neither may be
  # pre-populated. Nothing is lost: its 56 zone/patch entries are a superset of
  # a full MW2 install's 39, and zone/zonebuilder is the same lone file.
  #
  # Every other component stages downloads and renames into place, which
  # replaces a symlink rather than writing through it, so mirroring is safe.
  link_dir_contents "$PLUTAINER_SOURCE_DIR" "$PLUTAINER_GAMEFILES_DIR" zone/english

  # DLC lives in zone/iw4x/x86/dlc/ now, so the host's zone/dlc/ is mirrored
  # there rather than to its own path. A legacy zone/dlc/ is what the game's
  # zone conversion takes over at every start, and it overwrites the launcher's
  # copies with the host's:
  #   replacing "zone/dlc/mp_backlot.ff" to "zone/iw4x/x86/dlc/mp_backlot.ff"
  # Re-mirroring it each start made that a loop: wherever the host's bytes
  # differ from upstream's, the next launcher run fetched the file again, 231 MB
  # per restart. Maps the launcher does not ship (the official MW2 DLC) still
  # arrive through this mirror. Must follow zone/english, which is what turns an
  # older image's zone symlink into a real directory.
  #
  # The current Steam release has no zone/dlc/ and lacks the ten official DLC
  # maps, so it is optional. Measured on a Steam install with the old install's
  # zone/dlc/ added: those 20 fastfiles join the game's 64-bit conversion (147
  # in all, 3.1 GB peak, once) and mp_abandon, mp_trailerpark and mp_storm load.
  link_dir_contents "$PLUTAINER_SOURCE_DIR/zone" "$PLUTAINER_GAMEFILES_DIR/zone/iw4x/x86" dlc optional

  # Volumes from before this carry the old zone/dlc links (per file, or the
  # whole directory from older images still), which the conversion would keep
  # taking over. Only links go; a real file is left for the conversion to
  # migrate once, as it would on a normal install.
  local legacy_dlc="$PLUTAINER_GAMEFILES_DIR/zone/dlc"
  if [[ -L "$legacy_dlc" ]]; then
    rm -f "$legacy_dlc"
  elif [[ -d "$legacy_dlc" ]]; then
    find "$legacy_dlc" -type l -delete
    rmdir --ignore-fail-on-non-empty "$legacy_dlc"
  fi
}

cod_update_iw4x() {
  # The launcher has no --path flag: it canonicalises /proc/self/exe and uses
  # its own directory as the installation root, ignoring cwd. So run a copy from
  # inside the volume — that way the ~800 MB it fetches lands in the bind mount
  # and survives container recreation instead of filling an image layer. It must
  # be a real copy: a symlink canonicalises straight back to .plutainer and
  # reinstates the ephemeral install root.
  local src="/home/plutainer/.plutainer/iw4x-launcher"
  local launcher="$PLUTAINER_GAMEFILES_DIR/iw4x-launcher"

  # Capability check, deliberately not an architecture check, so this clears
  # itself the moment an image ships a working binary again.
  if [[ ! -x "$src" ]]; then
    hold_indefinitely "iw4x-launcher is missing from this image, so PLUTAINER_GAME=iw4x cannot start.
  This image was built for an architecture upstream does not publish a launcher
  binary for, and building it from source failed. Tracked as iw4x/launcher#76.
  Options: run iw4x on an amd64 host, or use a different PLUTAINER_GAME —
  Plutonium (t4/t5/t6/iw5) and Ezz BOIII are unaffected."
  fi

  if [[ ! -f "$launcher" || "$src" -nt "$launcher" ]]; then
    echo "Staging iw4x-launcher into the game directory..."
    cp -f "$src" "$launcher"
    chmod +x "$launcher"
  fi

  local marker="$PLUTAINER_GAMEFILES_DIR/cache/iw4x.db"
  if [[ -f "$marker" ]] && ! plutainer_flag PLUTAINER_AUTO_UPDATE; then
    echo "Skipping iw4x update because PLUTAINER_AUTO_UPDATE is set to 'false'."
    plutainer_warn_beta_skipped
    return 0
  fi
  if [[ -f "$marker" ]]; then
    echo "Checking for iw4x updates..."
  else
    echo "First container run detected. Downloading iw4x initial files..."
  fi

  local -a args=(--skip-launch --no-self-update)
  plutainer_beta_requested && args+=(--prerelease)

  # Don't let a GitHub/CDN outage take a working server down: only a first-run
  # failure (no iw4x.exe yet) is fatal.
  if ! "$launcher" "${args[@]}"; then
    if [[ -f "$PLUTAINER_GAMEFILES_DIR/iw4x.exe" ]]; then
      echo "[WARN] iw4x-launcher failed — starting with the existing install." >&2
    else
      hold_indefinitely "iw4x-launcher failed and no iw4x.exe is present. Check network access to github.com and cdn.iw4x.io, and that the app volume is not mounted 'noexec' (the launcher runs from $PLUTAINER_GAMEFILES_DIR)."
    fi
  fi
}

cod_launch_iw4x() {
  COD_WORKDIR="$PLUTAINER_GAMEFILES_DIR"
  COD_LAUNCH_CMD=(
    wine iw4x.exe
    -dedicated
    -stdout
    +set sv_lanonly "0"
    +set net_port "$ACTIVE_PORT"
    +exec "$CONFIG_FILE"
    +set logfile "1"
    +set party_enable "0"
  )
  [[ -n "${PLUTAINER_MOD:-}" ]]    && COD_LAUNCH_CMD+=(+set fs_game "$PLUTAINER_MOD")
  [[ -n "${IW4X_NET_LOG_IP:-}" ]]  && COD_LAUNCH_CMD+=(+set g_log_add "$IW4X_NET_LOG_IP")
  cod_append_extra_args
  cod_append_map_rotate +map_rotate
}

# --- Ezz BOIII (Black Ops III) ----------------------------------------------

# BOIII keeps its data/ set, plugins and minidumps under %LOCALAPPDATA%\boiii.
# The Wine prefix lives in the image layer, so that directory is linked into the
# volume: anything written there would otherwise vanish on every recreate.
BOIII_APPDATA_DIR="$PLUTAINER_RUNTIME_DIR/boiii"
BOIII_WINE_APPDATA="$HOME/.wine/drive_c/users/$(id -un)/AppData/Local/boiii"

cod_stage_boiii() {
  link_files "$PLUTAINER_SOURCE_DIR" "$PLUTAINER_GAMEFILES_DIR" \
    codlogo.bmp machinecfg steam_api64.dll steamclient64.dll tier0_s64.dll vstdlib_s64.dll

  # BOIII decides it is a dedicated server by checking which executables exist:
  #   is_server = has_flag("dedicated") || (!has_client && has_server)
  # Under Wine, flag detection via GetCommandLineW() can be unreliable, so only
  # the server binary is linked, guaranteeing the fallback path fires.
  if [[ -f "$PLUTAINER_SOURCE_DIR/BlackOps3_UnrankedDedicatedServer.exe" ]]; then
    ln -sf "$PLUTAINER_SOURCE_DIR/BlackOps3_UnrankedDedicatedServer.exe" "$PLUTAINER_GAMEFILES_DIR"/
  elif [[ -f "$PLUTAINER_SOURCE_DIR/BlackOps3.exe" ]]; then
    echo "[WARN] BlackOps3_UnrankedDedicatedServer.exe not found, falling back to BlackOps3.exe" >&2
    ln -sf "$PLUTAINER_SOURCE_DIR/BlackOps3.exe" "$PLUTAINER_GAMEFILES_DIR"/
  fi

  # zone/ is the engine config dir, so real dir + symlinked contents.
  link_dir_contents "$PLUTAINER_SOURCE_DIR" "$PLUTAINER_GAMEFILES_DIR" zone

  # Workshop maps, if the user mounted any. Optional and usually absent, so it
  # is tested rather than left to link_dir_contents' warning — and mirrored
  # rather than symlinked at the top level so a map can also be dropped
  # straight into the volume. Mirrored into app/usermaps, which the engine's
  # usermaps/ links to (COD_USER_DIRS); mirroring through that link instead
  # would have link_dir_contents replace it with a real directory. If the user
  # kept the engine path (a bind mount, say), mirror there as v2 did.
  if [[ -d "$PLUTAINER_SOURCE_DIR/usermaps" ]]; then
    if [[ -L "$PLUTAINER_GAMEFILES_DIR/usermaps" ]]; then
      link_dir_contents "$PLUTAINER_SOURCE_DIR" "$PLUTAINER_APP_DIR" usermaps
    else
      link_dir_contents "$PLUTAINER_SOURCE_DIR" "$PLUTAINER_GAMEFILES_DIR" usermaps
    fi
  fi

  mkdir -p "$BOIII_APPDATA_DIR" "$(dirname "$BOIII_WINE_APPDATA")"
  rm -rf "$BOIII_WINE_APPDATA"
  ln -s "$BOIII_APPDATA_DIR" "$BOIII_WINE_APPDATA"
}

cod_update_boiii() {
  local exe="$PLUTAINER_GAMEFILES_DIR/boiii.exe"
  local ui="$BOIII_APPDATA_DIR/data/launcher/main.html"
  if [[ -f "$exe" && -f "$ui" ]] && ! plutainer_flag PLUTAINER_AUTO_UPDATE; then
    echo "Skipping BOIII update because PLUTAINER_AUTO_UPDATE is set to 'false'."
    plutainer_warn_beta_skipped
    return 0
  fi
  if [[ -f "$exe" ]]; then
    echo "Checking for BOIII updates..."
  else
    echo "First container run detected. Downloading BOIII... This may take a moment."
  fi

  # boiii.exe and data/ both come from BOIII's own update manifest for the
  # channel, matched on sha1 (see sync-boiii.py for why not a timestamp). The
  # data/ set is not optional for a server: only the client updater fetches it,
  # and a dedicated server never runs that. Note that this replaces boiii.exe,
  # so a hand-built binary in the volume needs PLUTAINER_AUTO_UPDATE=false to
  # survive a restart.
  local -a args=("$BOIII_APPDATA_DIR" --channel "$(cod_boiii_channel)")
  if [[ ! -f "$exe" ]] || plutainer_flag PLUTAINER_AUTO_UPDATE; then
    args+=(--exe-dir "$PLUTAINER_GAMEFILES_DIR")
  fi
  python3 "$PLUTAINER_ROOT/sync-boiii.py" "${args[@]}" \
    || echo "[WARN] Could not update BOIII from r2.ezz.lol." >&2
}

cod_boiii_channel() {
  if plutainer_beta_requested; then echo beta; else echo stable; fi
}

cod_validate_boiii() {
  [[ -f "$PLUTAINER_GAMEFILES_DIR/boiii.exe" ]] \
    || hold_indefinitely "boiii.exe is missing from $PLUTAINER_GAMEFILES_DIR and could not be downloaded from r2.ezz.lol."

  # BOIII refuses to start without its launcher page, even as a server, and
  # blames the network when it does. Without the rest of data/ it would start
  # and then report every dvar as a hash, so no map would ever be visible.
  [[ -f "$BOIII_APPDATA_DIR/data/launcher/main.html" ]] \
    || hold_indefinitely "BOIII's data files are missing from $BOIII_APPDATA_DIR/data and could not be
downloaded. A dedicated server needs them as much as a client does.

Check that this container can reach r2.ezz.lol, then restart it."
}

cod_launch_boiii() {
  COD_WORKDIR="$PLUTAINER_GAMEFILES_DIR"

  # `-headless` is what removes the X dependency: BOIII's console component
  # builds a real Win32 console *window* unless it is headless, and under Wine
  # with no display the process hangs on window creation
  # ("nodrv_CreateWindow") and never binds its port. `-quiet-crash` suppresses
  # the crash dialog, which nothing in a container can dismiss.
  COD_LAUNCH_CMD=(
    wine boiii.exe
    -headless
    -dedicated
    -quiet-crash
  )

  # The Unranked Dedicated Server package ships no sound banks (no zone/snd),
  # and BOIII treats the first bank that fails to load as fatal. Measured on
  # mp_biodome: "sound bank ... failed to load", exit 139. -nosnd is BOIII's own
  # switch for exactly this; a server plays no sound either way.
  if [[ ! -d "$PLUTAINER_SOURCE_DIR/zone/snd" ]]; then
    COD_LAUNCH_CMD+=(-nosnd)
  fi

  # BOIII ships its own updater, which is separate from the download above and
  # runs inside the game. PLUTAINER_AUTO_UPDATE=false turns off both halves
  # rather than only the one Plutainer controls.
  #
  # On the beta channel it is always off. That updater follows the stable
  # manifest unless BOIII's own -beta flag is passed, so it would replace the
  # beta exe with the stable one. And -beta is not usable here: it downloads
  # versions/boiii-beta.exe, starts it in a new console and exits, which ends
  # launch_game while the real server carries on orphaned.
  if ! plutainer_flag PLUTAINER_AUTO_UPDATE || plutainer_beta_requested; then
    COD_LAUNCH_CMD+=(-noupdate)
  fi

  COD_LAUNCH_CMD+=(
    +set fs_game "${PLUTAINER_MOD:-}"
    +set net_port "$ACTIVE_PORT"
    +set logfile "2"
  )

  COD_LAUNCH_CMD+=(+exec "$CONFIG_FILE")
  cod_append_extra_args

  # No +map_rotate, deliberately, and PLUTAINER_MAP_ROTATE does not apply. The
  # first map is loaded by BOIII's bundled lobby script
  # (data/lobby_scripts/server_lobby_selector, from sync-boiii.py): it hosts the lobby that
  # sv_lobby_mode names and, with sv_skip_lobby 1, launches the first entry of
  # sv_maprotation. A map_rotate at launch fires before that lobby exists, so
  # the engine is still in multiplayer mode: a zm_ map then loads mp_common and
  # dies on perklistitemfactory.lua. T7x does exactly the same, which is why
  # it was never given the argument.
}

# --- CoD4x -----------------------------------------------------------------

COD4X_ASSET_DIR="/home/plutainer/.plutainer/cod4x"
COD4X_BINARY="cod4x18_dedrun"

cod_stage_cod4x() {
  # main/ and zone/english/ must stay writable real directories: cfg symlinks
  # and games_mp.log land in main/, and CoD4x's patch fastfiles are placed
  # alongside the stock ones in zone/english/.
  link_dir_contents "$PLUTAINER_SOURCE_DIR" "$PLUTAINER_GAMEFILES_DIR" main
  link_dir_contents "$PLUTAINER_SOURCE_DIR" "$PLUTAINER_GAMEFILES_DIR" zone/english
}

cod_update_cod4x() {
  [[ -x "$COD4X_ASSET_DIR/$COD4X_BINARY" ]] || hold_indefinitely \
    "CoD4x is not available in this image (no ${COD4X_BINARY}).
  Upstream publishes a 32-bit x86 Linux binary only, so CoD4x cannot run on this
  architecture. Plutonium, IW4x and Ezz BOIII titles are unaffected."

  local dest="$PLUTAINER_GAMEFILES_DIR/$COD4X_BINARY"

  # Copied, not symlinked: CoD4x ships a self-updater that rewrites the binary
  # in place, which would fail against a read-only image layer. Living in the
  # volume also means an updated build survives container recreation.
  if [[ ! -f "$dest" ]]; then
    echo "First container run detected. Staging CoD4x server binary..."
    cp "$COD4X_ASSET_DIR/$COD4X_BINARY" "$dest"
    chmod +x "$dest"
  elif plutainer_flag PLUTAINER_AUTO_UPDATE; then
    # Only refresh when the image ships something newer; never clobber a build
    # the self-updater fetched.
    if [[ "$COD4X_ASSET_DIR/$COD4X_BINARY" -nt "$dest" ]]; then
      echo "Image ships a newer CoD4x binary — updating."
      cp "$COD4X_ASSET_DIR/$COD4X_BINARY" "$dest"
      chmod +x "$dest"
    fi
  fi

  # CoD4x's own fastfiles and iwd, which a stock CoD4 install lacks. The server
  # refuses to load a map without cod4x_patchv2. cp -n: a user-supplied or
  # self-updated copy always wins.
  cp -n "$COD4X_ASSET_DIR"/zone/english/*.ff "$PLUTAINER_GAMEFILES_DIR/zone/english/" 2>/dev/null || true
  cp -n "$COD4X_ASSET_DIR"/main/*.iwd        "$PLUTAINER_GAMEFILES_DIR/main/"         2>/dev/null || true

  # Steam, which player ids come from. Loaded from the server's own directory.
  cp -n "$COD4X_ASSET_DIR"/steam*.so         "$PLUTAINER_GAMEFILES_DIR/"              2>/dev/null || true
}

cod_launch_cod4x() {
  COD_WORKDIR="$PLUTAINER_GAMEFILES_DIR"
  # `dedicated 2` is a public (master-listed) server; `1` is LAN.
  COD_LAUNCH_CMD=(
    "./$COD4X_BINARY"
    +set dedicated "${PLUTAINER_DEDICATED:-2}"
    +set net_port "$ACTIVE_PORT"
    +set fs_homepath "$PLUTAINER_GAMEFILES_DIR"
  )

  # CoD4x authorises servers against its master. Without a token from cod4x.ovh,
  # -1 disables the check so the server still boots; a real token gets it listed.
  if [[ -n "${PLUTAINER_COD4X_AUTH_TOKEN:-}" ]]; then
    COD_LAUNCH_CMD+=(+set sv_authtoken "$PLUTAINER_COD4X_AUTH_TOKEN")
  else
    COD_LAUNCH_CMD+=(+set sv_authorizemode "${PLUTAINER_COD4X_AUTHORIZE_MODE:--1}")
  fi

  # CoD4x fixes the number of slots before it reads any config: the cfg's own
  # line only logs "sv_maxclients is write protected", and the server runs with
  # the default 16. So take it from there, for the setting to do what it says.
  # Ahead of the extra args, which win.
  local slots
  slots="$(sed -nE 's/^[[:space:]]*(set[as]?[[:space:]]+)?sv_maxclients[[:space:]]+"?([0-9]+).*/\2/Ip' "$CONFIG_SOT_DIR/$CONFIG_FILE" 2>/dev/null | tail -n 1 || true)"
  [[ -n "$slots" ]] && COD_LAUNCH_CMD+=(+set sv_maxclients "$slots")

  [[ -n "${PLUTAINER_MOD:-}" ]] && COD_LAUNCH_CMD+=(+set fs_game "$PLUTAINER_MOD")
  COD_LAUNCH_CMD+=(+exec "$CONFIG_FILE")

  # CoD4x loads only the plugins it is told to. Skipped if the cfg already does.
  if [[ -n "${PLULOCITY_SECRET:-}" ]] \
      && ! grep -qiE '^[[:space:]]*loadPlugin[[:space:]]+"?plulocity-agent' "$CONFIG_SOT_DIR/$CONFIG_FILE" 2>/dev/null; then
    COD_LAUNCH_CMD+=(+loadPlugin plulocity-agent)
  fi

  cod_append_extra_args
  cod_append_map_rotate +map_rotate
}

# --- Plulocity ---------------------------------------------------------------
#
# Plulocity (https://github.com/Ayymoss/Plulocity) is a proxy that joins several
# servers into one network. Each server behind it runs an agent, a library the
# game loads. The proxy has them, and hands this server the one for its game at
# every start, so a new agent only takes an update of the proxy, not of this
# image. Only a server with PLULOCITY_SECRET set asks for one: it is native code
# inside the game, tied to exact game builds, so it must not be able to affect
# anyone who does not use it.

# What the proxy handed over last: the agent, and which builds agents work with.
PLULOCITY_AGENTS_DIR="$PLUTAINER_RUNTIME_DIR/.plulocity"

# How long to wait for the proxy with an agent from an earlier start at hand.
PLULOCITY_PATIENCE=15

# Where each engine loads it from, relative to the volume's runtime/. IW4x has no
# plugins, so there it takes the name of a Windows library the game imports.
cod_plulocity_agent_path() {
  case "$COD_ENGINE" in
    plutonium) echo "plutonium/plugins/plulocity-agent.dll" ;;
    ezz)       echo "gamefiles/boiii/plugins/plulocity-agent.dll" ;;
    cod4x)     echo "gamefiles/plugins/plulocity-agent.so" ;;
    iw4x)      echo "gamefiles/powrprof.dll" ;;
  esac
}

# Gets the agent from the proxy. Before the update step, which needs to know what
# builds it works with. With none from an earlier start, it waits for as long as
# it takes: this server is only reachable through the proxy, and the game would
# have to be started again to load an agent that came later.
cod_receive_plulocity_agent() {
  [[ -n "${PLULOCITY_SECRET:-}" ]] || return 0
  if [[ ! "${PLULOCITY_AGENT_PORT:-}" =~ ^[0-9]+$ ]]; then
    echo "[WARN] PLULOCITY_SECRET is set but PLULOCITY_AGENT_PORT is not a port, so the proxy cannot reach this server." >&2
    return 0
  fi
  cod_plulocity_agent_is_users && return 0

  local patience=0 rc=0
  if cod_plulocity_has_agent; then
    patience="$PLULOCITY_PATIENCE"
    echo "[INFO] Plulocity agent: asking the proxy for it..."
  else
    echo "[INFO] Plulocity agent: waiting for the proxy to hand it over. The server starts once it has..."
  fi
  python3 /home/plutainer/.plutainer/receive-agent.py \
    "$PLULOCITY_AGENT_PORT" "$GAME_NAME" "$PLULOCITY_AGENTS_DIR" "$patience" || rc=$?
  if (( rc != 0 )) && cod_plulocity_has_agent; then
    echo "[WARN] Plulocity agent: the proxy did not hand one over; using the one from an earlier start." >&2
  fi
}

# Whether there is one for this game, which the volume may have changed since.
cod_plulocity_has_agent() {
  [[ -f "$PLULOCITY_AGENTS_DIR/$(basename "$(cod_plulocity_agent_path)")" \
    && "$(cat "$PLULOCITY_AGENTS_DIR/GAME" 2>/dev/null)" == "$GAME_NAME" ]]
}

# Whether to stay on the installed Plutonium: this server is behind the proxy, its
# game is a build the proxy's agent works with, and the update's is not. Updating
# would take it out of the network until there is a newer agent.
#
# Plutonium names every file's SHA-1 before anything is downloaded. If it cannot
# be asked, or the proxy did not say what its agents know, nothing is held back.
PLUTONIUM_MANIFEST_URL="https://cdn.plutoniummod.com/updater/prod/info.json"

cod_plulocity_holds_update() {
  local builds="$PLULOCITY_AGENTS_DIR/BUILDS" file="games/${GAME_NAME}.exe" installed offered
  [[ -n "${PLULOCITY_SECRET:-}" && -f "$builds" && -f "$PLUTAINER_PLUTONIUM_DIR/$file" ]] || return 1
  # With an agent of their own, the user knows better than this list.
  cod_plulocity_agent_is_users && return 1

  installed="$(sha1sum < "$PLUTAINER_PLUTONIUM_DIR/$file" | cut -d' ' -f1)"
  cod_plulocity_knows "$builds" "$file" "$installed" || return 1
  offered="$(curl -fsS --max-time 20 "$PLUTONIUM_MANIFEST_URL" 2>/dev/null \
    | jq -r --arg file "$file" '.files[] | select(.name == $file) | .hash' 2>/dev/null)" || return 1
  [[ -n "$offered" ]] || return 1
  cod_plulocity_knows "$builds" "$file" "$offered" && return 1

  echo "[WARN] Holding back a Plutonium update: it changes ${GAME_NAME}.exe, and Plulocity's agent does not work with" >&2
  echo "[WARN]   the new one yet. Update the proxy and restart this server to get both. Until then it stays on its" >&2
  echo "[WARN]   version, which updated players may not be able to join." >&2
}

cod_plulocity_knows() {
  grep -qiE "^need ${GAME_NAME} plutonium ${2//./\\.} ${3}\$" "$1"
}

# A file in the agent's place that Plutainer did not put there.
cod_plulocity_agent_is_users() {
  local dest record="$PLUTAINER_RUNTIME_DIR/.plulocity-agent"
  dest="$PLUTAINER_RUNTIME_DIR/$(cod_plulocity_agent_path)"
  [[ -f "$dest" ]] || return 1
  [[ ! -f "$record" || "$(sha256sum < "$dest" | cut -d' ' -f1)" != "$(< "$record")" ]]
}

# Installs, updates or removes the agent. Never holds: without it the server
# still runs, only not behind the proxy.
#
# The checksum of what was installed is kept, and only a file that still has it
# is replaced or removed. Anything else was put there by the user.
cod_sync_plulocity_agent() {
  local rel dest src record="$PLUTAINER_RUNTIME_DIR/.plulocity-agent" present="" installed="" shipped
  rel="$(cod_plulocity_agent_path)"
  dest="$PLUTAINER_RUNTIME_DIR/$rel"
  src="$PLULOCITY_AGENTS_DIR/$(basename "$rel")"
  [[ -f "$dest" ]]   && present="$(sha256sum < "$dest" | cut -d' ' -f1)"
  [[ -f "$record" ]] && installed="$(< "$record")"

  if [[ -z "${PLULOCITY_SECRET:-}" ]]; then
    if [[ -n "$present" && "$present" == "$installed" ]]; then
      rm -f "$dest" || { echo "[WARN] Could not remove the Plulocity agent, $dest." >&2; return 0; }
      echo "[INFO] PLULOCITY_SECRET is not set; removed the Plulocity agent (runtime/$rel)."
    fi
    rm -f "$record" || true
    rm -rf "$PLULOCITY_AGENTS_DIR" || true
    return 0
  fi

  if [[ -n "$present" && "$present" != "$installed" ]] && ! cmp -s "$src" "$dest"; then
    echo "[INFO] Plulocity agent: using your own runtime/$rel. Delete it to get the proxy's."
    return 0
  fi
  if ! cod_plulocity_has_agent; then
    echo "[WARN] There is no Plulocity agent for ${GAME_NAME}; the server runs without it." >&2
    return 0
  fi

  shipped="$(sha256sum < "$src" | cut -d' ' -f1)"
  if [[ "$present" != "$shipped" ]]; then
    { mkdir -p "$(dirname "$dest")" && cp -f "$src" "$dest"; } \
      || { echo "[WARN] Could not install the Plulocity agent as $dest." >&2; return 0; }
  fi
  echo "$shipped" > "$record" || true
  echo "[INFO] Plulocity agent $(cat "$PLULOCITY_AGENTS_DIR/VERSION" 2>/dev/null || true): runtime/$rel"
  echo "[INFO]   sha256 $shipped, source https://github.com/Ayymoss/Plulocity"
}

# What makes the game load it, for the two that do not look for plugins
# themselves. Runs before the launch hook.
cod_enable_plulocity_agent() {
  [[ -n "${PLULOCITY_SECRET:-}" && "$COD_ENGINE" == iw4x ]] || return 0
  # Wine otherwise prefers its own library of that name.
  [[ "${WINEDLLOVERRIDES:-}" == *powrprof* ]] \
    || export WINEDLLOVERRIDES="${WINEDLLOVERRIDES:+$WINEDLLOVERRIDES;}powrprof=n,b"
}

# --- shared launch-argument helpers ----------------------------------------

# A `-flag` appended after the `+` block is silently eaten by the command
# before it, because the engine's console parser reads everything up to the
# next `+` as arguments to that command. Measured: PLUTAINER_EXTRA_ARGS
# "-prime-first-spawn" produced
#
#   ... +exec server_zm.cfg -prime-first-spawn +map_rotate
#
# so the server ran `exec "server_zm.cfg -prime-first-spawn"`, which fails.
# It then started with no config at all — no rcon password, no map rotation,
# sitting in a default lobby — while the config file on disk was perfectly
# correct, which is about as misleading as a failure gets.
#
# So extras are split: engine flags go in front of the `+` block where the
# engine reads them, console commands stay at the end where they belong. A
# value following a flag travels with it (`-foo bar`), and anything before the
# first `+` in COD_LAUNCH_CMD is the executable and this engine's own flags.
cod_append_extra_args() {
  [[ -n "${PLUTAINER_EXTRA_ARGS:-}" ]] || return 0

  # Intentionally word-split: users pass several arguments in one variable.
  # shellcheck disable=SC2206
  local -a extras=( ${PLUTAINER_EXTRA_ARGS} )
  local -a flag_args=() cmd_args=()
  local arg in_flag=""

  for arg in "${extras[@]}"; do
    case "$arg" in
      -*) in_flag="yes"; flag_args+=("$arg") ;;
      +*) in_flag="";    cmd_args+=("$arg")  ;;
      *)  if [[ -n "$in_flag" ]]; then flag_args+=("$arg"); else cmd_args+=("$arg"); fi ;;
    esac
  done

  if (( ${#flag_args[@]} )); then
    local -a head=() tail=()
    local seen_plus=""
    for arg in "${COD_LAUNCH_CMD[@]}"; do
      if [[ -z "$seen_plus" && "$arg" == +* ]]; then
        seen_plus="yes"
      fi
      if [[ -n "$seen_plus" ]]; then tail+=("$arg"); else head+=("$arg"); fi
    done
    COD_LAUNCH_CMD=( "${head[@]}" "${flag_args[@]}" ${tail[@]+"${tail[@]}"} )
  fi

  (( ${#cmd_args[@]} )) && COD_LAUNCH_CMD+=( "${cmd_args[@]}" )
  return 0
}

# Opt-out. An unconditional map-rotate argument overrides playlist- or
# cfg-driven map selection, which some setups want.
# Args: <the argument this engine uses>
cod_append_map_rotate() {
  plutainer_flag PLUTAINER_MAP_ROTATE || return 0
  COD_LAUNCH_CMD+=("$1")
}

#!/bin/bash
#
# The `cod` family: Quake-derived servers Plutainer installs and runs itself —
# Plutonium (T4/T5/T6/IW5), IW4x, Ezz BOIII, CoD4x, and Activision's own servers
# for Call of Duty, United Offensive and Call of Duty 2.
#
# One entry script (games/codentry.sh) serves every game here; what differs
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
#   - Wine, except CoD4x, CoD1, UO and CoD2 (native 32-bit Linux binaries)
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
  echo "[WARN] Could not parse ${COD_RCON_CVAR} from ${CONFIG_PATH}." >&2
  echo "  Healthcheck and rcon-cli will not work until this is set." >&2
  echo "  Expected format in your cfg file:" >&2
  echo "    set ${COD_RCON_CVAR} \"your_password_here\"" >&2
  echo "  Single quotes and unquoted values are accepted; commented (//) lines are ignored." >&2
  echo "  Do NOT set ${COD_RCON_CVAR} via PLUTAINER_EXTRA_ARGS — Plutainer cannot read it back." >&2
}

# Extract the RCON password from the user's config file. Handles:
#   set  rcon_password "value"      (double-quoted, default)
#   seta rcon_password 'value'      (single-quoted)
#   set  rcon_password value        (unquoted; value is first token)
#   rcon_password "value"           (bare; T6/T7 community cfgs do this)
# Strips line comments (//...) before searching. Picks the last uncommented
# match, in case the cfg overrides itself.
# The name is COD_RCON_CVAR, which is rcon_password for all but CoD1 and UO.
# Sets RCON_PASSWORD on success; returns 1 + warning on failure.
extract_rcon_password() {
  RCON_PASSWORD=""
  if [[ ! -f "${CONFIG_PATH}" ]]; then
    echo "[WARN] Config file not found at ${CONFIG_PATH} — cannot extract ${COD_RCON_CVAR}." >&2
    return 1
  fi

  local line
  line=$(sed -e 's|//.*$||' "${CONFIG_PATH}" \
    | grep -iE "^[[:space:]]*(set[a]?[[:space:]]+)?${COD_RCON_CVAR}[[:space:]]+" \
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
  result=$(RCON_TARGET="$target" RCON_DESIRED="$desired" RCON_CVAR="$COD_RCON_CVAR" python3 - <<'PY'
import os
import re
import sys

path = os.environ['RCON_TARGET']
desired = os.environ['RCON_DESIRED']
cvar = os.environ['RCON_CVAR']

with open(path, 'r', encoding='utf-8', errors='surrogateescape') as fh:
    lines = fh.read().split('\n')

# Same forms extract_rcon_password() reads back, so a value written here is
# always one it can find again.
pattern = re.compile(
    r'^(?P<lead>\s*(?:set[a]?\s+)?' + cvar + r'\s+)'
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
        'set %s %s' % (cvar, replacement),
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
    echo "[INFO] ${COD_RCON_CVAR} set from PLUTAINER_RCON_PASSWORD (${#desired} chars) in ${CONFIG_FILE}."
  else
    echo "[INFO] ${COD_RCON_CVAR} in ${CONFIG_FILE} already matches PLUTAINER_RCON_PASSWORD."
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
#   COD_ENGINE            plutonium | iw4x | ezz | cod4x | activision
#   BASE_GAME             t4 | t5 | t6 | iw5 | iw4x | boiii | cod4x |
#                         cod1 | coduo | cod2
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
COD_GAMES=(t4mp t4sp t5mp t5sp t6mp t6zm iw5mp iw4x boiii cod4x
           cod1 coduo cod2 cod2x)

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
  # 1 when those paths may differ in case: Steam ships CoD1 with Main/, other
  # installs have main/, and the stage hook takes either.
  COD_PATHS_NOCASE=""
  # The directories of paks the activision hooks mirror and read.
  COD_PAK_DIRS=""
  # The config's name for the RCON password. CoD1 and UO spell it as Quake 3 did
  # and ignore the later rcon_password.
  COD_RCON_CVAR="rcon_password"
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
    cod1|coduo|cod2|cod2x)
      # dedicated.cfg, not server.cfg: CoD1's pak0.pk3 has a server.cfg of its
      # own, and the engine prefers it (cod_validate_activision).
      COD_ENGINE="activision"; BASE_GAME="$game"; COD_DEFAULT_PORT=28960
      COD_DEFAULT_CONFIG="dedicated.cfg"
      COD_REQUIRED_PATHS="main/pak0.pk3"; COD_PATHS_NOCASE=1; COD_PAK_DIRS="main"
      COD_USER_DIRS="$PLUTAINER_GAMEFILES_DIR/mods=mods"
      COD_SEED_KEY="$game"; COD_SEED_ASSET_ROOT="$PLUTAINER_GAMEFILES_DIR"
      COD_SEED_CFG_ROOT="main"
      ENGINE_CONFIG_DIR="$PLUTAINER_GAMEFILES_DIR/main"
      case "$game" in
        cod1)  COD_LABEL="Call of Duty (1.5)"
               COD_RCON_CVAR="rconPassword" ;;
        coduo) COD_LABEL="Call of Duty: United Offensive (1.51)"
               COD_RCON_CVAR="rconPassword"
               COD_REQUIRED_PATHS="main/pak0.pk3 uo/pakuo00.pk3"; COD_PAK_DIRS="main uo"
               COD_SEED_CFG_ROOT="uo"
               ENGINE_CONFIG_DIR="$PLUTAINER_GAMEFILES_DIR/uo" ;;
        cod2)  COD_LABEL="Call of Duty 2 (1.3)"
               COD_REQUIRED_PATHS="main/iw_00.iwd" ;;
        cod2x) COD_LABEL="CoD2x (Call of Duty 2)"; BASE_GAME="cod2"
               COD_REQUIRED_PATHS="main/iw_00.iwd" ;;
      esac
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
    cod4x|activision) MOD_CONFIG_DIR="$PLUTAINER_GAMEFILES_DIR/$PLUTAINER_MOD" ;;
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
# Whether <dir>/<path> exists, ignoring case where the table says to.
cod_has_path() {
  if [[ -n "$COD_PATHS_NOCASE" ]]; then
    [[ -n "$(cod_find_nocase "$1" "$2")" ]]
  else
    [[ -e "$1/$2" ]]
  fi
}

# Print <dir>/<path> as it is spelt on disk, ignoring case, or nothing. An exact
# match wins at each level.
cod_find_nocase() {
  local at="$1" part next
  local -a parts
  IFS=/ read -ra parts <<< "$2"
  for part in "${parts[@]}"; do
    next="$at/$part"
    [[ -e "$next" ]] || next="$(find "$at" -mindepth 1 -maxdepth 1 -iname "$part" -print -quit 2>/dev/null)"
    [[ -n "$next" ]] || return 0
    at="$next"
  done
  echo "$at"
}

cod_check_gamefiles() {
  [[ -n "$COD_REQUIRED_PATHS" ]] || return 0
  local p missing=()
  for p in $COD_REQUIRED_PATHS; do
    cod_has_path "$PLUTAINER_SOURCE_DIR" "$p" || missing+=("$p")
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
      cod_has_path "${sub%/}" "$p" || { ok=false; break; }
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
  if [[ -n "${PLULOCITY_PROXY:-}" ]] \
      && ! grep -qiE '^[[:space:]]*loadPlugin[[:space:]]+"?plulocity-agent' "$CONFIG_SOT_DIR/$CONFIG_FILE" 2>/dev/null; then
    COD_LAUNCH_CMD+=(+loadPlugin plulocity-agent)
  fi

  cod_append_extra_args
  cod_append_map_rotate +map_rotate
}

# --- Activision's own servers: CoD1, United Offensive, CoD2 -------------------
#
# Native 32-bit Linux binaries from 2005/2006 that never update, so they run
# straight from the image and nothing about them is kept in the volume. What
# differs between the games is the binary, the add-on preloaded into it and,
# for UO, a second game directory.

ACTIVISION_DIR="/home/plutainer/.plutainer/activision"

# Pinned like the image's binaries; after that CoD2x's own updater takes over.
COD2X_REF="1.4.6.8"
COD2X_SHA256="f16fecc3e1be1aa33adecd2735ad24b1ad1329c46c4512e85af166fa835f965f"
COD2X_LIB="$PLUTAINER_GAMEFILES_DIR/libCoD2x.so"

cod_stage_activision() {
  local dir src
  for dir in $COD_PAK_DIRS; do
    src="$(cod_find_nocase "$PLUTAINER_SOURCE_DIR" "$dir")"
    activision_link_paks "$src" "$PLUTAINER_GAMEFILES_DIR/$dir"
  done

  src="$(cod_find_nocase "$PLUTAINER_SOURCE_DIR" localization.txt)"
  if [[ -n "$src" ]]; then
    ln -sfn "$src" "$PLUTAINER_GAMEFILES_DIR/localization.txt"
  else
    echo "[WARN] missing $PLUTAINER_SOURCE_DIR/localization.txt" >&2
  fi

  # The last pak each game's final patch brought. Without it this is an older
  # version's files, and a pure server refuses every up-to-date player.
  local newest
  case "$BASE_GAME" in
    cod1)  newest="main/pakb.pk3" ;;
    coduo) newest="uo/pakuo07.pk3" ;;
    cod2)  newest="main/iw_15.iwd" ;;
  esac
  [[ -e "$PLUTAINER_GAMEFILES_DIR/$newest" ]] || echo \
    "[WARN] $newest is missing: these do not look like fully patched ${COD_LABEL} files, so players may be refused." >&2
}

# Mirror a game directory's paks, and only those, into a real directory. The
# rest of a Windows install's main/ is of no use to a server and some of it
# would do harm: a games_mp.log link would send the server's log into the
# read-only mount.
#
# CoD2x's own iwd is never taken from the mount. The game's folder has one once
# a player installed CoD2x there, and on a stock server it would join the
# checksum list that every client has to match. A cod2x server writes its own.
# Args: <source dir> <destination dir>
activision_link_paks() {
  local src="$1" dest="$2" f name
  [[ -L "$dest" ]] && rm -f "$dest"
  mkdir -p "$dest"
  while IFS= read -r -d '' f; do
    name="$(basename "$f")"
    [[ "${name,,}" == iw_cod2x* ]] && continue
    [[ -e "$dest/$name" && ! -L "$dest/$name" ]] && continue
    ln -sfn "$f" "$dest/$name"
  done < <(find "$src" -mindepth 1 -maxdepth 1 \( -iname '*.pk3' -o -iname '*.iwd' \) -print0)
  find "$dest" -maxdepth 1 -xtype l ! -name '*.cfg' -delete 2>/dev/null || true
}

activision_binary() {
  case "$BASE_GAME" in
    cod1)  echo "$ACTIVISION_DIR/cod1/cod_lnxded" ;;
    coduo) echo "$ACTIVISION_DIR/coduo/coduo_lnxded" ;;
    cod2)  echo "$ACTIVISION_DIR/cod2/cod2_lnxded" ;;
  esac
}

# Nothing to download. The game code of CoD1 and UO is a library the server
# loads from its game directory; CoD2 has it built in.
cod_update_activision() {
  [[ -x "$(activision_binary)" ]] || hold_indefinitely \
    "The ${COD_LABEL} server is not available in this image.
  Activision published a 32-bit x86 Linux binary only, so it cannot run on any
  other architecture."

  # With a mod, the library is loaded from the mod's folder and nowhere else, and
  # mods do not bring it: without a copy there the server stops with "failed
  # dlopen() completely".
  #
  # Copied, not linked: vcodlib finds the library by looking for this path in
  # /proc/self/maps, which shows a link's target instead. It then crashed the
  # server with signal 11 on the first map.
  case "$BASE_GAME" in
    cod1)  activision_copy cod1/game.mp.i386.so main ;;
    coduo) activision_copy cod1/game.mp.i386.so main
           activision_copy coduo/game.mp.uo.i386.so uo ;;
  esac
  if [[ -n "${PLUTAINER_MOD:-}" ]]; then
    case "$BASE_GAME" in
      cod1)  activision_copy cod1/game.mp.i386.so "$PLUTAINER_MOD" keep ;;
      coduo) activision_copy coduo/game.mp.uo.i386.so "$PLUTAINER_MOD" keep ;;
    esac
  fi
  case "$BASE_GAME" in
    # Left by a cod2x server on the same volume: see activision_link_paks.
    cod2)  rm -f "$PLUTAINER_GAMEFILES_DIR"/main/iw_CoD2x*.iwd ;;
  esac
}

# Args: <file under ACTIVISION_DIR> <directory under gamefiles> [keep: leave a
#       different file alone, for a mod that does bring its own]
activision_copy() {
  local dest="$PLUTAINER_GAMEFILES_DIR/$2/$(basename "$1")"
  [[ "${3:-}" == keep && -e "$dest" ]] && return 0
  mkdir -p "$(dirname "$dest")"
  cmp -s "$ACTIVISION_DIR/$1" "$dest" && [[ ! -L "$dest" ]] && return 0
  rm -f "$dest"
  cp "$ACTIVISION_DIR/$1" "$dest"
}

# CoD2x replaces its own library in place, so unlike the rest it lives in the
# volume. The first copy is fetched here because its repository states no
# licence and the image therefore does not carry it.
cod_update_cod2x() {
  cod_update_activision
  [[ -f "$COD2X_LIB" ]] && return 0

  echo "First container run detected. Downloading CoD2x ${COD2X_REF}..."
  local url="https://github.com/callofduty2x/CoD2x/releases/download/v${COD2X_REF}/CoD2x_${COD2X_REF}_linux.zip"
  local tmp="$PLUTAINER_RUNTIME_DIR/.cod2x-download"
  rm -rf "$tmp"; mkdir -p "$tmp"
  if curl -fsSL --retry 3 --connect-timeout 15 -o "$tmp/cod2x.zip" "$url" \
      && echo "$COD2X_SHA256  $tmp/cod2x.zip" | sha256sum -c --quiet - \
      && unzip -q -j -o "$tmp/cod2x.zip" '*libCoD2x.so' -d "$tmp"; then
    mv -f "$tmp/libCoD2x.so" "$COD2X_LIB"
  fi
  rm -rf "$tmp"
  [[ -f "$COD2X_LIB" ]] || hold_indefinitely "CoD2x could not be downloaded from github.com, or did not match its checksum.
  Check that this container can reach github.com, then restart it. PLUTAINER_GAME=cod2
  needs no download and accepts CoD2x players too."
}

# These engines read a config inside a pak before the file of the same name on
# disk. CoD1's pak0.pk3 has a server.cfg, so a user's own would be ignored
# without a word and the server would run as "CoDHost" with no RCON password.
cod_validate_activision() {
  # These three load a library from the volume (see cod_update_activision).
  if [[ "$GAME_NAME" != cod2 && ",$(findmnt -no OPTIONS -T "$PLUTAINER_GAMEFILES_DIR" 2>/dev/null)," == *,noexec,* ]]; then
    hold_indefinitely "The app volume is mounted 'noexec', and ${COD_LABEL} loads part of its server from there.
  Put the volume on a filesystem that allows it, or remount without noexec."
  fi

  local dir hits
  local -a paks=()
  for dir in $COD_PAK_DIRS; do
    paks+=("$PLUTAINER_GAMEFILES_DIR/$dir")
  done
  hits="$(python3 - "$CONFIG_SOT_DIR" "${paks[@]}" <<'PY'
import os, sys, zipfile
configs = {f.lower(): f for f in os.listdir(sys.argv[1]) if f.lower().endswith(".cfg")}
for d in sys.argv[2:]:
    for f in sorted(os.listdir(d)):
        if f.lower().endswith((".pk3", ".iwd")):
            try:
                names = zipfile.ZipFile(os.path.join(d, f)).namelist()
            except (OSError, zipfile.BadZipFile):
                print("BAD", f)
                continue
            for n in names:
                if n.lower() in configs:
                    print("CFG", configs.pop(n.lower()), f)
PY
)" || return 0

  local kind name pak
  while read -r kind name pak; do
    case "$kind" in
      BAD) echo "[WARN] $name is not a readable pak; copy it again from your game install." >&2 ;;
      CFG)
        if [[ "${name,,}" == "${CONFIG_FILE,,}" ]]; then
          hold_indefinitely "${COD_LABEL} has a '${name}' of its own inside ${pak} and would read that instead of yours.
  Rename app/configs/${name} (dedicated.cfg is the default) and set PLUTAINER_CONFIG_FILE to match."
        fi
        echo "[WARN] configs/${name} will be ignored if you exec it: ${pak} has a file of that name, which wins." >&2
        ;;
    esac
  done <<< "$hits"
}

cod_launch_activision() {
  COD_WORKDIR="$PLUTAINER_GAMEFILES_DIR"

  local preload=""
  case "$GAME_NAME" in
    cod1)  preload="$ACTIVISION_DIR/cod1/vcodlib.so" ;;
    cod2)  preload="$ACTIVISION_DIR/cod2/libcod2.so" ;;
    cod2x) preload="$COD2X_LIB" ;;
  esac

  # First, so that it finds what the add-on has changed.
  local agent; agent="$(cod_plulocity_agent_path)"
  [[ -n "${PLULOCITY_PROXY:-}" && -n "$agent" && -f "$PLUTAINER_RUNTIME_DIR/$agent" ]] \
    && preload="$PLUTAINER_RUNTIME_DIR/$agent${preload:+ $preload}"

  # Through env, so that only the game sees the two variables: exported, every
  # 64-bit program in this script would complain about the 32-bit libraries.
  COD_LAUNCH_CMD=(env "LD_LIBRARY_PATH=$ACTIVISION_DIR/lib")
  [[ -n "$preload" ]] && COD_LAUNCH_CMD+=("LD_PRELOAD=$preload")
  COD_LAUNCH_CMD+=(
    "$(activision_binary)"
    +set fs_basepath "$PLUTAINER_GAMEFILES_DIR"
    +set fs_homepath "$PLUTAINER_GAMEFILES_DIR"
    # `dedicated 2` is a public (master-listed) server; `1` is LAN.
    +set dedicated "${PLUTAINER_DEDICATED:-2}"
    +set net_port "$ACTIVE_PORT"
    # No console to type into, and PunkBuster's servers are long gone.
    +set ttycon 0
    +set sv_punkbuster 0
  )

  # CoD2 is always public, whatever `dedicated` says. The add-on can keep it out of the list; CoD2x cannot.
  if [[ "${PLUTAINER_DEDICATED:-2}" == 1 ]]; then
    case "$GAME_NAME" in
      cod2)  COD_LAUNCH_CMD+=(+set sv_noMaster 1) ;;
      cod2x) echo "[WARN] PLUTAINER_DEDICATED=1 has no effect with CoD2x: this server will be in the public list." >&2 ;;
    esac
  fi
  [[ "$GAME_NAME" == cod2x ]] && ! plutainer_flag PLUTAINER_AUTO_UPDATE && COD_LAUNCH_CMD+=(+set sv_update 0)
  [[ -n "${PLUTAINER_MOD:-}" ]] && COD_LAUNCH_CMD+=(+set fs_game "$PLUTAINER_MOD")
  # What IW4MAdmin's scripts are started by, if they were installed.
  local name value _
  if [[ -f "$PLUTAINER_RUNTIME_DIR/iw4madmin-scripts.set" ]]; then
    while read -r name value _; do COD_LAUNCH_CMD+=(+set "$name" "$value"); done < "$PLUTAINER_RUNTIME_DIR/iw4madmin-scripts.set"
  fi
  COD_LAUNCH_CMD+=(+exec "$CONFIG_FILE")
  cod_append_extra_args
  cod_append_map_rotate +map_rotate
}

# --- Plulocity ---------------------------------------------------------------
#
# Plulocity (https://github.com/Ayymoss/Plulocity) is a proxy that joins several
# servers into one network. Each server behind it runs an agent, a library the
# game loads. The proxy has them, and hands this server the one for its game at
# every start, so a new agent only takes an update of the proxy, not of this
# image. Only a server with PLULOCITY_PROXY set asks for one: it is native code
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
    activision) echo "gamefiles/plulocity-agent.so" ;;
  esac
}

# A server with PLULOCITY_PROXY never runs without an agent: that is what turns
# away everyone who does not come through the proxy. Nothing in here can put
# these reasons right, so it holds. An agent that cannot work ends the game
# itself, see plutainer_game_ended.
cod_hold_without_plulocity_agent() {
  hold_indefinitely "[ERROR] $1
  The server does not start without Plulocity's agent, as anyone could join it past the proxy.
  To run it alone, remove PLULOCITY_PROXY and PLULOCITY_AGENT_PORT."
}

# Gets the agent from the proxy. Before the update step, which needs to know what
# builds it works with. With none from an earlier start, it waits for as long as
# it takes: this server is only reachable through the proxy, and the game would
# have to be started again to load an agent that came later.
cod_receive_plulocity_agent() {
  if [[ -z "${PLULOCITY_PROXY:-}" ]]; then
    [[ -z "${PLULOCITY_SECRET:-}" ]] \
      || echo "[WARN] PLULOCITY_SECRET is no longer used. Set PLULOCITY_PROXY to the line that the proxy's command \"agents\" shows." >&2
    # Such as a compose file that takes the line from an .env that is not there.
    [[ -z "${PLULOCITY_AGENT_PORT:-}" ]] \
      || cod_hold_without_plulocity_agent "PLULOCITY_AGENT_PORT is set but PLULOCITY_PROXY is empty. Put the line in there that the proxy's command \"agents\" shows."
    return 0
  fi
  [[ -n "$(cod_plulocity_agent_path)" ]] \
    || cod_hold_without_plulocity_agent "Plulocity has no agent for ${COD_LABEL}."
  [[ "${PLULOCITY_AGENT_PORT:-}" =~ ^0*[1-9][0-9]{0,4}$ ]] && (( 10#$PLULOCITY_AGENT_PORT < 65536 )) \
    || cod_hold_without_plulocity_agent "PLULOCITY_PROXY is set but PLULOCITY_AGENT_PORT is not a port. Set it to the one that the proxy has for this server."
  cod_plulocity_agent_is_users && return 0

  local patience=0 rc=0
  if cod_plulocity_has_agent; then
    patience="$PLULOCITY_PATIENCE"
    echo "[INFO] Plulocity agent: asking the proxy for it..."
  else
    echo "[INFO] Plulocity agent: waiting for the proxy to hand it over. The server starts once it has..."
  fi
  while true; do
    rc=0
    python3 /home/plutainer/.plutainer/receive-agent.py \
      "$PLULOCITY_AGENT_PORT" "$GAME_NAME" "$PLULOCITY_AGENTS_DIR" "$patience" || rc=$?
    (( rc != 3 )) || cod_hold_without_plulocity_agent \
      "PLULOCITY_PROXY is cut short. Put the line in there that the proxy's command \"agents\" shows."
    ! cod_plulocity_has_agent || break
    # Such as a port that is taken, or a full disk. That may pass.
    echo "[WARN] Plulocity agent: there is none yet, and the server does not start without. Trying again in 30 seconds." >&2
    sleep 30
  done
  if (( rc != 0 )); then
    echo "[WARN] Plulocity agent: the proxy did not hand one over; using the one from an earlier start." >&2
  fi
  cod_choose_plulocity_agent
}

# --- An agent that does not work ---
#
# .plulocity.good is a copy of the last agent that the game ran with for two
# minutes, and .plulocity.failed the checksum of one it did not. A server goes
# back to the good one, until the proxy hands over yet another.
PLULOCITY_GOOD_DIR="$PLULOCITY_AGENTS_DIR.good"
PLULOCITY_FAILED_FILE="$PLULOCITY_AGENTS_DIR.failed"
PLULOCITY_PROVEN_AFTER=120
PLULOCITY_HANGS_AFTER=210
PLULOCITY_STARTS=4  # that fail in a row, before anything else is tried

cod_plulocity_sum() {
  sha256sum "$1/$(basename "$(cod_plulocity_agent_path)")" 2>/dev/null | cut -d' ' -f1
}

# Whether there is a good one that is another than the one handed over.
cod_plulocity_can_go_back() {
  [[ "$(cat "$PLULOCITY_GOOD_DIR/GAME" 2>/dev/null)" == "$GAME_NAME" && -n "$(cod_plulocity_sum "$PLULOCITY_GOOD_DIR")" \
    && "$(cod_plulocity_sum "$PLULOCITY_GOOD_DIR")" != "$(cod_plulocity_sum "$PLULOCITY_AGENTS_DIR")" ]]
}

cod_choose_plulocity_agent() {
  local file="games/${GAME_NAME}.exe" builds="$PLULOCITY_AGENTS_DIR/BUILDS" installed="" why=""
  cod_plulocity_can_go_back || return 0
  if [[ "$(cat "$PLULOCITY_FAILED_FILE" 2>/dev/null)" == "$(cod_plulocity_sum "$PLULOCITY_AGENTS_DIR")" ]]; then
    why="the game did not run with the one that the proxy hands over"
  elif [[ -f "$PLUTAINER_PLUTONIUM_DIR/$file" ]] && grep -qi "^need ${GAME_NAME} plutonium " "$builds" 2>/dev/null; then
    installed="$(sha1sum < "$PLUTAINER_PLUTONIUM_DIR/$file" | cut -d' ' -f1)"
    if ! cod_plulocity_knows "$builds" "$file" "$installed" && cod_plulocity_knows "$PLULOCITY_GOOD_DIR/BUILDS" "$file" "$installed" \
      && ! { plutainer_flag PLUTAINER_AUTO_UPDATE && cod_plulocity_knows "$builds" "$file" "$(cod_plutonium_offers "$file")"; }; then
      why="the one that the proxy hands over works neither with the installed ${GAME_NAME}.exe nor with the latest"
    fi
  fi
  [[ -n "$why" ]] || return 0
  echo "[WARN] Plulocity agent: staying on version $(cat "$PLULOCITY_GOOD_DIR/VERSION" 2>/dev/null || true), as ${why}." >&2
  # The new one stays if there is no room for a copy.
  rm -rf "$PLULOCITY_AGENTS_DIR.new" || true
  if cp -a "$PLULOCITY_GOOD_DIR" "$PLULOCITY_AGENTS_DIR.new"; then
    rm -rf "$PLULOCITY_AGENTS_DIR" && mv "$PLULOCITY_AGENTS_DIR.new" "$PLULOCITY_AGENTS_DIR" && return 0
  fi
  rm -rf "$PLULOCITY_AGENTS_DIR.new" || true
  echo "[WARN] Plulocity agent: could not bring back the last one, so the server starts with the one from the proxy." >&2
}

# Whether everything can be started over in this container. Not if there is another
# init in front of ours, which takes the container down when ours goes, or if other
# containers' processes are in sight.
cod_can_start_over() {
  [[ "$PPID" == 1 && "$(cat /proc/1/comm 2>/dev/null)" == catatonit ]]
}

# What runs beside the game, if it belongs behind the proxy.
cod_offer_plulocity_restart() {
  unset PLULOCITY_RESTART PLULOCITY_WATCHER PLULOCITY_LOOKOUT PLULOCITY_LEFT_OUT
  [[ -n "${PLULOCITY_PROXY:-}" ]] || return 0
  cod_prepare_plulocity_restart
  # Exists once the game turns out to have left the agent out. Its name is this start's own.
  PLULOCITY_LEFT_OUT="$(mktemp -u "${TMPDIR:-/tmp}/plulocity-left-out.XXXXXXXXXX")"
  export PLULOCITY_LEFT_OUT
  cod_look_for_plulocity_agent &
  PLULOCITY_LOOKOUT=$!
}

# Whether the game can be started again with another agent, for the agent to know.
# Only with one that came from the proxy.
cod_prepare_plulocity_restart() {
  local folder
  cod_plulocity_has_agent && ! cod_plulocity_agent_is_users || return 0
  if ! cod_can_start_over; then
    echo "[INFO] Plulocity agent: this server is not restarted for newer agents, as Plutainer's own init is not the container's first process. Leave out \"init: true\" and \"pid:\" to have that."
    return 0
  fi
  # New at each start, and nobody else's: one from before would make a crash look
  # like it was asked for.
  rm -rf "${TMPDIR:-/tmp}"/plulocity-restart.* || true
  folder="$(mktemp -d "${TMPDIR:-/tmp}/plulocity-restart.XXXXXX")" || return 0
  export PLULOCITY_RESTART="$folder/restart"
  [[ "$BASE_GAME" != t4 ]] || PLULOCITY_STARTS=8
  PLULOCITY_STARTED=$SECONDS
  cod_watch_plulocity_agent &
  PLULOCITY_WATCHER=$!
}

# An agent touches this file from the game's own thread every few seconds. So the
# game runs, and not just the agent's connections. It has these words in its file.
# One from before that says nothing, and is not judged by it.
cod_plulocity_agent_runs() {
  [[ -n "$(find "$PLULOCITY_RESTART.runs" -mmin -0.5 2>/dev/null)" ]]
}
cod_plulocity_agent_tells() {
  grep -qaF 'plulocity tells that it runs' "$PLULOCITY_AGENTS_DIR/$(basename "$(cod_plulocity_agent_path)")" 2>/dev/null
}

# Whether people may be playing: the game has run a frame, or answers a query. It
# is asked for a minute and a half, as a game answers nothing while it loads a map.
# If the health check is turned off, that is not known, so it says yes.
cod_may_have_players() {
  local i
  for i in 1 2 3 4; do
    [[ ! -e "$PLULOCITY_RESTART.runs" ]] || return 0
    ! "$PLUTAINER_ROOT/healthcheck.sh" >/dev/null 2>&1 || return 0
    (( i == 4 )) || cod_nap 30
  done
  return 1
}

# A long sleep would stay behind when the watcher is ended.
cod_nap() {
  local until=$(( SECONDS + $1 ))
  while (( SECONDS < until )); do sleep 1; done
}

# Whether anything listens on the agent's port: 0 if so, 1 if not, 2 if that cannot
# be told. A computer without IPv6 has no tcp6, so what is not there is left out.
cod_plulocity_port_listens() {
  local table rc=0 tables=()
  for table in /proc/net/tcp /proc/net/tcp6; do
    [[ ! -e "$table" ]] || tables+=( "$table" )
  done
  (( ${#tables[@]} )) || return 2
  # Each starts with a line of titles, or it is not what we take it for.
  awk -v port="$(printf ':%04X' "$(( 10#$PLULOCITY_AGENT_PORT ))")" -v tables="${#tables[@]}" '
    FNR == 1 { if ($1 == "sl") known++; next }
    $4 == "0A" && substr($2, length($2) - 4) == port { found = 1 }
    END { exit found ? 0 : known == tables ? 1 : 2 }' "${tables[@]}" 2>/dev/null || rc=$?
  (( rc < 2 )) || rc=2
  return "$rc"
}

# Runs beside the game, also with the user's own agent. Nothing tells if the game
# leaves the file out, such as one for another game: then it just runs, open to
# anyone. An agent listens for the proxy as soon as it is in, about when the game
# first answers at the latest. So a game that answers for half a minute, while
# nobody listens there, has none. One that takes long to start answers nobody yet.
cod_look_for_plulocity_agent() {
  local without=0 rc
  while (( without < 7 )); do
    cod_nap 5
    [[ -z "${PLULOCITY_RESTART:-}" || ! -e "$PLULOCITY_RESTART.runs" ]] || return 0
    rc=0; cod_plulocity_port_listens || rc=$?
    (( rc != 0 )) || return 0
    # Whatever the setting for it is, as this is not about the container's health.
    if (( rc == 1 )) && PLUTAINER_HEALTHCHECK=true "$PLUTAINER_ROOT/healthcheck.sh" >/dev/null 2>&1; then without=$(( without + 1 )); else without=0; fi
  done
  echo "[ERROR] The game runs, but has not loaded runtime/$(cod_plulocity_agent_path). It is ended, as anyone could join it past the proxy." >&2
  touch "$PLULOCITY_LEFT_OUT" || true
  cod_end_the_game
}

# Ends all that the game has started, and returns 1 if something is left. With
# another init in front of ours that goes by a setting which only they have, as
# there may be processes of others.
cod_end_the_game() {
  local attempt left environ pid
  if cod_can_start_over; then plutainer_end_the_rest; return 0; fi
  for attempt in 1 2 3 4 5 6 7 8 9 10; do
    left=""
    for environ in /proc/[0-9]*/environ; do
      pid="${environ#/proc/}"; pid="${pid%/environ}"
      [[ "$pid" != "$BASHPID" && "$pid" != "$$" ]] && grep -qzxF "PLULOCITY_LEFT_OUT=$PLULOCITY_LEFT_OUT" "$environ" 2>/dev/null || continue
      # One that has ended, and that nobody has asked for yet, is no longer anything.
      ! grep -q '^State:[[:space:]]*Z' "/proc/$pid/status" 2>/dev/null || continue
      kill -KILL "$pid" 2>/dev/null || true
      left=1
    done
    [[ -n "$left" ]] || return 0
    sleep 0.2
  done
  return 1
}

# Runs beside the game. Keeps an agent that works, and goes back from a new one
# with which the game never ran a frame. That ends the game, as a game that hangs
# does not end by itself, but never one that people may be on.
cod_watch_plulocity_agent() {
  local waited="$PLULOCITY_PROVEN_AFTER" folder="${PLULOCITY_RESTART%/*}" why
  cod_nap "$PLULOCITY_PROVEN_AFTER"
  until ! cod_plulocity_agent_tells || cod_plulocity_agent_runs; do
    # It may just load a map, when it can do nothing else.
    if (( waited >= PLULOCITY_HANGS_AFTER )) && [[ ! -e "$folder/judged" ]] && cod_plulocity_can_go_back && [[ ! -e "$PLULOCITY_RESTART.runs" ]]; then
      touch "$folder/judged"
      cod_plulocity_sum "$PLULOCITY_AGENTS_DIR" > "$PLULOCITY_FAILED_FILE" || true
      if cod_may_have_players; then
        plutainer_flag PLUTAINER_HEALTHCHECK && why="but the game answers" \
          || why="and whether the game does is not known, as PLUTAINER_HEALTHCHECK is off"
        echo "[WARN] The new Plulocity agent has not run in $(( SECONDS - PLULOCITY_STARTED )) seconds, ${why}. So this goes on, and the server goes back to the last agent when it starts the next time." >&2
      else
        echo "[ERROR] The game has not run a frame with the new Plulocity agent in $(( SECONDS - PLULOCITY_STARTED )) seconds, and it answers nobody. Going back to the last one." >&2
        touch "$folder/hangs"
        plutainer_end_the_rest
        exit 0
      fi
    fi
    cod_nap 5
    waited=$(( waited + 5 ))
  done
  touch "$folder/proven"
  rm -rf "$PLULOCITY_GOOD_DIR.new"
  cp -a "$PLULOCITY_AGENTS_DIR" "$PLULOCITY_GOOD_DIR.new" && rm -rf "$PLULOCITY_GOOD_DIR" \
    && mv "$PLULOCITY_GOOD_DIR.new" "$PLULOCITY_GOOD_DIR"
}

# The same game would leave the same file out again, and be open for as long as it
# takes to notice. So this does not end the container, or it might start over for
# ever, but goes back to the last agent or holds.
cod_game_left_agent_out() {
  if [[ -n "${PLULOCITY_RESTART:-}" ]] && cod_plulocity_can_go_back \
    && [[ "$(cat "$PLULOCITY_FAILED_FILE" 2>/dev/null)" != "$(cod_plulocity_sum "$PLULOCITY_AGENTS_DIR")" ]] \
    && cod_plulocity_sum "$PLULOCITY_AGENTS_DIR" > "$PLULOCITY_FAILED_FILE"; then
    echo "[WARN] Plulocity agent: that was a new one. Going back to the last one." >&2
    sleep 5
    plutainer_start_over
  fi
  # Then only the end of the container ends it all.
  cod_end_the_game || { echo "[ERROR] Something of the game still runs, so the container ends." >&2; return 0; }
  cod_hold_without_plulocity_agent "The game ran, but had not loaded runtime/$(cod_plulocity_agent_path).
  If you put that file there, delete it to get the proxy's. If not, update the proxy."
}

# The game's own process under Wine. By a setting that only this start has, as with
# "pid: host" there may be those of others.
cod_game_pid() {
  local comm pid
  for comm in /proc/[0-9]*/comm; do
    pid="${comm#/proc/}"; pid="${pid%/comm}"
    [[ "$(cat "$comm" 2>/dev/null)" == plutonium-boots* ]] || continue
    grep -qzxF "COD_HUNG_QUIT=$COD_HUNG_QUIT" "/proc/$pid/environ" 2>/dev/null || continue
    echo "$pid"
    return 0
  done
}

# Runs beside Black Ops, which often stays when it was told to quit: it waits in
# Plutonium's code for ever, answers nobody, and no log says so. But the game holds
# its archives (.iwd) open from its start until it quits, also while it loads a map.
# So one that had some open, has none for 15 seconds and answers nobody was
# quitting. Silence alone never ends it.
cod_end_hung_quit() {
  local had="" without=0 pid files started=$SECONDS
  while true; do
    # Often until it had some open: one told to quit as it starts may have them
    # open for less than a second, and hang after that as well.
    if [[ -z "$had" ]] && (( SECONDS - started < 300 )); then sleep 0.2; else cod_nap 5; fi
    pid="$(cod_game_pid)"
    files=""
    [[ -z "$pid" ]] || files="$(ls -l "/proc/$pid/fd" 2>/dev/null)" || files=""
    # No files at all: it has ended, or cannot be looked at.
    if [[ -z "$files" ]]; then without=0
    elif grep -qi '\.iwd$' <<< "$files"; then had=1; without=0
    elif [[ -n "$had" ]]; then without=$(( without + 1 )); fi
    (( without >= 4 )) || continue
    # Whatever the setting for it is, as this is not about the container's health.
    if PLUTAINER_HEALTHCHECK=true "$PLUTAINER_ROOT/healthcheck.sh" >/dev/null 2>&1; then without=0; continue; fi
    echo "[WARN] The game was quitting, but hangs. Ending it." >&2
    touch "$COD_HUNG_QUIT" || true
    kill -KILL "$pid" 2>/dev/null || true
    return 0
  done
}

cod_watch_quit() {
  unset COD_HUNG_QUIT COD_QUIT_WATCHER
  [[ "$BASE_GAME" == t5 ]] || return 0
  # Exists once a quit has hung. Its name is this start's own.
  COD_HUNG_QUIT="$(mktemp -u "${TMPDIR:-/tmp}/plutainer-hung-quit.XXXXXXXXXX")"
  export COD_HUNG_QUIT
  cod_end_hung_quit &
  COD_QUIT_WATCHER=$!
}

# launch_game calls this when the game has ended. Except for a quit that hung,
# nothing may differ for servers without an agent from a proxy.
#
# After a start that was asked for in here, nothing outside may start the server
# again. So if the game ends soon after one, that is done from here as well, a
# few times. And an agent is only to blame if it happens several times in a row:
# World at War fails up to every second start under Wine, with an agent or
# without. The exit code does not help, as Plutonium's is 0 then too.
plutainer_game_ended() {
  [[ -z "${COD_QUIT_WATCHER:-}" ]] || { kill "$COD_QUIT_WATCHER" && wait "$COD_QUIT_WATCHER"; } 2>/dev/null || true
  # Then it goes on as after any other quit, also in launch_game, whose variable this is.
  [[ ! -f "${COD_HUNG_QUIT:-}" ]] || { rc=0; set -- 0; }
  [[ -z "${PLULOCITY_LOOKOUT:-}" ]] || { kill "$PLULOCITY_LOOKOUT" && wait "$PLULOCITY_LOOKOUT"; } 2>/dev/null || true
  [[ -z "${PLULOCITY_WATCHER:-}" ]] || { kill "$PLULOCITY_WATCHER" && wait "$PLULOCITY_WATCHER"; } 2>/dev/null || true
  [[ ! -f "${PLULOCITY_LEFT_OUT:-}" ]] || cod_game_left_agent_out
  [[ -n "${PLULOCITY_RESTART:-}" ]] || return 0
  local early="${_PLUTAINER_STARTED_OVER:-0}" lasted=$(( SECONDS - PLULOCITY_STARTED ))
  if [[ -f "$PLULOCITY_RESTART" ]]; then
    echo "[INFO] Starting again for a newer Plulocity agent."
    plutainer_start_over
  fi
  [[ ! -f "${PLULOCITY_RESTART%/*}/hangs" ]] || plutainer_start_over
  # The agent ended it, with the reason in this file, as BOIII shows nothing that
  # early. That is not a crash, so another try with the same one is no use.
  if [[ -f "$PLULOCITY_RESTART.refused" ]]; then
    echo "[ERROR] The game ended, as Plulocity's agent cannot work in it: $(head -c 500 "$PLULOCITY_RESTART.refused" | tr -d '\000-\037')" >&2
    if cod_plulocity_can_go_back && [[ "$(cat "$PLULOCITY_FAILED_FILE" 2>/dev/null)" != "$(cod_plulocity_sum "$PLULOCITY_AGENTS_DIR")" ]] \
      && cod_plulocity_sum "$PLULOCITY_AGENTS_DIR" > "$PLULOCITY_FAILED_FILE"; then
      echo "[WARN] Plulocity agent: that was a new one. Going back to the last one." >&2
      sleep 5
      plutainer_start_over
    fi
    # Nor can the last one, so it is the game that is new. Each start asks the
    # proxy for a newer agent, and the game for an update.
    cod_plulocity_can_go_back || rm -rf "$PLULOCITY_FAILED_FILE" "$PLULOCITY_GOOD_DIR" || true
    return 0
  fi
  # However long it took: until the agent has shown that it works, it counts as one that may not.
  [[ ! -f "${PLULOCITY_RESTART%/*}/proven" ]] || return 0
  early=$(( early + 1 ))
  if cod_plulocity_can_go_back; then
    if (( early < PLULOCITY_STARTS )); then
      echo "[WARN] The game ended (rc=$1) ${lasted} seconds after it started with a new Plulocity agent. Trying it again (${early} of ${PLULOCITY_STARTS})." >&2
    else
      echo "[ERROR] The game ended (rc=$1) ${lasted} seconds after it started with a new Plulocity agent, as did ${early} starts in a row. Going back to the last one." >&2
      cod_plulocity_sum "$PLULOCITY_AGENTS_DIR" > "$PLULOCITY_FAILED_FILE" || return 0
      early=0
    fi
  else
    if [[ -f "$PLULOCITY_FAILED_FILE" ]] && (( early >= PLULOCITY_STARTS )); then
      # It ends with the good one as well, so the new one was not to blame.
      rm -rf "$PLULOCITY_FAILED_FILE" "$PLULOCITY_GOOD_DIR" || true
    fi
    [[ -n "${_PLUTAINER_STARTED_OVER:-}" ]] && (( early <= PLULOCITY_STARTS )) || return 0
    echo "[WARN] The game ended (rc=$1) ${lasted} seconds after it was started again. Trying again (${early} of ${PLULOCITY_STARTS})." >&2
  fi
  sleep 5
  plutainer_start_over "$early"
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
  [[ -n "${PLULOCITY_PROXY:-}" && -f "$builds" && -f "$PLUTAINER_PLUTONIUM_DIR/$file" ]] || return 1
  # With an agent of their own, the user knows better than this list.
  cod_plulocity_agent_is_users && return 1

  installed="$(sha1sum < "$PLUTAINER_PLUTONIUM_DIR/$file" | cut -d' ' -f1)"
  cod_plulocity_knows "$builds" "$file" "$installed" || return 1
  offered="$(cod_plutonium_offers "$file")" || return 1
  [[ -n "$offered" ]] || return 1
  cod_plulocity_knows "$builds" "$file" "$offered" && return 1

  echo "[WARN] Holding back a Plutonium update: it changes ${GAME_NAME}.exe, and Plulocity's agent does not work with" >&2
  echo "[WARN]   the new one yet. Update the proxy and restart this server to get both. Until then it stays on its" >&2
  echo "[WARN]   version, which updated players may not be able to join." >&2
}

cod_plutonium_offers() {
  curl -fsS --max-time 20 "$PLUTONIUM_MANIFEST_URL" 2>/dev/null \
    | jq -r --arg file "$1" '.files[] | select(.name == $file) | .hash' 2>/dev/null
}

cod_plulocity_knows() {
  grep -qiE "^need ${GAME_NAME} plutonium ${2//./\\.} ${3}\$" "$1"
}

# Whether a library has all that it says it has. One that was cut off while it was
# copied does not, nor does anything else that no game can load.
cod_is_whole_library() {
  command python3 -I - "$1" <<'PY' 2>/dev/null
import struct, sys
data = open(sys.argv[1], "rb").read()
if data[:4] == b"\x7fELF":
    wide = data[4] == 2
    start, = struct.unpack_from("<Q" if wide else "<I", data, 0x28 if wide else 0x20); size, count = struct.unpack_from("<HH", data, 0x3A if wide else 0x2E)
    ends = [start + size * count]
elif data[:2] == b"MZ":
    at, = struct.unpack_from("<I", data, 0x3C); count, = struct.unpack_from("<H", data, at + 6); size, = struct.unpack_from("<H", data, at + 20)
    ends = [sum(struct.unpack_from("<II", data, at + 24 + size + 40 * i + 16)) for i in range(count)] if data[at:at + 4] == b"PE\0\0" else []
else: ends = []
sys.exit(not ends or max(ends) > len(data))
PY
}

# A file in the agent's place that Plutainer did not put there. A broken one is
# nobody's: the game would leave it out and run without.
cod_plulocity_agent_is_users() {
  local dest record="$PLUTAINER_RUNTIME_DIR/.plulocity-agent"
  dest="$PLUTAINER_RUNTIME_DIR/$(cod_plulocity_agent_path)"
  [[ -f "$dest" ]] || return 1
  [[ ! -f "$record" || "$(sha256sum < "$dest" | cut -d' ' -f1)" != "$(< "$record")" ]] && cod_is_whole_library "$dest"
}

# Installs, updates or removes the agent.
#
# The checksum of what was installed is kept, and only a file that still has it
# is replaced or removed. Anything else was put there by the user.
cod_sync_plulocity_agent() {
  local rel dest src record="$PLUTAINER_RUNTIME_DIR/.plulocity-agent" present="" installed="" shipped
  rel="$(cod_plulocity_agent_path)"
  [[ -n "$rel" ]] || return 0
  dest="$PLUTAINER_RUNTIME_DIR/$rel"
  src="$PLULOCITY_AGENTS_DIR/$(basename "$rel")"
  [[ -f "$dest" ]]   && present="$(sha256sum < "$dest" | cut -d' ' -f1)"
  [[ -f "$record" ]] && installed="$(< "$record")"

  if [[ -z "${PLULOCITY_PROXY:-}" ]]; then
    if [[ -n "$present" && "$present" == "$installed" ]]; then
      rm -f "$dest" || { echo "[WARN] Could not remove the Plulocity agent, $dest." >&2; return 0; }
      echo "[INFO] PLULOCITY_PROXY is not set; removed the Plulocity agent (runtime/$rel)."
    fi
    rm -f "$record" || true
    rm -rf "$PLULOCITY_AGENTS_DIR" "$PLULOCITY_GOOD_DIR" "$PLULOCITY_FAILED_FILE" || true
    return 0
  fi

  if [[ -n "$present" && "$present" != "$installed" ]] && ! cod_is_whole_library "$dest"; then
    echo "[WARN] Plulocity agent: runtime/$rel is no library, or not all of one. It is replaced." >&2
    present="broken"
  elif [[ -n "$present" && "$present" != "$installed" ]] && ! cmp -s "$src" "$dest"; then
    echo "[INFO] Plulocity agent: using your own runtime/$rel. Delete it to get the proxy's."
    return 0
  fi
  cod_plulocity_has_agent || cod_hold_without_plulocity_agent "There is no Plulocity agent for ${GAME_NAME}."

  shipped="$(sha256sum < "$src" | cut -d' ' -f1)"
  if [[ "$present" != "$shipped" ]]; then
    # In one go, as the game would leave out half a file and run without.
    if ! { mkdir -p "$(dirname "$dest")" && cp -f "$src" "$dest.new" && mv -f "$dest.new" "$dest"; }; then
      rm -f "$dest.new" || true
      [[ -n "$present" && "$present" != broken ]] || cod_hold_without_plulocity_agent "Could not install the Plulocity agent as $dest. Check who owns the folder, and that there is room."
      echo "[WARN] Could not install the Plulocity agent as $dest. The one from an earlier start stays." >&2
      return 0
    fi
  fi
  echo "$shipped" > "$record" || true
  echo "[INFO] Plulocity agent $(cat "$PLULOCITY_AGENTS_DIR/VERSION" 2>/dev/null || true): runtime/$rel"
  echo "[INFO]   sha256 $shipped, source https://github.com/Ayymoss/Plulocity"
}

# What makes the game load it, for the two that do not look for plugins
# themselves. Runs before the launch hook.
cod_enable_plulocity_agent() {
  [[ -n "${PLULOCITY_PROXY:-}" && "$COD_ENGINE" == iw4x ]] || return 0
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

# --- IW4MAdmin's scripts --------------------------------------------------------
#
# The game interface and zombie statistics, straight from IW4MAdmin's repository.
# The image has none, and knows neither their names nor where they go: that is in
# GameFiles/install.json there, so they can change without a build of this image.

# CoD1, UO and CoD2x start scripts from a mod only. This makes one up for servers
# that have none. CoD2 has an add-on that can do without. Before the game's table is read, which goes by PLUTAINER_MOD.
cod_default_script_mod() {
  cod_wants_iw4madmin_scripts && [[ -z "${PLUTAINER_MOD:-}" ]] || return 0
  case "${PLUTAINER_GAME:-}" in
    cod1|coduo|cod2x)
      export PLUTAINER_MOD="mods/iw4madmin"
      mkdir -p "$PLUTAINER_APP_DIR/$PLUTAINER_MOD" ;;
  esac
}

cod_wants_iw4madmin_scripts() {
  case "${PLUTAINER_IW4MADMIN_SCRIPTS:-}" in
    ""|0|false|no|off) return 1 ;;
  esac
}

# Never holds: without them the server still runs.
cod_sync_iw4madmin_scripts() {
  cod_wants_iw4madmin_scripts || [[ -f "$PLUTAINER_RUNTIME_DIR/iw4madmin-scripts.json" ]] || return 0
  python3 "$PLUTAINER_ROOT/sync-iw4madmin-scripts.py" "$GAME_NAME" "${PLUTAINER_IW4MADMIN_SCRIPTS:-}" \
    "$PLUTAINER_GAMEFILES_DIR" "$PLUTAINER_PLUTONIUM_DIR" "$PLUTAINER_RUNTIME_DIR" \
    "$PLUTAINER_APP_DIR/replaced-scripts" "${PLUTAINER_MOD:-}" || true
}

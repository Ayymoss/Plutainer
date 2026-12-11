#!/bin/bash
#
# Filesystem helpers shared by every family. Sourced by lib/core.sh.
#
# These are about symlink hygiene, not about any one engine: mirroring a
# read-only mount into a writable tree, and fanning configs out of app/configs/
# into wherever a server insists on reading them. The CoD entry scripts were the
# first users; the SteamCMD family needs the same behaviour for Source games,
# which keep their cfg inside the SteamCMD-owned install directory.
#

# Give a user-owned directory a home under app/ and link the engine to it.
#
# v3 keeps what users write themselves (scripts, mods, Workshop maps) outside
# runtime/, so runtime/ can be deleted and re-downloaded. The engine still
# reads its own path, which becomes a relative symlink to app/<name>. Called on
# every start, so it is also the v2 -> v3 migration: a real directory left at
# the engine path by v2 is moved into app/ once, by rename, and logged to
# app/.plutainer-moves.log. A v2 image still runs the result (it follows the
# links), so nothing here is one-way.
#
# Anything it cannot do safely it leaves alone and says why: a bind mount at the
# engine path, a different filesystem, an entry that exists on both sides, or a
# link the user pointed somewhere else. The server then runs from the old path,
# as it did under v2.
# Args: <engine_path> <name under app/>
adopt_user_dir() {
  local engine="$1" name="$2"
  local app="$PLUTAINER_APP_DIR/$name" parent rel entry base clash="" app_dev_dir=""
  parent=$(dirname "$engine")

  if [[ -L "$engine" ]]; then
    if [[ "$(realpath -m "$engine")" == "$(realpath -m "$app")" ]]; then
      [[ "${ADOPT_DRY_RUN:-}" == 1 ]] && { echo "[DRY-RUN] $engine: already linked to app/$name"; return 0; }
      mkdir -p "$app"
      return 0
    fi
    echo "[INFO] $engine is a link to $(readlink "$engine"); leaving it, so app/$name is not used." >&2
    return 0
  fi
  if [[ -d "$engine" ]] && mountpoint -q "$engine" 2>/dev/null; then
    echo "[INFO] $engine is a bind mount; leaving it there instead of using app/$name." >&2
    return 0
  fi
  if [[ -e "$engine" && ! -d "$engine" ]]; then
    echo "[WARN] $engine is a file, not a directory; leaving it, so app/$name is not used." >&2
    return 0
  fi

  if [[ "${ADOPT_DRY_RUN:-}" == 1 && ! -e "$engine" ]]; then
    echo "[DRY-RUN] $engine: absent; would create app/$name and link it"
    return 0
  fi
  if [[ "${ADOPT_DRY_RUN:-}" == 1 && ! -d "$app" ]]; then
    : # the device check below needs app/; compare against app/ itself
    app_dev_dir="$PLUTAINER_APP_DIR"
  fi
  [[ "${ADOPT_DRY_RUN:-}" == 1 ]] || mkdir -p "$parent" "$app" || return 0

  if [[ -d "$engine" ]]; then
    if [[ "$(stat -c %d "$engine")" != "$(stat -c %d "${app_dev_dir:-$app}")" ]]; then
      echo "[WARN] $engine and app/$name are on different filesystems; leaving $name where it is." >&2
      return 0
    fi
    # All or nothing: check everything a move needs before moving anything, and
    # put back what was moved if a step still fails. A half-done move would leave
    # some files in app/ that the engine no longer sees.
    local why=""
    if awk '{print $5}' /proc/self/mountinfo 2>/dev/null | grep -qF -- "$engine/"; then
      why="something is mounted inside it"
    elif [[ ! -w "$parent" || ! -w "$engine" ]]; then
      why="this container cannot write to it"
    elif [[ -n "$(find "$engine" -mindepth 1 -maxdepth 1 -type d ! -writable -print -quit 2>/dev/null)" ]]; then
      why="a folder inside it is not writable by this container"
    fi
    if [[ -n "$why" ]]; then
      echo "[WARN] Not moving $engine into app/$name: $why. Leaving it in use." >&2
      return 0
    fi
    if [[ "${ADOPT_DRY_RUN:-}" == 1 ]]; then
      local would=() c=()
      shopt -s nullglob dotglob
      for entry in "$engine"/*; do
        [[ -L "$entry" && "$(readlink "$entry")" == "$PLUTAINER_SOURCE_DIR/"* ]] && continue
        would+=("$(basename "$entry")")
        [[ -e "$app/$(basename "$entry")" || -L "$app/$(basename "$entry")" ]] && c+=("$(basename "$entry")")
      done
      shopt -u nullglob dotglob
      if (( ${#c[@]} )); then
        echo "[DRY-RUN] $engine: would stay in use; both it and app/$name contain: ${c[*]}"
      else
        echo "[DRY-RUN] $engine: would move ${#would[@]} entries into app/$name and link it${would[*]:+ (${would[*]})}"
      fi
      return 0
    fi
    # Links into the read-only mount are a mirror, rebuilt on every start, not
    # user files: drop them, and any directory left empty, before comparing.
    # Otherwise a BOIII volume that went back to v2 (which re-mirrors usermaps
    # into a real directory) would clash on every host map and never adopt.
    find "$engine" -type l -lname "$PLUTAINER_SOURCE_DIR/*" -delete 2>/dev/null || true
    find "$engine" -mindepth 1 -depth -type d -empty -delete 2>/dev/null || true
    shopt -s nullglob dotglob
    for entry in "$engine"/*; do
      [[ -e "$app/$(basename "$entry")" || -L "$app/$(basename "$entry")" ]] && clash+=" $(basename "$entry")"
    done
    shopt -u nullglob dotglob
    if [[ -n "$clash" ]]; then
      echo "[WARN] Both $engine and app/$name contain:$clash" >&2
      echo "[WARN] Leaving $engine in use. Merge the two by hand, then empty or remove $engine." >&2
      return 0
    fi
    local moved=()
    shopt -s nullglob dotglob
    for entry in "$engine"/*; do
      base=$(basename "$entry")
      if ! mv -T "$entry" "$app/$base"; then
        shopt -u nullglob dotglob
        _adopt_undo "$engine" "$app" "${moved[@]}"
        echo "[WARN] Could not move $entry into app/$name; put back what had moved, leaving $engine in use." >&2
        return 0
      fi
      moved+=("$base")
    done
    shopt -u nullglob dotglob
    if ! rmdir "$engine" || ! ln -sn "$(realpath -m --relative-to="$(realpath -m "$parent")" "$app")" "$engine"; then
      [[ -L "$engine" ]] && rm -f "$engine"
      _adopt_undo "$engine" "$app" "${moved[@]}"
      echo "[WARN] Could not replace $engine with a link to app/$name; put everything back, leaving it in use." >&2
      return 0
    fi
    for base in "${moved[@]}"; do
      printf '%s moved %s -> %s
' "$(date -u +%FT%TZ)" "$engine/$base" "$app/$base" >> "$PLUTAINER_APP_DIR/.plutainer-moves.log"
    done
    echo "[INFO] Moved $name from $engine to app/$name (see app/.plutainer-moves.log)." >&2
    return 0
  fi

  rel=$(realpath -m --relative-to="$(realpath -m "$parent")" "$app")
  ln -sn "$rel" "$engine" || echo "[WARN] Could not link $engine to app/$name." >&2
}

# Put entries moved by adopt_user_dir back where they were.
# Args: <engine_path> <app_dir> <name>...
_adopt_undo() {
  local engine="$1" app="$2" base
  shift 2
  mkdir -p "$engine"
  for base in "$@"; do
    mv -T "$app/$base" "$engine/$base" || echo "[WARN] Could not put back $app/$base; it is in app/ now." >&2
  done
}

# Symlink specific named entries from a source dir into a destination dir.
# Skips (with a warning) any names that don't exist — avoids the dangling
# symlink trap that bash brace expansion `{a,b,c}` creates when files are
# missing. Existing dest entries are replaced (ln -sf).
# Usage: link_files <source_dir> <dest_dir> <name1> [name2 ...]
link_files() {
  local src="$1" dest="$2"
  shift 2
  local name
  for name in "$@"; do
    if [[ -e "$src/$name" ]]; then
      ln -sf "$src/$name" "$dest/"
    else
      echo "[WARN] missing $src/$name — skipping symlink" >&2
    fi
  done
}

# Create <dest_root>/<name> as a REAL directory and symlink the *contents* of
# <src_root>/<name> into it. Use this instead of link_files wherever we must
# write into a directory that also carries read-only host game files:
#   - the engine config dir, where link_configs fans out cfg symlinks;
#   - any dir an updater writes into (e.g. iw4x-launcher's zone/patch/*.ff).
# Symlinking the directory itself would make the whole path read-only, and
# `ln -sf src/name dest/` would nest the link *inside* an existing dir as
# dest/name/name. Idempotent, and replaces a directory symlink left behind by
# an older image version.
# Pass `optional` as a fourth argument when the source may legitimately be
# absent: the destination is still created, but no warning is printed.
# Usage: link_dir_contents <source_root> <dest_root> <name> [optional]
link_dir_contents() {
  local src_root="$1" dest_root="$2" name="$3" optional="${4:-}"
  local dest="$dest_root/$name"

  # Build the destination path one component at a time, replacing a symlink at
  # ANY level. `name` may be nested (e.g. zone/english), and an older image
  # symlinked the parent (`zone`) itself — plain `mkdir -p` would silently
  # follow that link into the read-only mount instead of replacing it.
  local -a comps
  local acc="" comp
  IFS='/' read -ra comps <<< "$name"
  for comp in "${comps[@]}"; do
    [[ -n "$comp" ]] || continue
    acc="${acc:+$acc/}$comp"
    if [[ -L "$dest_root/$acc" ]]; then
      echo "[INFO] Replacing directory symlink $dest_root/$acc with a real directory."
      rm -f "$dest_root/$acc"
    fi
    mkdir -p "$dest_root/$acc"
  done

  local src="$src_root/$name"
  if [[ ! -d "$src" ]]; then
    [[ "$optional" == optional ]] || echo "[WARN] missing $src — nothing to link into $dest" >&2
    return 0
  fi

  # Mirror the source's directory skeleton as REAL dirs, then symlink only leaf
  # entries. Symlinking a subdirectory would inherit the read-only mount and
  # block writes one level down — e.g. iw4x-launcher extracting into
  # zone/patch/ dies with "failed to extract file" when zone/patch is a link.
  # find walks parents before children, so a replaced dir is always created
  # before anything nested inside it. `mkdir -p` alone is not enough: it
  # succeeds silently on an existing symlink-to-a-dir, which would leave a
  # read-only link from an older image in place.
  local rel
  while IFS= read -r -d '' rel; do
    if [[ -L "$dest/$rel" ]]; then
      echo "[INFO] Replacing directory symlink $dest/$rel with a real directory."
      rm -f "$dest/$rel"
    fi
    mkdir -p "$dest/$rel"
  done < <(cd "$src" && find . -mindepth 1 -type d -printf '%P\0')

  # Never clobber a real file already at the destination: an updater may have
  # written a newer copy there, and that must win over the host's version.
  while IFS= read -r -d '' rel; do
    if [[ -e "$dest/$rel" && ! -L "$dest/$rel" ]]; then
      continue
    fi
    ln -sfn "$src/$rel" "$dest/$rel"
  done < <(cd "$src" && find . \( -type f -o -type l \) -printf '%P\0')

  # Reap symlinks whose target no longer exists in the mount. Without this,
  # trimming the gamefiles mount leaves the volume full of dangling links that
  # persist for the life of the volume — the engine then sees entries it cannot
  # open, and the layout stops reflecting what is actually mounted. Only
  # symlinks are removed, so a real file written here by an updater is safe.
  find "$dest" -xtype l -delete 2>/dev/null || true
}

# For every *.cfg in configs/, place a relative symlink at each provided
# engine dir. Skips dirs that don't exist; warns on real-file collisions
# (refuses to overwrite a non-symlink); reaps cfg symlinks under each engine
# dir whose target no longer exists.
# No-op when PLUTAINER_USE_RAW_CONFIGS is true (engine path IS the SOT).
# Args: <engine_dir1> [engine_dir2 ...]
link_configs() {
  plutainer_flag PLUTAINER_USE_RAW_CONFIGS && return 0
  [[ -d "$PLUTAINER_CONFIGS_DIR" ]] || return 0

  local engine_dir f link
  for engine_dir in "$@"; do
    [[ -n "$engine_dir" ]] || continue
    mkdir -p "$engine_dir"

    # Fan-out: configs/<X>.cfg -> engine_dir/<X>.cfg
    for f in "$PLUTAINER_CONFIGS_DIR"/*.cfg; do
      [[ -e "$f" ]] || continue
      link_config_file "$engine_dir" "$f"
    done

    # Reap: drop cfg symlinks here whose source no longer resolves.
    for link in "$engine_dir"/*.cfg; do
      [[ -L "$link" && ! -e "$link" ]] || continue
      echo "[link_configs] reaping dangling: $link" >&2
      rm -f "$link"
    done
  done
}

# Place one relative symlink at <engine_dir>/<basename> pointing at <src> in
# configs/. A real file there blocks it with a warning rather than being
# replaced — the same rule link_configs applies to every cfg it fans out.
# Args: <engine_dir> <src>
link_config_file() {
  local engine_dir="$1" f="$2" link target_rel
  link="$engine_dir/$(basename "$f")"
  if [[ -e "$link" && ! -L "$link" ]]; then
    echo "[link_configs] WARNING: real file at $link blocks symlink to $f" >&2
    echo "  Move or delete the real file if you want it managed via configs/." >&2
    return 0
  fi
  target_rel=$(realpath --relative-to="$engine_dir" "$f")
  ln -sfn "$target_rel" "$link"
}

# Keep non-cfg files matching <glob> (IW4x's *.info playlists) in configs/ like
# the cfgs: a real file at the engine dir is moved into configs/ unless one is
# already there, then every configs/ match is linked back. Same raw-mode opt-out.
# Args: <engine_dir> <glob>
lift_and_link_extra_configs() {
  plutainer_flag PLUTAINER_USE_RAW_CONFIGS && return 0
  local engine_dir="$1" glob="$2" f names=()
  mkdir -p "$PLUTAINER_CONFIGS_DIR"
  shopt -s nullglob
  for f in "$engine_dir"/$glob; do
    [[ -f "$f" && ! -L "$f" ]] || continue
    if [[ -e "$PLUTAINER_CONFIGS_DIR/$(basename "$f")" ]]; then
      echo "[WARN] $f and configs/$(basename "$f") both exist; using the engine copy. Delete one." >&2
      continue
    fi
    mv "$f" "$PLUTAINER_CONFIGS_DIR/"       && printf '%s moved %s -> %s
' "$(date -u +%FT%TZ)" "$f" "$PLUTAINER_CONFIGS_DIR/$(basename "$f")" >> "$PLUTAINER_APP_DIR/.plutainer-moves.log"
  done
  for f in "$PLUTAINER_CONFIGS_DIR"/$glob; do names+=("$(basename "$f")"); done
  shopt -u nullglob
  (( ${#names[@]} )) && link_named_configs "$engine_dir" "${names[@]}"
  return 0
}

# link_configs for a server whose configs are not *.cfg: link the named files
# from configs/ into <engine_dir>. Names missing from configs/ are skipped, and
# a link to one that has since been deleted is reaped. Same raw-mode opt-out.
# Args: <engine_dir> <name1> [name2 ...]
link_named_configs() {
  plutainer_flag PLUTAINER_USE_RAW_CONFIGS && return 0
  [[ -d "$PLUTAINER_CONFIGS_DIR" ]] || return 0

  local engine_dir="$1" name link
  shift
  mkdir -p "$engine_dir"
  for name in "$@"; do
    link="$engine_dir/$name"
    if [[ -e "$PLUTAINER_CONFIGS_DIR/$name" ]]; then
      link_config_file "$engine_dir" "$PLUTAINER_CONFIGS_DIR/$name"
    elif [[ -L "$link" && ! -e "$link" ]]; then
      echo "[link_configs] reaping dangling: $link" >&2
      rm -f "$link"
    fi
  done
}

# Keep a pristine copy of a seeded config in configs/.defaults/, refreshed from
# the image on every start, so a user can diff their file against today's
# default. Their own file is never touched: seeding only ever fills a gap. A
# seed fix therefore reaches an existing volume as something to compare
# against, not as a change made behind their back. Nothing fans out from here:
# link_configs only globs configs/ itself.
# Args: <source file> [name in .defaults/, default: its basename]
refresh_seed_default() {
  local src="$1" name="${2:-$(basename "$1")}"
  local dir="$PLUTAINER_CONFIGS_DIR/.defaults"
  local dest="$dir/$name"
  [[ -f "$src" ]] || return 0
  if [[ -f "$dest" && "$(sha1sum < "$src")" == "$(sha1sum < "$dest")" ]]; then
    return 0
  fi
  if [[ ! -f "$dir/README.txt" ]]; then
    mkdir -p "$dir" || return 0
    printf '%s\n' \
      "Plutainer's bundled default for each config it seeded, refreshed from the" \
      "image on every start. Edit the files in configs/, not these: this folder" \
      "is overwritten. Compare yours against a default to see what changed." \
      > "$dir/README.txt" 2>/dev/null || true
  fi
  cp -f "$src" "$dest" 2>/dev/null || true
}

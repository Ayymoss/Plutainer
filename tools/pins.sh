#!/bin/bash
#
# The versions and checksums of what the image downloads.
#
# Usage:
#   tools/pins.sh                        # what is pinned, and what is newer
#   tools/pins.sh raise <name>           # move one to its newest release
#   tools/pins.sh raise <name> <version> # or to a certain one
#
# `raise` downloads the files, and writes the version and their checksums where
# they belong. It never runs them. Build and start the image before committing.
#
# Not here, as they have no releases to follow: Activision's servers, the C++
# library from Debian, Goldberg's DLL, and CoD4x's package from its forum.
#
# Needs: bash, curl, sed, sha256sum.
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."

# name | repository | file | variable of the version | variable=address ... | why it is held back
# {ref} is the version, {v} the version without a leading v.
GH=https://github.com
PINS=(
  "plutonium-updater|mxve/plutonium-updater.rs|Dockerfile|PLUTONIUM_UPDATER_REF|PLUTONIUM_UPDATER_SHA256=$GH/mxve/plutonium-updater.rs/releases/download/{ref}/plutonium-updater-x86_64-unknown-linux-gnu.tar.gz|"
  "iw4x-launcher|iw4x/launcher|Dockerfile|IW4X_LAUNCHER_REF|IW4X_LAUNCHER_SHA256=$GH/iw4x/launcher/releases/download/{ref}/launcher-{v}-x86_64-linux-glibc.tar.xz|"
  "cod4x-server|callofduty4x/CoD4x_Server|Dockerfile|COD4X_SERVER_REF|COD4X_SERVER_SHA256=$GH/callofduty4x/CoD4x_Server/releases/download/{ref}/cod4x18_dedrun|"
  "cod4x-client|callofduty4x/CoD4x_Client_pub|Dockerfile|COD4X_CLIENT_REF|COD4X_PATCHV2_SHA256=$GH/callofduty4x/CoD4x_Client_pub/releases/download/{ref}/cod4x_patchv2.ff COD4X_IWD_SHA256=$GH/callofduty4x/CoD4x_Client_pub/releases/download/{ref}/jcod4x_00.iwd|"
  "zk_libcod|ibuddieat/zk_libcod|Dockerfile|ZK_LIBCOD_REF|ZK_LIBCOD_SHA256=$GH/ibuddieat/zk_libcod/releases/download/{ref}/libcod2_debian_no_mysql_nospeex.so ZK_LIBCOD_LNXDED_SHA256=https://raw.githubusercontent.com/ibuddieat/zk_libcod/{ref}/cod2_lnxded|"
  "vcodlib|strfejump/vcodlib-1.5|Dockerfile|VCODLIB_REF|VCODLIB_SHA256=$GH/strfejump/vcodlib-1.5/releases/download/{ref}/vcodlib.so|test-bin10 needs a 32-bit libcurl.so.4"
  "cod2x|callofduty2x/CoD2x|scripts/lib/cod.sh|COD2X_REF|COD2X_SHA256=$GH/callofduty2x/CoD2x/releases/download/v{ref}/CoD2x_{ref}_linux.zip|"
  "steamcmd||Dockerfile||STEAMCMD_SHA256=https://steamcdn-a.akamaihd.net/client/installer/steamcmd_linux.tar.gz|"
)

die() { echo "[pins] ERROR: $*" >&2; exit 1; }

# Both `ARG NAME=value` and `NAME="value"`.
value_of() { sed -nE "s/^(ARG )?$2=\"?([^\" ]*)\"?\$/\2/p" "$1"; }
set_value() { sed -i -E "s/^((ARG )?$2=\"?)[^\" ]*/\1$3/" "$1"; }

# The redirect of releases/latest, as it is not rate-limited like the API.
latest_of() {
  local url
  url="$(curl -fsSL --retry 2 --max-time 30 -o /dev/null -w '%{url_effective}' "$GH/$1/releases/latest")" || return 1
  [[ "$url" == */releases/tag/* ]] && echo "${url##*/}"
}

show() {
  local pin name repo file ref_var held pinned latest state
  for pin in "${PINS[@]}"; do
    IFS='|' read -r name repo file ref_var _ held <<< "$pin"
    [[ -n "$repo" ]] || continue
    pinned="$(value_of "$file" "$ref_var")"
    latest="$(latest_of "$repo")" || latest='?'
    [[ "$pinned" == v* ]] || latest="${latest#v}"
    state=''
    if [[ "$latest" == '?' ]]; then state='could not be looked up'
    elif [[ "$latest" != "$pinned" ]]; then state="newer: $latest${held:+ (held back: $held)}"; fi
    printf '%-18s %-14s %s\n' "$name" "$pinned" "$state"
    if [[ "${GITHUB_ACTIONS:-}" == true && "$state" == newer:* && -z "$held" ]]; then
      echo "::notice title=$name::$latest is out, the image has $pinned. tools/pins.sh raise $name"
    fi
  done
}

raise() {
  local want="$1" ref="${2:-}" pin name repo file ref_var files held item url sum old
  for pin in "${PINS[@]}"; do
    IFS='|' read -r name repo file ref_var files held <<< "$pin"
    [[ "$name" == "$want" ]] && break
  done
  [[ "$name" == "$want" ]] || die "there is no '$want' here"
  [[ -z "$held" ]] || echo "[pins] held back until now: $held"

  if [[ -n "$repo" ]]; then
    old="$(value_of "$file" "$ref_var")"
    [[ -n "$ref" ]] || ref="$(latest_of "$repo")" || die "could not look up the newest release of $repo"
    [[ "$old" == v* ]] || ref="${ref#v}"
    [[ "$ref" =~ ^[A-Za-z0-9._-]+$ ]] || die "'$ref' is not a version"
    echo "[pins] $name: $old -> $ref"
  fi

  # All of them first, so that a failed download changes nothing.
  local -a sums=()
  tmp="$(mktemp)"; trap 'rm -f "$tmp"' EXIT
  for item in $files; do
    url="${item#*=}"; url="${url//\{ref\}/$ref}"; url="${url//\{v\}/${ref#v}}"
    curl -fsSL --retry 2 -o "$tmp" "$url" || die "could not download $url"
    sum="$(sha256sum < "$tmp" | cut -d' ' -f1)"
    echo "[pins] $sum  $url"
    sums+=("${item%%=*} $sum")
  done

  [[ -z "$repo" ]] || set_value "$file" "$ref_var" "$ref"
  for item in "${sums[@]}"; do set_value "$file" "${item% *}" "${item#* }"; done
}

case "${1:-}" in
  '')    show ;;
  raise) [[ -n "${2:-}" ]] || die "raise what? Run it without arguments for the names"
         raise "$2" "${3:-}" ;;
  *)     die "usage: tools/pins.sh [raise <name> [version]]" ;;
esac

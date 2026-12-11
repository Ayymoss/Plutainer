#!/bin/bash
#
# Preview, or run now, the v2 -> v3 volume upgrade.
#
# A v3 image does this on its own at every start, so this script is optional:
# it exists to see in advance what the first v3 start will move. Pass the same
# PLUTAINER_GAME (and PLUTAINER_MOD, if any) and mounts as the server uses:
#
#   docker run --rm \
#     -e PLUTAINER_GAME=t6zm \
#     -v <gamefiles>:/home/plutainer/gamefiles:ro \
#     -v <your_app_volume>:/home/plutainer/app \
#     --entrypoint /home/plutainer/.plutainer/migrate-v2-to-v3.sh \
#     ghcr.io/ayymoss/plutainer:v3 --dry-run
#
# Without --dry-run it makes the same moves the server would, and writes the
# layout 3 marker. Every move is listed in app/.plutainer-moves.log.
#
set -euo pipefail
cd "$(dirname "$0")"
source ./lib/core.sh

DRY_RUN=false
[[ "${1:-}" == "--dry-run" ]] && DRY_RUN=true

marker="$PLUTAINER_APP_DIR/.plutainer-version"
v="$(cat "$marker" 2>/dev/null || echo "")"
case "$v" in
  2|3) ;;
  "") echo "[ERROR] $PLUTAINER_APP_DIR has no .plutainer-version: not a v2 volume (a v1 volume needs migrate-v1-to-v2.sh first)." >&2; exit 1 ;;
  *)  echo "[ERROR] Volume layout '$v' is not one this script knows." >&2; exit 1 ;;
esac

detect_game_type || { echo "[ERROR] Set PLUTAINER_GAME to the server's game." >&2; exit 1; }
echo "[INFO] Volume layout $v, game ${GAME_NAME} (${GAME_TYPE})."

entries=""
case "$GAME_TYPE" in
  cod)   entries="$COD_USER_DIRS" ;;
  steam) for e in $STEAM_USER_DIRS; do entries+=" $STEAM_DATA_DIR/$e"; done ;;
esac
[[ -n "${entries// }" ]] || { echo "[INFO] Nothing to move for ${GAME_NAME}."; }

$DRY_RUN && export ADOPT_DRY_RUN=1
for e in $entries; do
  adopt_user_dir "${e%%=*}" "${e#*=}" || true
done

if $DRY_RUN; then
  [[ "$v" == 2 ]] && echo "[DRY-RUN] would write layout 3 to $marker"
  exit 0
fi
check_volume_version
echo "[INFO] Done. Layout $(cat "$marker")."

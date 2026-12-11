#!/bin/bash
#
# Liveness check. Healthy means the server named a map it is running — not
# merely that a process exists or that a socket accepted a connection.
#
# Three protocols cover every family. The first two share the strongest bar;
# the last is the best Nebula exposes without joining the game:
#
#   Quake3   Call of Duty engines. Unauthenticated `getstatus`, falling back to
#            `getinfo`. Preferred over RCON `status` because both are handled by
#            the same connectionless path in the same server frame loop and both
#            read the map from the same cvar, so their failure detection is
#            identical — while RCON additionally depends on rcon_password, which
#            every bundled seed ships empty. A perfectly healthy first-run
#            server could never have reported healthy.
#
#   A2S      SteamCMD games. Valve's A2S_INFO, the query behind the Steam server
#            browser. Also unauthenticated, and it also reports a map, so
#            "healthy" keeps meaning "actually serving" rather than degrading to
#            "a TCP connect succeeded".
#
#   Listener Nebula. Its WebSocket handshake is not a public status protocol,
#            so inspect the kernel's TCP listener table without connecting.
#            This avoids generating a malformed-handshake exception in the
#            server log or pretending to join the multiplayer session.
#
# Which one a game uses comes from its family table.
#
set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/lib/core.sh"

# --- Step 0: A held container says why ---
# hold_indefinitely leaves its reason here, so `docker inspect` shows the real
# problem instead of "did not report a loaded map". entrypoint.sh clears it on
# every start.
if [[ -s "$PLUTAINER_HOLD_FILE" ]]; then
  echo "[ERROR] Plutainer is holding instead of starting the server:"
  cat "$PLUTAINER_HOLD_FILE"
  exit 1
fi

# --- Step 1: Detect Game Type ---
echo "[INFO] Detecting server type..."
detect_game_type || exit 1
echo "       - ${GAME_TYPE} server detected (${GAME_NAME})."

# --- Step 2: Check if health checks are explicitly disabled ---
if ! plutainer_flag PLUTAINER_HEALTHCHECK; then
  echo "[INFO] Health check is disabled by environment variable."
  exit 0
fi

# --- Step 3: Determine the correct port to check ---
# The query port, which is the game port except where the family table gives a
# game its own (see resolve_query_port in lib/core.sh).
resolve_query_port || exit 1
HEALTHCHECK_PORT="$QUERY_PORT"
echo "[INFO] Server port: ${HEALTHCHECK_PORT}"


# --- Step 4: Query the server ---
echo "[INFO] Querying server at 127.0.0.1:${HEALTHCHECK_PORT}..."

# The cod family is always Quake3; the steam family names its query in the
# table, because those games share no engine.
HEALTHCHECK_QUERY="quake3"
[[ "${GAME_TYPE}" == "steam" ]] && HEALTHCHECK_QUERY="${STEAM_QUERY}"
[[ "${GAME_TYPE}" == "nebula" ]] && HEALTHCHECK_QUERY="${NEBULA_QUERY}"

if [[ "${HEALTHCHECK_QUERY}" == "a2s" ]]; then
  QUERY_HOSTS="$(plutainer_query_hosts)"
  RESPONSE=$(python3 -c "
import sys
sys.path.insert(0, '${SCRIPT_DIR}')
from protocols import a2s

# Source servers answer only on the container's own address, not on loopback.
# See plutainer_query_hosts() in lib/core.sh.
problems = []
for host in '${QUERY_HOSTS}'.split():
    try:
        info = a2s.query_info(host, ${HEALTHCHECK_PORT}, timeout=2.0, retries=1)
    except Exception as e:
        problems.append('%s: %s' % (host, e))
        continue

    game_map = (info.get('map') or '').strip()
    if not game_map:
        problems.append('%s: answered A2S but named no map' % host)
        continue

    print('map: %s (%d/%d players, via A2S on %s)'
          % (game_map, info['players'], info['max_players'], host))
    sys.exit(0)

print('; '.join(problems), file=sys.stderr)
sys.exit(1)
") || {
    echo "[ERROR] Server did not report a loaded map on port ${HEALTHCHECK_PORT}." >&2
    exit 1
  }

elif [[ "${HEALTHCHECK_QUERY}" == "listener" ]]; then
  RESPONSE=$(python3 -c "
import sys

wanted = format(${HEALTHCHECK_PORT}, '04X')
for table in ('/proc/net/tcp', '/proc/net/tcp6'):
    try:
        rows = open(table, encoding='ascii').read().splitlines()[1:]
    except OSError:
        continue
    for row in rows:
        fields = row.split()
        local_port = fields[1].rsplit(':', 1)[-1].upper()
        state = fields[3]
        if local_port == wanted and state == '0A':
            # Deliberately not called 'map:' — this check cannot know one, and
            # saying so keeps it honest against the other two.
            print('kernel reports a TCP listener')
            sys.exit(0)

print('no TCP listener found', file=sys.stderr)
sys.exit(1)
") || {
    echo "[ERROR] Nothing is listening on TCP port ${HEALTHCHECK_PORT}." >&2
    exit 1
  }

elif [[ "${HEALTHCHECK_QUERY}" == "quake3" ]]; then
  RESPONSE=$(python3 -c "
import sys
sys.path.insert(0, '${SCRIPT_DIR}')
from protocols import quake3

# Engines disagree on the key's case: iw4x/t4/t5/t6 answer 'mapname', BO3
# answers 'MapName'. Match case-insensitively rather than guessing per game.
MAP_KEYS = ('mapname', 'sv_mapname')

# getstatus first, getinfo second, and the order matters both ways:
#   * IW5 (MW3) does not answer getstatus at all — only getinfo.
#   * BO3 answers both, but its infoResponse advertises the lobby's map while
#     statusResponse reports the map actually running, so preferring getinfo
#     would report the wrong map on a healthy server.
QUERIES = ('getstatus', 'getinfo')

# A map name alone is not proof the server is hosting one. Measured on BO3
# after a drop: the game shut down, the lobby could not be rebuilt, no map was
# ever hosted again — and getinfo kept answering with the LAST map's name
# while sv_running read 0. The port answers, the reply looks right, and the
# server is dead. Where the engine reports sv_running, believe it over the
# name; engines that do not report it are unaffected.
RUNNING_KEYS = ('sv_running',)

server = quake3.Quake3Server('127.0.0.1:${HEALTHCHECK_PORT}')

problems = []
for query in QUERIES:
    try:
        values = server.query_values(query)
    except Exception as e:
        problems.append('%s: %s' % (query, e))
        continue

    running = None
    for key, value in values.items():
        if key.strip().lower() in RUNNING_KEYS:
            running = (value or '').strip()

    if running is not None and running in ('0', 'false'):
        problems.append('%s: answered but sv_running is %s — no map is hosted'
                        % (query, running))
        continue

    for key, value in values.items():
        if key.strip().lower() in MAP_KEYS and (value or '').strip():
            print('map: %s (via %s)' % (value.strip(), query))
            sys.exit(0)

    problems.append('%s: replied without a map name' % query)

print('; '.join(problems), file=sys.stderr)
sys.exit(1)
") || {
    echo "[ERROR] Server did not report a loaded map on port ${HEALTHCHECK_PORT}." >&2
    exit 1
  }

else
  echo "[ERROR] Unknown health check query '${HEALTHCHECK_QUERY}' for ${GAME_NAME}." >&2
  echo "[ERROR] This is a bug in Plutainer's game table, not a configuration problem." >&2
  exit 1
fi

# --- Step 5: Let log-watcher catch up, once ---
# A sidecar started with `depends_on: condition: service_healthy` bind-mounts
# app/logs/<name>.log the moment this check first passes. log-watcher creates
# that symlink on its next poll, up to PLUTAINER_LOG_POLL_INTERVAL later, and a
# bind mount of a path that does not exist yet makes Docker create a directory
# there instead. Measured on BOIII: games_mp.log written at :40.9, healthy at
# :41.7, IW4MAdmin started at :42.2, symlink placed at :42.8, so IW4MAdmin got a
# directory. Holding the first pass for one poll closes that window. Later
# passes skip it; entrypoint.sh clears the marker on every start.
if [[ "${GAME_TYPE}" == "cod" && ! -e "$PLUTAINER_HEALTHY_ONCE_FILE" ]] \
   && plutainer_flag PLUTAINER_LOG_SYMLINKS; then
  _poll="${PLUTAINER_LOG_POLL_INTERVAL:-2}"
  [[ "$_poll" =~ ^[0-9]+$ ]] || _poll=2
  (( _poll > 6 )) && _poll=6   # stay well inside the 10s HEALTHCHECK timeout
  sleep $(( _poll + 1 ))
  : > "$PLUTAINER_HEALTHY_ONCE_FILE" 2>/dev/null || true
fi

# --- Step 6: Report ---
echo "[OK] Health check passed: ${GAME_NAME} is responsive on port ${HEALTHCHECK_PORT} (${RESPONSE})."
exit 0

#!/usr/bin/env bash
# Write worldserver.conf and authserver.conf for a native Linux install of firelands-cata.
#
# The shipped .conf.dist files log in as firelands/firelands to firelands_* databases, read
# client data from the folder worldserver is started in (DataDir = "."), log there too, and
# leave SourceDirectory and MySQLExecutable empty, which stops the updater. This copies each
# .conf.dist to .conf and sets, in both files:
#   - the database logins (DB_HOST, DB_PORT, DB_USER, DB_PASS) and names
#   - LogsDir (absolute, created if missing)
#   - SourceDirectory and MySQLExecutable, so worldserver can apply data/sql/updates
# and in worldserver.conf also DataDir (absolute, created if missing).
#
# Usage:
#   DB_USER=cata DB_PASS='choose-a-password' ./configure.sh <server-prefix> <source-dir>
#   (optional: DB_HOST, DB_PORT, AUTH_DB, CHAR_DB, WORLD_DB, HOTFIX_DB,
#    FORCE=1 to overwrite .conf files, ALLOW_ROOT=1 to run as root)
#
# <server-prefix> is CMAKE_INSTALL_PREFIX from the build (it has bin/ and etc/), <source-dir>
# the firelands-cata checkout (it has data/sql).
set -euo pipefail

PREFIX=$(realpath "${1:?usage: configure.sh <server-prefix> <source-dir>}")
SRC=$(realpath "${2:?usage: configure.sh <server-prefix> <source-dir>}")
DB_HOST=${DB_HOST:-127.0.0.1}
DB_PORT=${DB_PORT:-3306}
DB_USER=${DB_USER:?set DB_USER}
DB_PASS=${DB_PASS:?set DB_PASS}
AUTH_DB=${AUTH_DB:-cata_auth}
CHAR_DB=${CHAR_DB:-cata_characters}
WORLD_DB=${WORLD_DB:-cata_world}
HOTFIX_DB=${HOTFIX_DB:-cata_hotfixes}
ETC="$PREFIX/etc"
DATA="$PREFIX/data"
LOGS="$PREFIX/logs"
MYSQL_BIN=$(command -v mysql || true)

if [ "$(id -u)" = 0 ] && [ "${ALLOW_ROOT:-0}" != 1 ]; then
    echo "error: run this as the user that runs the servers, not root; the .conf files are made" >&2
    echo "       readable by their owner only (ALLOW_ROOT=1 if root really runs the servers)" >&2
    exit 1
fi
for service in worldserver authserver; do
    [ -f "$ETC/$service.conf.dist" ] || { echo "error: $ETC/$service.conf.dist not found (run cmake --install first)" >&2; exit 1; }
done
[ -d "$SRC/data/sql/updates" ] || { echo "error: $SRC/data/sql/updates not found; <source-dir> must be the firelands-cata checkout" >&2; exit 1; }
[ -n "$MYSQL_BIN" ] || { echo "error: the mysql client is not installed; the updater needs it" >&2; exit 1; }
case "$DB_PASS$DB_USER" in *[\;\"\#\&\\]*) echo "error: DB_USER/DB_PASS must not contain ; \" # & or \\" >&2; exit 1;; esac

mkdir -p "$DATA" "$LOGS"

# set_key <file> <key> <value>: replace the "Key = ..." line, keeping the file's layout
set_key() {
    grep -qE "^$2[[:space:]]*=" "$1" || { echo "error: $2 not found in $1" >&2; exit 1; }
    sed -i -E "s#^($2[[:space:]]*=).*#\1 \"$3\"#" "$1"
}

# db_info <database>: a connection string in the core's "host;port;user;password;database" form
db_info() { printf '%s;%s;%s;%s;%s' "$DB_HOST" "$DB_PORT" "$DB_USER" "$DB_PASS" "$1"; }

for service in worldserver authserver; do
    conf="$ETC/$service.conf"
    if [ -f "$conf" ] && [ "${FORCE:-0}" != "1" ]; then
        echo "keeping existing $conf (FORCE=1 overwrites it)"
        continue
    fi
    cp "$ETC/$service.conf.dist" "$conf"
    set_key "$conf" LoginDatabaseInfo "$(db_info "$AUTH_DB")"
    set_key "$conf" LogsDir "$LOGS"
    set_key "$conf" SourceDirectory "$SRC"
    set_key "$conf" MySQLExecutable "$MYSQL_BIN"
    if [ "$service" = worldserver ]; then
        set_key "$conf" WorldDatabaseInfo "$(db_info "$WORLD_DB")"
        set_key "$conf" CharacterDatabaseInfo "$(db_info "$CHAR_DB")"
        set_key "$conf" HotfixDatabaseInfo "$(db_info "$HOTFIX_DB")"
        set_key "$conf" DataDir "$DATA"
    fi
    chmod 600 "$conf"
    echo "wrote $conf"
done
echo "DataDir: $DATA (put dbc, Cameras, maps, vmaps and mmaps here)"

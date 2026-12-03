#!/usr/bin/env bash
# Fill the firelands-cata databases, or load the TDB 4.3.4 reference database.
#
#   DB_USER=cata DB_PASS='choose-a-password' ./install_databases.sh <source-dir>
#   DB_USER=cata DB_PASS='choose-a-password' ./install_databases.sh --tdb <tdb-folder>
#
# With <source-dir> (the firelands-cata checkout): the core keeps its full base databases in
# the repository, one file per table, in data/sql/base/db_auth, db_characters, db_world and
# db_hotfixes. Each folder is imported into its database (cata_auth, cata_characters,
# cata_world, cata_hotfixes; override with AUTH_DB, CHAR_DB, WORLD_DB, HOTFIX_DB). This is
# what worldserver's Updates.AutoSetup would do on first start, done up front so a failure
# shows here with the file name. It does not apply data/sql/updates: worldserver does that
# itself on every start and records each file in the database's `updates` table.
#
# With --tdb <tdb-folder> (TDB_full_434.09_2014_10_19 from xxciv/zrbfa_wdbdumps, a plain,
# compressed or split dump): the dump goes into TDB_DB (default cata_tdb434). That is
# TrinityCore's 2014 world database for 4.3.4, in the old layout (separate loot tables,
# item_template, locales_*), which firelands-cata can't read; it is there to compare spawns,
# quests and scripts against and to port fixes from.
#
# The databases must exist (install.sh's "system" step creates them) and be empty; the script
# refuses to touch a database that already holds tables.
set -euo pipefail

MODE=core
if [ "${1:-}" = --tdb ]; then MODE=tdb; shift; fi
DIR=$(realpath "${1:?usage: install_databases.sh <source-dir> | --tdb <tdb-folder>}")
DB_HOST=${DB_HOST:-localhost}
DB_PORT=${DB_PORT:-3306}
DB_USER=${DB_USER:?set DB_USER}
DB_PASS=${DB_PASS:?set DB_PASS}
AUTH_DB=${AUTH_DB:-cata_auth}
CHAR_DB=${CHAR_DB:-cata_characters}
WORLD_DB=${WORLD_DB:-cata_world}
HOTFIX_DB=${HOTFIX_DB:-cata_hotfixes}
TDB_DB=${TDB_DB:-cata_tdb434}

command -v mysql >/dev/null || { echo "error: the mysql client is not installed" >&2; exit 1; }
export MYSQL_PWD="$DB_PASS"
MYSQL=(mysql -u"$DB_USER" -h"$DB_HOST" -P"$DB_PORT" --max-allowed-packet=1G --default-character-set=utf8mb4)

tables_in() { "${MYSQL[@]}" -N -e "SELECT COUNT(*) FROM information_schema.tables WHERE table_schema = '$1'"; }
count() { "${MYSQL[@]}" -N -e "SELECT COUNT(*) FROM \`$1\`.\`$2\`" 2>/dev/null || echo "missing"; }

require_empty() {
    local db n
    for db in "$@"; do
        "${MYSQL[@]}" -e "CREATE DATABASE IF NOT EXISTS \`$db\` DEFAULT CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci" \
            || { echo "error: can't create or use database $db as $DB_USER" >&2; exit 1; }
        n=$(tables_in "$db")
        if [ "$n" != 0 ]; then
            echo "error: database '$db' already has $n tables; drop it or choose another name" >&2
            exit 1
        fi
    done
}

# ---------------------------------------------------------------------------------------------
if [ "$MODE" = tdb ]; then
    # one dump in the folder, plain or compressed, maybe split into .part-aa, .part-ab, ...
    mapfile -t names < <(find "$DIR" -maxdepth 1 -type f -name '*.sql*' \
        | sed -E 's/\.(part-[a-z0-9]+|[0-9]{3})$//' | grep -E '\.sql(\.gz|\.xz)?$' | sort -u)
    [ "${#names[@]}" = 1 ] || { echo "error: expected one dump in $DIR, found ${#names[@]}" >&2; exit 1; }
    dump=${names[0]}
    case "$dump" in *.xz) unpack=(xz -dc) ;; *.gz) unpack=(gzip -dc) ;; *) unpack=(cat) ;; esac
    command -v "${unpack[0]}" >/dev/null || { echo "error: ${unpack[0]} is not installed" >&2; exit 1; }
    if [ -f "$dump" ]; then files=("$dump"); else mapfile -t files < <(ls "$dump".* | sort); fi

    require_empty "$TDB_DB"
    echo ">>> $TDB_DB < $(basename "$dump") (${#files[@]} file(s))"
    # The dump was made on MySQL 5.6 with zero dates in a few defaults; a non-strict session
    # mode lets MySQL 8.4 take it as it is.
    { echo "SET SESSION sql_mode = 'NO_ENGINE_SUBSTITUTION';"
      cat "${files[@]}" | "${unpack[@]}" | sed -E '/^CREATE DATABASE /d; /^USE `[^`]*`;/d'
    } | "${MYSQL[@]}" "$TDB_DB"
    echo "$TDB_DB: $(tables_in "$TDB_DB") tables, version: $("${MYSQL[@]}" -N -e "SELECT db_version FROM \`$TDB_DB\`.version" 2>/dev/null || echo '?')"
    echo "creatures: $(count "$TDB_DB" creature), gameobjects: $(count "$TDB_DB" gameobject)," \
         "quests: $(count "$TDB_DB" quest_template)"
    exit 0
fi

# ---------------------------------------------------------------------------------------------
BASE="$DIR/data/sql/base"
for d in db_auth db_characters db_world db_hotfixes; do
    ls "$BASE/$d"/*.sql >/dev/null 2>&1 || { echo "error: $BASE/$d has no .sql files; is $DIR a firelands-cata checkout?" >&2; exit 1; }
done
require_empty "$AUTH_DB" "$CHAR_DB" "$WORLD_DB" "$HOTFIX_DB"

# import <folder> <database>: every table file of the folder, in one session
import() {
    local files=("$1"/*.sql)
    echo ">>> $2 < ${1#"$DIR"/} (${#files[@]} tables)"
    { echo "SET SESSION sql_mode = 'NO_ENGINE_SUBSTITUTION';"
      cat "${files[@]}"
    } | "${MYSQL[@]}" "$2"
}

import "$BASE/db_auth" "$AUTH_DB"
import "$BASE/db_characters" "$CHAR_DB"
import "$BASE/db_hotfixes" "$HOTFIX_DB"
import "$BASE/db_world" "$WORLD_DB"

echo
for db in "$AUTH_DB" "$CHAR_DB" "$WORLD_DB" "$HOTFIX_DB"; do
    echo "$db: $(tables_in "$db") tables"
done
echo "creatures: $(count "$WORLD_DB" creature), gameobjects: $(count "$WORLD_DB" gameobject)," \
     "quests: $(count "$WORLD_DB" quest_template), realms: $(count "$AUTH_DB" realmlist)"
echo "Done. Start worldserver once to apply data/sql/updates (guide, step 7)."

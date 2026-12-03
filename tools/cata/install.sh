#!/usr/bin/env bash
# Install a firelands-cata (Cataclysm 4.3.4, client build 15595) server on Debian 13 (trixie), from
# a fresh VM to servers that are ready to start. The guide (docs/firelands-cata-debian13.md)
# explains every step; this script runs them in order.
#
# Two parts, because packages need root and the server must not run as root:
#
#   system  (as root)       build tools and libraries, MySQL 8.4 LTS from Oracle's APT repository,
#                           MySQL settings, the four databases and their "cata" user
#   server  (as your user)  clone firelands-cata, apply our patches, compile and install, fill the
#                           databases from the core's data/sql/base, load the TDB 4.3.4 reference
#                           database, write worldserver.conf and authserver.conf, set the realm
#   all     (as root)       both: "system", then "server" as CATA_USER
#
# Quick start, from a root shell (su -, with the dash):
#
#   CATA_USER=four REALM_ADDRESS=192.168.x.x ./install.sh all
#
# Settings (environment variables):
#   CATA_USER            all: the Linux user that builds and runs the servers (required)
#   CATA_HOME            where everything goes (default ~/cata of that user): source/, server/, dumps/
#   MYSQL_ROOT_PASSWORD  MySQL root password. A fresh MySQL install gets it as its root password;
#                        an existing one is logged in with it. Asked for when unset.
#   DB_USER, DB_PASS     the server's MySQL account (default cata / generated). "all" generates
#                        a password when DB_PASS is unset and saves it in $CATA_HOME/.db-password;
#                        "server" on its own reads it from there when DB_PASS is unset.
#   REALM_ADDRESS        the VM's LAN address for the realm list (default 127.0.0.1). The realm list
#                        is only changed on a fresh install or when REALM_ADDRESS/REALM_NAME is set.
#   REALM_NAME           the realm's name in the realm list (default "zrcata")
#   JOBS                 compile jobs (default: number of CPUs, fewer if RAM is short)
#   TOOLS                1 (default) builds mapextractor, vmap4extractor, vmap4assembler and
#                        mmaps_generator; 0 leaves them out
#   TDB_REFERENCE        1 (default) loads the TDB 434.09 world dump from xxciv/zrbfa_wdbdumps into
#                        its own database (cata_tdb434), for comparing and porting fixes. The server
#                        never reads it. 0 skips it.
#   CORE_REPO, CORE_REF  firelands-cata repository and branch/commit
#                        (default Legends-of-Azeroth/firelands-cata master)
#   DUMPS_REPO           where the TDB dump comes from (default xxciv/zrbfa_wdbdumps)
#   MYSQL_APT_CONFIG     version of Oracle's mysql-apt-config package (default 0.8.36-1)
#
# Safe to run again: packages are skipped when installed, the clone is updated instead of
# recreated, databases that already hold tables are left alone, .conf files are kept.
set -euo pipefail

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
STEP=${1:-}
DB_USER=${DB_USER:-cata}
AUTH_DB=cata_auth CHAR_DB=cata_characters WORLD_DB=cata_world HOTFIX_DB=cata_hotfixes
TDB_DB=cata_tdb434
CORE_REPO=${CORE_REPO:-https://github.com/Legends-of-Azeroth/firelands-cata.git}
CORE_REF=${CORE_REF:-master}
DUMPS_REPO=${DUMPS_REPO:-https://github.com/xxciv/zrbfa_wdbdumps.git}
TDB_DIR=TDB_full_434.09_2014_10_19
MYSQL_APT_CONFIG=${MYSQL_APT_CONFIG:-0.8.36-1}
TOOLS=${TOOLS:-1}
TDB_REFERENCE=${TDB_REFERENCE:-1}
# The realm list is only changed on a fresh install, or when one of these is given.
REALM_SET=0
REALM_ADDRESS_IN=${REALM_ADDRESS:-} REALM_NAME_IN=${REALM_NAME:-}
REALM_ADDRESS=${REALM_ADDRESS:-127.0.0.1}
REALM_NAME=${REALM_NAME:-zrcata}

say()  { printf '\n\033[1m==> %s\033[0m\n' "$*"; }
die()  { echo "error: $*" >&2; exit 1; }
usage() { sed -n '2,/^set -euo/p' "$0" | sed '$d; s/^# \{0,1\}//'; exit "${1:-0}"; }

case "$DB_USER$REALM_NAME" in *[\'\"\;\`\\]*) die "DB_USER and REALM_NAME must not contain quotes, ; or \\";; esac
[[ "$REALM_ADDRESS" =~ ^[A-Za-z0-9.:-]+$ ]] || die "REALM_ADDRESS must be an address or host name"
case "$TOOLS$TDB_REFERENCE" in [01][01]) ;; *) die "TOOLS and TDB_REFERENCE are 0 or 1";; esac

# ---------------------------------------------------------------------------------------------
# system: as root
# ---------------------------------------------------------------------------------------------

mysql_root() { MYSQL_PWD="${MYSQL_ROOT_PASSWORD:-}" mysql -u root "$@"; }

start_mysql() {
    if [ -d /run/systemd/system ]; then
        systemctl enable --now mysql >/dev/null 2>&1 || true
        systemctl restart mysql
    else
        # no systemd (a container): start the server by hand
        service mysql restart >/dev/null 2>&1 || {
            install -d -o mysql -g mysql /var/run/mysqld
            (mysqld_safe >/dev/null 2>&1 &)
        }
    fi
    for _ in $(seq 60); do mysqladmin ping --silent 2>/dev/null && return; sleep 1; done
    die "MySQL didn't start; see /var/log/mysql/error.log"
}

step_system() {
    [ "$(id -u)" = 0 ] || die "the system step needs root: run 'su -' (with the dash) first"
    [ -n "${DB_PASS:-}" ] || die "set DB_PASS, the password for the $DB_USER MySQL user"
    if ! grep -q '^VERSION_CODENAME=trixie' /etc/os-release 2>/dev/null; then
        echo "warning: this isn't Debian 13 (trixie); package names may differ" >&2
    fi

    say "Build tools and libraries"
    export DEBIAN_FRONTEND=noninteractive
    apt-get update
    # The core asks for Boost system, filesystem, thread, program_options, iostreams and regex
    # (deps/boost/CMakeLists.txt); "system" is header-only since Boost 1.69, so its -dev
    # package is the plain headers.
    apt-get install -y git cmake ninja-build g++ tmux wget gnupg ca-certificates lsb-release \
        xz-utils gzip openssl \
        libssl-dev libbz2-dev libreadline-dev libncurses-dev zlib1g-dev \
        libboost-dev libboost-filesystem-dev libboost-thread-dev libboost-program-options-dev \
        libboost-iostreams-dev libboost-regex-dev

    say "MySQL 8.4 LTS from Oracle's APT repository"
    if dpkg -s mariadb-server >/dev/null 2>&1; then
        die "MariaDB is installed; this guide uses MySQL 8.4 (remove mariadb-server first, or create the databases yourself and run the server step)"
    fi
    if ! dpkg -s mysql-server >/dev/null 2>&1; then
        if [ -z "${MYSQL_ROOT_PASSWORD:-}" ]; then
            read -r -s -p "Choose a MySQL root password: " MYSQL_ROOT_PASSWORD; echo
            [ -n "$MYSQL_ROOT_PASSWORD" ] || die "MYSQL_ROOT_PASSWORD is empty"
        fi
        if ! dpkg -s mysql-apt-config >/dev/null 2>&1; then
            wget -q "https://dev.mysql.com/get/mysql-apt-config_${MYSQL_APT_CONFIG}_all.deb" -O /tmp/mysql-apt-config.deb
            echo "mysql-apt-config mysql-apt-config/select-server select mysql-8.4-lts" | debconf-set-selections
            dpkg -i /tmp/mysql-apt-config.deb
            rm -f /tmp/mysql-apt-config.deb
            apt-get update
        fi
        apt-cache policy mysql-server | grep -q repo.mysql.com \
            || die "apt has no mysql-server from repo.mysql.com; the mysql-apt-config step failed"
        debconf-set-selections <<EOF
mysql-community-server mysql-community-server/root-pass password $MYSQL_ROOT_PASSWORD
mysql-community-server mysql-community-server/re-root-pass password $MYSQL_ROOT_PASSWORD
EOF
        apt-get install -y mysql-server libmysqlclient-dev
    else
        apt-get install -y libmysqlclient-dev
    fi

    # Settings for the big world import, and the non-strict SQL mode TrinityCore-based cores
    # expect (the same values as our BFA server).
    cat > /etc/mysql/mysql.conf.d/cata.cnf <<'EOF'
[mysqld]
sql_mode             = NO_ENGINE_SUBSTITUTION
max_allowed_packet   = 1G
wait_timeout         = 28800
character-set-server = utf8mb4
collation-server     = utf8mb4_unicode_ci
EOF
    start_mysql

    if ! mysql_root -e ';' 2>/dev/null; then
        read -r -s -p "MySQL root password: " MYSQL_ROOT_PASSWORD; echo
        mysql_root -e ';' || die "can't log in to MySQL as root"
    fi

    say "Databases and the $DB_USER user"
    local db sql=""
    for db in "$AUTH_DB" "$CHAR_DB" "$WORLD_DB" "$HOTFIX_DB" "$TDB_DB"; do
        sql+="CREATE DATABASE IF NOT EXISTS \`$db\` DEFAULT CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;"
    done
    # The updater creates and alters tables on every start, so full rights on each database,
    # as in the core's data/sql/create/create_mysql.sql (without its GRANT OPTION).
    local pw=${DB_PASS//\'/\'\'}
    sql+="CREATE USER IF NOT EXISTS '$DB_USER'@'localhost' IDENTIFIED BY '$pw';"
    sql+="ALTER USER '$DB_USER'@'localhost' IDENTIFIED BY '$pw';"
    for db in "$AUTH_DB" "$CHAR_DB" "$WORLD_DB" "$HOTFIX_DB" "$TDB_DB"; do
        sql+="GRANT ALL PRIVILEGES ON \`$db\`.* TO '$DB_USER'@'localhost';"
    done
    mysql_root -e "$sql"
    echo "databases $AUTH_DB, $CHAR_DB, $WORLD_DB, $HOTFIX_DB, $TDB_DB and user $DB_USER@localhost are ready"
}

# ---------------------------------------------------------------------------------------------
# server: as the user that runs the servers
# ---------------------------------------------------------------------------------------------

# clone_or_update <repo> <ref> <dir>
clone_or_update() {
    if [ -d "$3/.git" ]; then
        git -C "$3" fetch --quiet origin "$2"
        if [ -n "$(git -C "$3" status --porcelain --untracked-files=no)" ]; then
            echo "$3 has local changes (our patches); leaving it at $(git -C "$3" rev-parse --short HEAD)"
        else
            git -C "$3" checkout --quiet --detach FETCH_HEAD
        fi
    else
        git clone --quiet "$1" "$3"
        git -C "$3" checkout --quiet "$2"
    fi
    echo "$3: $(git -C "$3" log -1 --format='%h %cs %s')"
}

# fetch_tdb <dir>: only the TDB 4.3.4 folder of the dumps repository (a sparse, blobless clone;
# the whole repository is over 1 GB)
fetch_tdb() {
    if [ -d "$1/.git" ]; then
        git -C "$1" pull --quiet --ff-only || echo "warning: couldn't update $1; using what is there" >&2
    else
        git clone --quiet --depth 1 --filter=blob:none --sparse "$DUMPS_REPO" "$1"
        git -C "$1" sparse-checkout set "$TDB_DIR"
    fi
    [ -d "$1/$TDB_DIR" ] || die "$DUMPS_REPO has no $TDB_DIR folder"
}

# apply_patches <source-dir>: tools/cata/series lists our patches in order (one per line, # comments)
apply_patches() {
    local series="$SCRIPT_DIR/series" p
    [ -f "$series" ] || return 0
    while read -r p; do
        p=${p%%#*}; p=${p//[[:space:]]/}
        [ -n "$p" ] || continue
        if git -C "$1" apply --check -R "$SCRIPT_DIR/$p" 2>/dev/null; then
            echo "already applied: $p"
        else
            git -C "$1" apply "$SCRIPT_DIR/$p"
            echo "applied: $p"
        fi
    done < "$series"
}

default_jobs() {
    # about 2.5 GB of RAM per compile job (the big script files need it); never more jobs than CPUs
    local cpus mem_gb
    cpus=$(nproc)
    mem_gb=$(awk '/MemTotal/ {print int($2 / 1024 / 1024)}' /proc/meminfo)
    local by_mem=$(( mem_gb * 2 / 5 )); [ "$by_mem" -ge 1 ] || by_mem=1
    echo $(( cpus < by_mem ? cpus : by_mem ))
}

step_server() {
    [ "$(id -u)" != 0 ] || die "run the server step as your normal user, not root"
    CATA_HOME=${CATA_HOME:-$HOME/cata}
    local src="$CATA_HOME/source" prefix="$CATA_HOME/server" dumps="$CATA_HOME/dumps"
    mkdir -p "$CATA_HOME"
    if [ -z "${DB_PASS:-}" ]; then
        [ -f "$CATA_HOME/.db-password" ] || die "set DB_PASS (the $DB_USER MySQL password from the system step)"
        DB_PASS=$(cat "$CATA_HOME/.db-password")
    fi

    say "Source: firelands-cata ($CORE_REF)"
    clone_or_update "$CORE_REPO" "$CORE_REF" "$src"
    apply_patches "$src"

    say "Configure and compile (${JOBS:=$(default_jobs)} jobs; this takes a while)"
    cmake -S "$src" -B "$src/build" -G Ninja \
        -DCMAKE_BUILD_TYPE=RelWithDebInfo \
        -DCMAKE_INSTALL_PREFIX="$prefix" \
        -DSCRIPTS=static \
        -DTOOLS="$TOOLS"
    cmake --build "$src/build" -j"$JOBS"
    cmake --install "$src/build"

    say "Databases"
    local tables
    tables=$(MYSQL_PWD="$DB_PASS" mysql -u"$DB_USER" -N -e \
        "SELECT COUNT(*) FROM information_schema.tables WHERE table_schema IN ('$AUTH_DB','$CHAR_DB','$WORLD_DB','$HOTFIX_DB')")
    if [ "$tables" = 0 ]; then
        REALM_SET=1    # fresh databases: write name and address, defaults included
        DB_USER="$DB_USER" DB_PASS="$DB_PASS" "$SCRIPT_DIR/install_databases.sh" "$src"
    else
        echo "the databases already hold $tables tables; leaving them alone (worldserver applies"
        echo "new data/sql/updates files itself on its next start, guide section 10)"
    fi

    if [ "$TDB_REFERENCE" = 1 ]; then
        say "Reference database: TDB 434.09 in $TDB_DB (not used by the server)"
        tables=$(MYSQL_PWD="$DB_PASS" mysql -u"$DB_USER" -N -e \
            "SELECT COUNT(*) FROM information_schema.tables WHERE table_schema = '$TDB_DB'")
        if [ "$tables" = 0 ]; then
            fetch_tdb "$dumps"
            DB_USER="$DB_USER" DB_PASS="$DB_PASS" TDB_DB="$TDB_DB" \
                "$SCRIPT_DIR/install_databases.sh" --tdb "$dumps/$TDB_DIR"
        else
            echo "$TDB_DB already holds $tables tables; leaving it alone"
        fi
    fi

    say "Configuration"
    DB_USER="$DB_USER" DB_PASS="$DB_PASS" "$SCRIPT_DIR/configure.sh" "$prefix" "$src"
    # The realm list ships with 127.0.0.1 and the name "Firelands".
    # On a fresh install both are set (defaults included); later, only the ones given.
    local set=()
    [ "$REALM_SET" != 1 ] && [ -z "$REALM_NAME_IN" ] || set+=("name = '$REALM_NAME'")
    [ "$REALM_SET" != 1 ] && [ -z "$REALM_ADDRESS_IN" ] || set+=("address = '$REALM_ADDRESS'" "localAddress = '$REALM_ADDRESS'")
    if [ "${#set[@]}" -gt 0 ]; then
        MYSQL_PWD="$DB_PASS" mysql -u"$DB_USER" "$AUTH_DB" -e \
            "UPDATE realmlist SET $(IFS=,; echo "${set[*]}") WHERE id = 1;"
    fi
    MYSQL_PWD="$DB_PASS" mysql -u"$DB_USER" "$AUTH_DB" -N -e \
        "SELECT CONCAT('realm 1: ', name, ' at ', address, ':', port, ', build ', gamebuild) FROM realmlist WHERE id = 1;"

    say "Done"
    cat <<EOF
Installed to $prefix.

Next (guide sections 6-8):
  1. Client data from a 4.3.4 (15595) client into $prefix/data:
       $SCRIPT_DIR/extract_client_data.sh <client-folder> $prefix
  2. Start worldserver once on its own (tmux); it applies data/sql/updates, then loads the world:
       cd $prefix/bin && ./worldserver
  3. Start authserver in a second tmux window:
       cd $prefix/bin && ./authserver
  4. At the worldserver console, make an account and a GM:
       account create myname mypassword
       account set gmlevel myname 3 -1
  5. In the client, Data/enUS/realmlist.wtf: set realmlist $REALM_ADDRESS
EOF
}

# ---------------------------------------------------------------------------------------------

case "$STEP" in
    system)
        step_system ;;
    server)
        step_server ;;
    all)
        [ "$(id -u)" = 0 ] || die "'all' needs root (su -); it runs the server step as CATA_USER"
        [ -n "${CATA_USER:-}" ] || die "set CATA_USER to the Linux user that builds and runs the servers"
        id "$CATA_USER" >/dev/null 2>&1 || die "no such user: $CATA_USER"
        user_home=$(getent passwd "$CATA_USER" | cut -d: -f6)
        CATA_HOME=${CATA_HOME:-$user_home/cata}
        if [ -z "${DB_PASS:-}" ]; then
            if [ -f "$CATA_HOME/.db-password" ]; then
                DB_PASS=$(cat "$CATA_HOME/.db-password")
            else
                DB_PASS=$(openssl rand -base64 24 | tr -dc 'A-Za-z0-9' | head -c 20)
            fi
        fi
        install -d -o "$CATA_USER" -g "$(id -gn "$CATA_USER")" "$CATA_HOME"
        (umask 077; printf '%s\n' "$DB_PASS" > "$CATA_HOME/.db-password")
        chown "$CATA_USER": "$CATA_HOME/.db-password"
        export DB_PASS
        step_system
        # The user needs to read the scripts (this copy may sit in /root): run them from a copy
        # in CATA_HOME, which stays there for later use (extract_client_data.sh, configure.sh).
        tools="$CATA_HOME/tools"
        mkdir -p "$tools"
        cp -r "$SCRIPT_DIR/." "$tools/"
        chown -R "$CATA_USER": "$tools"
        say "Continuing as $CATA_USER"
        # Without -l, runuser keeps the environment (settings above) and sets HOME to the user's.
        CATA_HOME="$CATA_HOME" DB_USER="$DB_USER" REALM_ADDRESS="$REALM_ADDRESS_IN" REALM_NAME="$REALM_NAME_IN" \
            runuser -u "$CATA_USER" -- env -u MYSQL_ROOT_PASSWORD bash -c 'cd ~ && exec bash "$0" server' "$tools/install.sh"
        echo "The $DB_USER MySQL password is in $CATA_HOME/.db-password (readable by $CATA_USER only)."
        ;;
    -h|--help|help) usage ;;
    *) usage 1 ;;
esac

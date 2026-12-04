# Building firelands-cata on Debian 13

Core: <https://github.com/Legends-of-Azeroth/firelands-cata>, branch `master` (GPL-3.0, Cataclysm
4.3.4, client build 15595, a TrinityCore derivative). The core carries its own full databases in
`data/sql/base`, so no separate content repository is needed.

This guide builds the core natively on a fresh Debian 13 (trixie) VM, creates and fills its
databases, prepares client data and starts the servers. Upstream's
[`doc/unix-installation.md`](https://github.com/Legends-of-Azeroth/firelands-cata/blob/master/doc/unix-installation.md)
is short and marked as not always up to date; this guide fills the gaps for Debian 13. The layout
follows our [BFA guide](https://github.com/xxciv/zrbfacore/blob/main/docs/bfa-havencore-debian13.md)
and [TBC guide](https://github.com/xxciv/zrtbc/blob/main/docs/cmangos-tbc-debian13.md).

**The short way.** [`tools/cata/install.sh`](../tools/cata/install.sh) runs steps 1 to 8 below in
order. From a root shell (`su -`, with the dash):

```sh
apt-get install -y git
git clone https://github.com/xxciv/zrcata.git /root/zrcata
CATA_USER=yourname REALM_ADDRESS=192.168.x.x /root/zrcata/tools/cata/install.sh all
```

It asks for a MySQL root password (or reads `MYSQL_ROOT_PASSWORD`), installs packages and MySQL,
creates the databases, then continues as `yourname`: clones, compiles, fills the databases, loads
the TDB 4.3.4 reference database, writes the `.conf` files and sets the realm address. Everything
lands in `~yourname/cata`. The generated MySQL password for the server's `cata` account is in
`~yourname/cata/.db-password`. Then do step 6 (client data), step 7's first start and step 8's
first account. `install.sh --help` lists every setting. It is safe to run again: databases that
already hold tables and existing `.conf` files are left alone.

**After the short way**, only these are left (the script's closing message prints them too). Its
helper scripts are in `~yourname/cata/tools`:

1. Client data (step 6), inside `tmux`; the movement maps take hours:
   ```sh
   ~/cata/tools/extract_client_data.sh ~/wow-434-client ~/cata/server
   ```
2. First start (step 7). The `.conf` files are already written, so start `worldserver` on its own
   once and let it apply the updates:
   ```sh
   cd ~/cata/server/bin && ./worldserver
   ```
3. `authserver` in a second `tmux` window, and the first account at the `worldserver` console (step 8).
   The realm address is already set.

The sections below are what the script does, by hand. Their commands use the scripts from the
`tools-repo` clone of step 3 (`~/cata/tools-repo/tools/cata/`); after the short way, the same scripts
are in `~/cata/tools/`, and the MySQL password is in `~/cata/.db-password`, so for example:

```sh
DB_USER=cata DB_PASS="$(cat ~/cata/.db-password)" FORCE=1 \
  ~/cata/tools/configure.sh ~/cata/server ~/cata/source
```

## 0. VM sizing

| | Minimum | Comfortable |
|---|---|---|
| CPU | 2 cores | 4 cores or more |
| RAM | 6 GB (or 4 GB plus 2 GB swap) | 8-16 GB |
| Disk | 40 GB | 60 GB (source + build + databases + extracted client data) |

The build directory reaches about 11 GB and `worldserver` alone is 1.2 GB (debug information for
crash backtraces; `strip` it to save space, or build with `-DCMAKE_BUILD_TYPE=Release`). The
compiler needs up to about 2.5 GB per job on the big script files; `install.sh` picks the
number of jobs from the CPUs and RAM (`JOBS=` overrides it). Below that, the compiler gets killed
(`c++: fatal error: Killed signal terminated program cc1plus`); build with fewer jobs or add swap.

## 1. Build tools and libraries

Packages are installed as root; everything else runs as your normal user.

```sh
apt-get update
apt-get install -y git cmake ninja-build g++ tmux wget gnupg ca-certificates lsb-release \
  xz-utils gzip openssl \
  libssl-dev libbz2-dev libreadline-dev libncurses-dev zlib1g-dev \
  libboost-dev libboost-filesystem-dev libboost-thread-dev libboost-program-options-dev \
  libboost-iostreams-dev libboost-regex-dev
```

The core needs CMake 3.18 or newer (Debian 13 has 3.31.6), Boost 1.71 or newer (1.83), OpenSSL 3
(3.5) and a C++17 GCC (14.2). jemalloc, StormLib, recastnavigation and the other libraries it uses
are bundled in `deps/`.

## 2. MySQL 8.4 LTS (not MariaDB)

1. Download `mysql-apt-config_0.8.36-1_all.deb` (or newer) from <https://dev.mysql.com/downloads/repo/apt/>.
2. Install it and select **mysql-8.4-lts** when asked:
   ```sh
   dpkg -i mysql-apt-config_*_all.deb
   apt-get update
   apt-get install -y mysql-server libmysqlclient-dev
   ```
   Oracle's installer asks for a MySQL root password. `install.sh` preseeds both answers, so it
   runs without dialogs.
3. Server settings: a packet size big enough for the world import, and the non-strict SQL mode
   TrinityCore-based cores expect:
   ```sh
   tee /etc/mysql/mysql.conf.d/cata.cnf <<'EOF'
   [mysqld]
   sql_mode             = NO_ENGINE_SUBSTITUTION
   max_allowed_packet   = 1G
   wait_timeout         = 28800
   character-set-server = utf8mb4
   collation-server     = utf8mb4_unicode_ci
   EOF
   systemctl restart mysql
   ```

### The databases and their user

```sh
mysql -u root -p <<'EOF'
CREATE DATABASE cata_auth       DEFAULT CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
CREATE DATABASE cata_characters DEFAULT CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
CREATE DATABASE cata_world      DEFAULT CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
CREATE DATABASE cata_hotfixes   DEFAULT CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
CREATE DATABASE cata_tdb434     DEFAULT CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
CREATE USER 'cata'@'localhost' IDENTIFIED BY 'choose-a-password';
GRANT ALL PRIVILEGES ON `cata_auth`.*       TO 'cata'@'localhost';
GRANT ALL PRIVILEGES ON `cata_characters`.* TO 'cata'@'localhost';
GRANT ALL PRIVILEGES ON `cata_world`.*      TO 'cata'@'localhost';
GRANT ALL PRIVILEGES ON `cata_hotfixes`.*   TO 'cata'@'localhost';
GRANT ALL PRIVILEGES ON `cata_tdb434`.*     TO 'cata'@'localhost';
EOF
```

The updater creates and alters tables on every start, so `cata` gets full rights on its databases
(upstream's `data/sql/create/create_mysql.sql` does the same, plus `GRANT OPTION`, which isn't
needed). `cata_tdb434` is the reference database of step 5.

### Optional: MySQL access from another PC

`install.sh` only creates `cata@localhost`, and MySQL root stays local. To browse the databases
from your PC (HeidiSQL, MySQL Workbench), let MySQL listen on the network and add an account for that
PC's address only, with rights on the five `cata_*` databases:

```sh
echo "bind-address = 0.0.0.0" >> /etc/mysql/mysql.conf.d/cata.cnf
systemctl restart mysql
mysql -u root -p -e "CREATE USER 'cata'@'192.168.x.PC' IDENTIFIED BY 'a-strong-password';
  GRANT ALL PRIVILEGES ON \`cata\\_%\`.* TO 'cata'@'192.168.x.PC';"
```

`'cata'@'192.168.x.PC'` is a separate login from the server's `cata@localhost`, with its own
password; the server's login is unchanged. `ss -ltnp | grep 3306` shows whether MySQL listens on
`0.0.0.0`. Avoid `'root'@'%'`. If the VM has a firewall, open TCP 3306 for that address only.

## 3. Source

As your normal user:

```sh
mkdir -p ~/cata && cd ~/cata
git clone https://github.com/Legends-of-Azeroth/firelands-cata.git source
git clone https://github.com/xxciv/zrcata.git tools-repo
```

`master` is upstream's only branch.

### Our patches

Our changes to the core live under `tools/cata`, listed in order in `tools/cata/series`, which
`install.sh` applies before compiling. There are none yet; the zrbfacore, zrwotlk and zrpandaria548
features (DungeonScale, `.zrxp rate`, solo dungeon finder) are candidates to port. By hand:

```sh
cd ~/cata/source
git apply ../tools-repo/tools/cata/<name>.patch     # in the order tools/cata/series lists
```

## 4. Configure and compile

```sh
cd ~/cata/source
cmake -S . -B build -G Ninja \
  -DCMAKE_BUILD_TYPE=RelWithDebInfo \
  -DCMAKE_INSTALL_PREFIX=$HOME/cata/server \
  -DSCRIPTS=static -DTOOLS=1
cmake --build build -j"$(nproc)"
cmake --install build
```

Run the compile inside `tmux` so it survives a dropped SSH session. If the machine runs out of
memory, use fewer jobs (`-j2`). In-source builds are blocked, hence the separate `build` folder.

| Option | Meaning |
|---|---|
| `-DCMAKE_INSTALL_PREFIX=$HOME/cata/server` | where the install puts `bin/` and `etc/` |
| `-DSCRIPTS=static` | all content scripts built into `worldserver` (the default) |
| `-DTOOLS=1` | also build `mapextractor`, `vmap4extractor`, `vmap4assembler` and `mmaps_generator` (the default; `TOOLS=0` in `install.sh` leaves them out) |
| `-DCMAKE_BUILD_TYPE=RelWithDebInfo` | optimized, with debug information for crash backtraces (the default) |

Afterwards `~/cata/server/bin` holds `worldserver`, `authserver` and the four extractors, and
`~/cata/server/etc` the two `.conf.dist` templates.

## 5. Databases

### The server's databases

Unlike most TrinityCore forks, firelands-cata keeps its full base databases in the repository, one
file per table, in `data/sql/base/db_auth`, `db_characters`, `db_world` (182 tables, about 280 MB)
and `db_hotfixes`. [`tools/cata/install_databases.sh`](../tools/cata/install_databases.sh) imports
each folder into its database:

```sh
DB_USER=cata DB_PASS='choose-a-password' \
  ~/cata/tools-repo/tools/cata/install_databases.sh ~/cata/source
```

It refuses to touch any of the four databases that already holds tables, and ends with:

```
cata_auth: 17 tables
cata_characters: 107 tables
cata_world: 182 tables
cata_hotfixes: 9 tables
creatures: 221728, gameobjects: 78866, quests: 14991, realms: 1
```

It does **not** apply `data/sql/updates`: `worldserver` does that itself at every start (step 7)
and records each file in the database's `updates` table. (`worldserver` could also fill empty
databases itself with `Updates.AutoSetup = 1`; importing up front shows any failure with its file name.)

### The TDB 4.3.4 reference database

[xxciv/zrbfa_wdbdumps](https://github.com/xxciv/zrbfa_wdbdumps) holds `TDB_full_434.09_2014_10_19`,
TrinityCore's last world database for 4.3.4. **firelands-cata can't run on it:** the core's world
database has moved on to a newer layout (all loot in one `world_loot_template`, items in the hotfixes
database, `pool_members`, `trainer`, `*_locale` tables, spawn groups), and 37 of TDB's 160 tables
don't exist in it. It is still the reference for what 4.3.4 looked like in 2014, so `install.sh`
loads it into its own database, `cata_tdb434`, to compare spawns, quests and scripts against and to
port fixes from. The server never reads it. By hand:

```sh
cd ~/cata
git clone --depth 1 --filter=blob:none --sparse https://github.com/xxciv/zrbfa_wdbdumps.git dumps
git -C dumps sparse-checkout set TDB_full_434.09_2014_10_19     # only this folder, about 32 MB
DB_USER=cata DB_PASS='choose-a-password' \
  ~/cata/tools-repo/tools/cata/install_databases.sh --tdb dumps/TDB_full_434.09_2014_10_19
```

```
cata_tdb434: 160 tables, version: TDB 434.09
creatures: 187212, gameobjects: 67589, quests: 14989
```

`TDB_REFERENCE=0 install.sh ...` skips it.

## 6. Client data

The server needs `dbc`, `Cameras`, `maps`, `vmaps` and (optionally, but creatures path badly
without them) `mmaps` extracted from a **4.3.4 (15595)** client. Copy the client to the VM (the
folder with `Wow.exe` and `Data/`), then, after the short way (`install.sh all`):

```sh
~/cata/tools/extract_client_data.sh ~/wow-434-client ~/cata/server
```

or, after the steps by hand:

```sh
~/cata/tools-repo/tools/cata/extract_client_data.sh ~/wow-434-client ~/cata/server
```

[`extract_client_data.sh`](../tools/cata/extract_client_data.sh) runs the same steps as upstream's
`apps/extractor.bat` "Extract all" with the extractors from step 4: `mapextractor` (dbc, Cameras,
maps), `vmap4extractor` and `vmap4assembler` (vmaps, removing the intermediate `Buildings/`), then
`mmaps_generator`. It writes into `~/cata/server/data` (the `DataDir` step 7 sets). The movement
maps take hours; run it inside `tmux`. `THREADS=2` limits the threads `mmaps_generator` uses;
`SKIP_MMAPS=1` stops after vmaps. `vmap4extractor` prints `Couldn't open RootWmo!!!` for
`World\Wmo\Band\Final_Stage.wmo`; upstream says that is expected.

To extract on another machine (a Windows PC with the client), use the Windows extractors and
`extractor.bat` from upstream, and copy the five folders to `~/cata/server/data` on the VM.

## 7. Configuration and first start

[`tools/cata/configure.sh`](../tools/cata/configure.sh) writes both `.conf` files from the
templates. The shipped templates log in as `firelands`/`firelands` to `firelands_*` databases, use
the start folder as `DataDir` and `LogsDir`, and leave `SourceDirectory` and `MySQLExecutable`
empty; the script sets the database logins, absolute `DataDir` and `LogsDir`, and the two updater
settings:

```sh
DB_USER=cata DB_PASS='choose-a-password' \
  ~/cata/tools-repo/tools/cata/configure.sh ~/cata/server ~/cata/source
```

After the short way this is already done: skip to the first start below. To rewrite the files later,
use `~/cata/tools/configure.sh` with `DB_PASS="$(cat ~/cata/.db-password)"` and `FORCE=1`.

Run it as the user that runs the servers, not as root: the `.conf` files hold the database password,
so they are made readable by their owner only. It keeps existing `.conf` files unless you pass
`FORCE=1`. Everything else stays at upstream's defaults.

Start `worldserver` once on its own, in `tmux`, and let it bring the databases up to date:

```sh
cd ~/cata/server/bin
./worldserver
```

It applies the files under `data/sql/updates/db_{auth,characters,world,hotfixes}` that the base
databases don't record as applied (`Updates.EnableDatabases = 15`), then loads the world. On the
first start that is 24 files (4 auth, 5 characters, 14 world, 1 hotfixes), in a few seconds. Later
starts only apply files that are new since. With client data in place the start ends with the world
loaded; without it, it stops right after the updates with
`Map file '.../maps/0004331.map' does not exist!`.

The world update prints 34 yellow lines like `The file '2022_09_09_02.sql' was applied to the
database, but is missing in your update directory now!`. That is harmless: the base world database
records updates from 2022 that upstream has since folded into it and removed from `data/sql/updates`.
If it exits without an error on screen, read `~/cata/server/logs/Server.log` and `DBErrors.log`.

## 8. Realm address, ports and the first account

The realm list in `cata_auth.realmlist` ships with `127.0.0.1` and the name `Firelands`;
`install.sh` sets both (`REALM_ADDRESS`, `REALM_NAME`, default `zrcata`), so after the short way skip
to starting the servers. By hand:

```sh
mysql -u cata -p -e "UPDATE cata_auth.realmlist SET name = 'zrcata', address = '192.168.x.x', localAddress = '192.168.x.x' WHERE id = 1;"
```

`worldserver` reads this row only when it starts; restart it after a change.

Start both servers, each in its own `tmux` window:

```sh
cd ~/cata/server/bin && ./authserver
cd ~/cata/server/bin && ./worldserver
```

At the `worldserver` console, create an account and make it a GM on all realms:

```
account create myname mypassword
account set gmlevel myname 3 -1
```

New accounts get Cataclysm access (`expansion` defaults to 3).

Open these TCP ports if the VM has a firewall:

| Port | Server | Use |
|---|---|---|
| 3724 | authserver | login and realm list |
| 8085 | worldserver | character select and the world |
| 8086 | worldserver | instance server port (`InstanceServerPort`) |

To keep `worldserver` running after a crash or a `.server restart`, start it from a loop, still
inside `tmux`:

```sh
cd ~/cata/server/bin
while true; do ./worldserver; echo "worldserver exited ($?), restarting in 10s (Ctrl-C to stop)"; sleep 10; done
```

## 9. Client

A 4.3.4 (15595) client needs no launcher. Point it at the server in
`Data/enUS/realmlist.wtf` (the folder of your client's locale):

```
set realmlist 192.168.x.x
```

Start `Wow.exe` directly, not the launcher, which tries to patch the client.

## 10. Updating

```sh
cd ~/cata/source && git pull
cmake --build build -j"$(nproc)" && cmake --install build
cd ~/cata/server/bin && ./worldserver       # applies the new data/sql/updates files
```

Or rerun `install.sh server` (or `all`): it fetches, re-applies our patches, rebuilds, and leaves the
databases and `.conf` files alone. `cmake --install` doesn't overwrite your `.conf` files, only the
`.conf.dist` templates; compare the two after an update for new settings. If our patches block a
`git pull`, `git stash`, pull, then `git stash pop`.

## 11. Status

| Step | State |
|---|---|
| 1-2: packages, MySQL 8.4 from Oracle's repository | not run on Debian 13 yet: Debian's and Oracle's package servers aren't reachable from our build machine. The `system` step's database and user part was run against MySQL 8.0 with `apt-get` stubbed out. Same package names as the BFA and TBC guides, plus `libboost-iostreams-dev`. |
| 3-5, 7: source, compile, databases, configuration, first start | verified 2026-12-03 with `install.sh server` against firelands-cata `b250899d` (2024-11-12, upstream's latest), on an Ubuntu 24.04 host with Debian 13's compiler and Boost (GCC 14.2, Boost 1.83; CMake 3.28, OpenSSL 3.0) and MySQL 8.0.46. Clean build of the servers, scripts and all four extractors, no errors (deprecation warnings only). Databases imported without an error, TDB 434.09 loaded into `cata_tdb434`. First `worldserver` start applied all 24 updates (4 auth, 5 characters, 14 world, 1 hotfixes) without an error, reported `Using World DB: FDB 434.22012`, and stopped at the missing client data, as expected; the second start reported every database up to date. `authserver` starts and lists the realm. A rerun of `install.sh server` left the databases and `.conf` files alone. |
| 6: client data | not run: needs a 4.3.4 client |
| 8-9: login and entering the world | not run yet |

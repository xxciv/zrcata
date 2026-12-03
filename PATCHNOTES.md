# Patch notes

Newest first. Each entry says what changed, the exact values and files it touches, and what you need
to do to pick it up (rebuild, restart, run SQL). Patches will live in `tools/cata`, listed in order in
`tools/cata/series`, and are applied to `~/cata/source` by `install.sh` (guide step 3). Database fixes
will live in `sql/fixes/<database>` and run against `cata_world` (or the database they name), never
against the `cata_tdb434` reference database.

## 2026-12-03 (Guide: script path after the short way)

### Docs: where the scripts are after `install.sh all`
- **Found** (Four, 2026-12-03, first install on Debian 13): step 6 says `~/cata/tools-repo/tools/cata/extract_client_data.sh`, which gives "No such file or directory" after `install.sh all`: the short way copies the scripts to `~/cata/tools`, and only the by-hand steps clone `tools-repo`.
- **Changed** (`docs/firelands-cata-debian13.md`): the short way says where its scripts are; the by-hand sections say to use `~/cata/tools/` after the short way; step 6 gives both commands.
- **Pick up:** after `install.sh all`, run `~/cata/tools/extract_client_data.sh ~/wow-434-client ~/cata/server`.

## 2026-12-03 (Install kit for Debian 13)

### Tools: one-step installer
- **Asked** (Four, 2026-12-03): "reference the install script and the patch notes for zrbfacore, and proceed to use this project space to create the same for https://github.com/Legends-of-Azeroth/firelands-cata, using Debian 13".
- **Changed** (`tools/cata/install.sh`, new): runs the guide's steps 1-8. `system` (root): build packages including the six Boost components the core asks for (`system filesystem thread program_options iostreams regex`) and `ninja-build`; MySQL 8.4 LTS from Oracle's APT repository (`mysql-apt-config` 0.8.36-1, server series and root password preseeded, so no dialogs); `/etc/mysql/mysql.conf.d/cata.cnf` (`sql_mode = NO_ENGINE_SUBSTITUTION`, `max_allowed_packet = 1G`, `wait_timeout = 28800`, utf8mb4, as on our BFA server); the databases `cata_auth`, `cata_characters`, `cata_world`, `cata_hotfixes`, `cata_tdb434` and the `cata@localhost` user with full rights on them. `server` (your user): clones firelands-cata into `~/cata/source`, applies `tools/cata/series`, builds `RelWithDebInfo` with Ninja, `SCRIPTS=static` and the extractors (`TOOLS=1`) into `~/cata/server`, fills the databases, loads the TDB reference database, writes the `.conf` files, sets realm 1's name (`zrcata`) and address. `all` (root): both, the second as `CATA_USER`, with a generated `cata` password saved in `~/cata/.db-password`. Reruns leave filled databases, `.conf` files and the realm list alone (the realm list changes again only when `REALM_ADDRESS` or `REALM_NAME` is given).
- **Changed** (`tools/cata/install_databases.sh`, new): imports the core's own base databases, `data/sql/base/db_auth`, `db_characters`, `db_hotfixes` and `db_world` (one file per table), into the four `cata_*` databases. Refuses databases that already hold tables. It leaves `data/sql/updates` to `worldserver`, which applies them on start and records them in each database's `updates` table. With `--tdb <folder>` it loads a TDB dump (plain, `.xz`, `.gz`, or split into `.part-aa`, `.part-ab`, ...) into `cata_tdb434`.
- **Changed** (`tools/cata/configure.sh`, new): `worldserver.conf` and `authserver.conf` from their templates with the `cata_*` database logins, absolute `DataDir` (`~/cata/server/data`) and `LogsDir` (`~/cata/server/logs`), `SourceDirectory` (the checkout) and `MySQLExecutable` (the updater needs both), mode 600.
- **Changed** (`tools/cata/extract_client_data.sh`, new): upstream's `apps/extractor.bat` "Extract all" for Linux: `mapextractor`, `vmap4extractor`, `vmap4assembler`, `mmaps_generator` into `DataDir`, without questions. `THREADS` limits `mmaps_generator`, `SKIP_MMAPS=1` stops after vmaps.
- **Status:** `install.sh server` verified 2026-12-03 against firelands-cata `b250899d` (2024-11-12, upstream's latest) with GCC 14.2 and Boost 1.83 (Debian 13's versions) and MySQL 8.0.46: clean build with all four extractors, databases imported (`cata_world` 182 tables, 221,728 creatures, 78,866 gameobjects, 14,991 quests), the first `worldserver` start applied all 24 updates without an error and stopped at the missing client data, `authserver` lists the realm, a rerun left databases and `.conf` files alone. Not run yet: the `system` step on a real Debian 13 VM (Debian's and Oracle's package servers weren't reachable from the test machine; its database and user part ran against MySQL 8.0), client data extraction, logging in with a 4.3.4 client.
- **Pick up:** new install: guide, "The short way".

### DB: the TDB 4.3.4 dump is a reference, not the world database
- **Found** (while wiring in `TDB_full_434.09_2014_10_19` from zrbfa_wdbdumps): firelands-cata ships its own full world database (`data/sql/base/db_world`, "FDB 434.22012") in a newer layout than TDB 434.09 (2014). 37 of TDB's 160 tables don't exist in the core's schema: the separate `*_loot_template` tables (the core has one `world_loot_template`), `item_template` (items are in the hotfixes database), `locales_*` (now `*_locale`), `pool_creature`/`pool_gameobject` (now `pool_members`), `npc_trainer` (now `trainer`/`trainer_spell`), `spell_proc_event`, `trinity_string`, `phase_definitions`. The core can't run on it.
- **Changed** (decided by Four, 2026-12-03): the server runs on the core's world database; `install.sh` loads TDB 434.09 into its own database, `cata_tdb434` (160 tables, 187,212 creatures, 67,589 gameobjects, 14,989 quests), to compare spawns, quests and scripts against and to port fixes from. It fetches only that folder of zrbfa_wdbdumps (a sparse, blobless clone, about 32 MB of the 1 GB repository). `TDB_REFERENCE=0` skips it.
- **Pick up:** part of a new install. On an existing one: `install_databases.sh --tdb <folder>` (guide, step 5).

### Docs: firelands-cata on Debian 13
- **Changed** (`docs/firelands-cata-debian13.md`, new): the guide, laid out like the BFA and TBC guides (VM sizing, packages, MySQL 8.4, source, compile, databases, client data, configuration and first start, realm and first account, ports, client, updating, status), with a table of where Debian 13 differs from upstream's `doc/unix-installation.md` (MariaDB, `libboost-all-dev`, `firelands`/`firelands` logins, empty `SourceDirectory`).
- **Found** (first `worldserver` start): 34 warnings like `The file '2022_09_09_02.sql' was applied to the database, but is missing in your update directory now!`. Harmless: the base world database records 2022 updates that upstream has since folded into it and removed. The guide says so in step 7.

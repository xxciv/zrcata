# zrcata

Notes and tools for running [firelands-cata](https://github.com/Legends-of-Azeroth/firelands-cata), a
World of Warcraft: Cataclysm 4.3.4 (build 15595) server emulator, on Debian 13.

- [`docs/firelands-cata-debian13.md`](docs/firelands-cata-debian13.md): building the core natively on
  Debian 13 with GCC 14 and MySQL 8.4, filling the databases, extracting client data, configuring and
  starting `authserver` and `worldserver`, and connecting a client.
- [`tools/cata/install.sh`](tools/cata/install.sh): runs the guide's steps 1-8 in one go
  (`CATA_USER=you REALM_ADDRESS=192.168.x.x ./install.sh all` as root), or in two parts: `system` as root
  (packages, MySQL, databases), `server` as your user (clone, compile, databases, configuration).
- [`tools/cata/install_databases.sh`](tools/cata/install_databases.sh): fills `cata_auth`,
  `cata_characters`, `cata_world` and `cata_hotfixes` from the core's own `data/sql/base`, and with
  `--tdb` loads the TDB 434.09 world dump from [zrbfa_wdbdumps](https://github.com/xxciv/zrbfa_wdbdumps)
  into the reference database `cata_tdb434` (the server doesn't read it; see the guide, step 5).
- [`tools/cata/configure.sh`](tools/cata/configure.sh): writes `worldserver.conf` and `authserver.conf`
  for a Linux install (database logins, absolute `DataDir` and `LogsDir`, the updater's
  `SourceDirectory` and `MySQLExecutable`).
- [`tools/cata/extract_client_data.sh`](tools/cata/extract_client_data.sh): extracts dbc, Cameras, maps,
  vmaps and mmaps from a 4.3.4 client into the server's `DataDir`, without questions.
- [`tools/cata/series`](tools/cata/series): our patches to the core, in the order `install.sh` applies
  them (none yet).
- [`PATCHNOTES.md`](PATCHNOTES.md): every change to our scripts and patches, newest first, with what to do
  to pick it up.

The layout follows our BFA build, [zrbfacore](https://github.com/xxciv/zrbfacore), and our TBC build,
[zrtbc](https://github.com/xxciv/zrtbc).

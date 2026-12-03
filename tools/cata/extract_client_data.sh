#!/usr/bin/env bash
# Extract dbc, Cameras, maps, vmaps and mmaps from a 4.3.4 (15595) client into the server's
# DataDir, without questions, with the extractors the build installed in bin/ (TOOLS=1, the
# default in install.sh). The same steps as upstream's apps/extractor.bat "Extract all".
#
#   ./extract_client_data.sh <client-folder> <server-prefix>
#
# <client-folder> has Data/ (and Wow.exe) in it; <server-prefix> is CMAKE_INSTALL_PREFIX
# (default layout: ~/cata/server). The output goes to <server-prefix>/data.
# Movement maps (mmaps) take hours; run this inside tmux. Set THREADS to limit the threads
# mmaps_generator uses (default: all CPUs). SKIP_MMAPS=1 stops after vmaps.
set -euo pipefail

CLIENT=$(realpath "${1:?usage: extract_client_data.sh <client-folder> <server-prefix>}")
PREFIX=$(realpath "${2:?usage: extract_client_data.sh <client-folder> <server-prefix>}")
OUT="$PREFIX/data"
BIN="$PREFIX/bin"
THREADS=${THREADS:-$(nproc)}

[ -d "$CLIENT/Data" ] || { echo "error: $CLIENT has no Data folder (mind the capital D)" >&2; exit 1; }
for b in mapextractor vmap4extractor vmap4assembler mmaps_generator; do
    [ -x "$BIN/$b" ] || { echo "error: $BIN/$b is missing; build with -DTOOLS=1" >&2; exit 1; }
done
# A 4.3.4 client has world.MPQ, art.MPQ ... and wow-update-base-*.MPQ up to 15595 in Data/,
# and its locale in Data/<locale>/locale-<locale>.MPQ.
[ -f "$CLIENT/Data/world.MPQ" ] || echo "warning: no Data/world.MPQ; is this a 4.3.4 client?" >&2
[ -f "$CLIENT/Data/wow-update-base-15595.MPQ" ] || echo "warning: no Data/wow-update-base-15595.MPQ; the client may not be build 15595" >&2
ls "$CLIENT"/Data/*/locale-*.MPQ >/dev/null 2>&1 || echo "warning: no Data/<locale>/locale-*.MPQ found" >&2

mkdir -p "$OUT"
cd "$OUT"    # vmap4extractor writes ./Buildings, mmaps_generator reads ./maps and ./vmaps

echo "==> dbc, Cameras, maps"
"$BIN/mapextractor" -d "$CLIENT" -o "$OUT"

echo "==> vmaps"
rm -rf Buildings
"$BIN/vmap4extractor" -d "$CLIENT/Data"
mkdir -p vmaps
"$BIN/vmap4assembler" Buildings vmaps
rm -rf Buildings    # only an intermediate step for vmaps

if [ "${SKIP_MMAPS:-0}" != 1 ]; then
    echo "==> mmaps ($THREADS threads; this takes hours)"
    mkdir -p mmaps
    "$BIN/mmaps_generator" --threads "$THREADS"
fi

echo
du -sh "$OUT"/{dbc,Cameras,maps,vmaps,mmaps} 2>/dev/null || true
echo "Done: client data is in $OUT (worldserver.conf's DataDir)."

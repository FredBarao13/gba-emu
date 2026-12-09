#!/usr/bin/env bash
# Baixa o mGBA (somente o commit fixado em scripts/mgba_version.sh) para a pasta dada.
# Uso: scripts/fetch_mgba.sh <pasta-destino>
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=mgba_version.sh
. "$HERE/mgba_version.sh"
DEST="${1:?uso: fetch_mgba.sh <pasta-destino>}"

if [ ! -d "$DEST/.git" ]; then
	mkdir -p "$DEST"
	git -C "$DEST" init -q
	git -C "$DEST" remote add origin "$MGBA_REPO"
fi
if [ "$(git -C "$DEST" rev-parse HEAD 2>/dev/null || true)" != "$MGBA_REF" ]; then
	git -C "$DEST" fetch -q --depth 1 origin "$MGBA_REF"
	git -C "$DEST" checkout -q FETCH_HEAD
fi
echo "mGBA em $DEST @ $(git -C "$DEST" rev-parse --short HEAD)"

#!/usr/bin/env bash
# Baixa o rcheevos (somente o commit fixado em scripts/rcheevos_version.sh) para a pasta dada.
# Uso: scripts/fetch_rcheevos.sh <pasta-destino>
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=rcheevos_version.sh
. "$HERE/rcheevos_version.sh"
DEST="${1:?uso: fetch_rcheevos.sh <pasta-destino>}"

if [ ! -d "$DEST/.git" ]; then
	mkdir -p "$DEST"
	git -C "$DEST" init -q
	git -C "$DEST" remote add origin "$RCHEEVOS_REPO"
fi
if [ "$(git -C "$DEST" rev-parse HEAD 2>/dev/null || true)" != "$RCHEEVOS_REF" ]; then
	git -C "$DEST" fetch -q --depth 1 origin "$RCHEEVOS_REF"
	git -C "$DEST" checkout -q FETCH_HEAD
fi
echo "rcheevos em $DEST @ $(git -C "$DEST" rev-parse --short HEAD)"

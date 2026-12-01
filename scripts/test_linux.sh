#!/usr/bin/env bash
# Compila o mGBA (só o núcleo) + a ponte C no Linux e roda Tests/test_gbab.c com uma ROM sintética.
# Uso: scripts/test_linux.sh [grupo] [--asan]
#   grupos: basic speed states cheats local swap resume net bye reset saves (vazio = todos)
# Precisa de: gcc, cmake, make, git, python3, clang + ld.lld + llvm-objcopy (para montar a ROM de teste).
set -euo pipefail
HERE="$(cd "$(dirname "$0")/.." && pwd)"
WORK="${GBAB_WORK:-$HERE/build/linux}"
MGBA="${MGBA_SRC:-$WORK/mgba}"
FILTER="${1:-}"
ASAN="${2:-}"
mkdir -p "$WORK"

"$HERE/scripts/fetch_mgba.sh" "$MGBA"
if [ ! -f "$WORK/libmgba.a" ]; then
	mkdir -p "$WORK/mgba-build"
	if ! (cd "$WORK/mgba-build" && cmake "$MGBA" -DLIBMGBA_ONLY=ON -DM_CORE_GB=OFF -DM_CORE_GBA=ON \
		-DCMAKE_BUILD_TYPE=Release -DBUILD_STATIC=ON -DBUILD_SHARED=OFF -DENABLE_SCRIPTING=OFF \
		&& make -j"$(nproc)" mgba) >"$WORK/mgba-build.log" 2>&1; then
		tail -40 "$WORK/mgba-build.log" >&2
		echo "Falha ao compilar o mGBA (log completo em $WORK/mgba-build.log)" >&2
		exit 1
	fi
	cp "$WORK/mgba-build/libmgba.a" "$WORK/libmgba.a"
fi
python3 "$HERE/scripts/make_test_rom.py" "$WORK/test.gba"

# As mesmas definições e pastas de include com que o próprio mGBA foi compilado.
FLAGS="$WORK/mgba-build/CMakeFiles/mgba.dir/flags.make"
DEFS="$(sed -n 's/^C_DEFINES = //p' "$FLAGS")"
INCS="$(sed -n 's/^C_INCLUDES = //p' "$FLAGS")"
SAN=""
if [ "$ASAN" = "--asan" ]; then
	SAN="-fsanitize=address,undefined -fno-omit-frame-pointer"
fi
# shellcheck disable=SC2086
gcc -std=gnu11 -O1 -g -Wall -Wextra -pthread $SAN $DEFS $INCS -I"$HERE/Bridge" \
	"$HERE/Bridge/gbab.c" "$HERE/Bridge/gbab_netlink.c" "$HERE/Tests/test_gbab.c" \
	"$WORK/libmgba.a" -lm -o "$WORK/test_gbab"
ASAN_OPTIONS=detect_leaks=0 "$WORK/test_gbab" "$WORK/test.gba" $FILTER

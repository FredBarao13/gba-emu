#!/usr/bin/env bash
# Gera ios/Frameworks/GBABridge.xcframework: o núcleo mGBA + a ponte C (core/Bridge/) para iPhone
# (arm64) e simulador (arm64 + x86_64).
#
# Precisa de um Mac com Xcode (e as ferramentas de linha de comando) e CMake:
#   xcode-select --install && brew install cmake
# Uso (a partir da pasta ios/): scripts/build_ios_core.sh
set -euo pipefail

HERE="$(cd "$(dirname "$0")/.." && pwd)"
CORE="$(cd "$HERE/../core" && pwd)"
WORK="${GBAB_WORK:-$HERE/build/ios}"
OUT="$HERE/Frameworks"
MIN_IOS="${GBAB_MIN_IOS:-16.0}"

if [ "$(uname)" != "Darwin" ]; then
	echo "Este script só funciona em um Mac com Xcode (ele usa o SDK do iOS)." >&2
	exit 1
fi
case "$HERE" in
	*[[:space:]]*)
		echo "O caminho do projeto não pode ter espaços: $HERE" >&2
		exit 1
		;;
esac
for tool in xcrun xcodebuild cmake lipo libtool git; do
	if ! command -v "$tool" >/dev/null 2>&1; then
		echo "Ferramenta não encontrada: $tool (instale o Xcode e rode: brew install cmake)" >&2
		exit 1
	fi
done

MGBA="$WORK/mgba"
"$CORE/scripts/fetch_mgba.sh" "$MGBA"
# rcheevos: a biblioteca oficial do RetroAchievements (conquistas).
RC_DIR="$WORK/rcheevos"
"$CORE/scripts/fetch_rcheevos.sh" "$RC_DIR"
# shellcheck source=rcheevos_sources.sh
. "$CORE/scripts/rcheevos_sources.sh"
mkdir -p "$WORK" "$OUT"

# build_slice <nome> <sdk: iphoneos|iphonesimulator> <arquitetura> <triple do clang>
# Resultado: $WORK/<nome>/libgbab.a (mGBA + ponte numa só biblioteca estática)
build_slice() {
	local name="$1" sdk_name="$2" arch="$3" triple="$4"
	local dir="$WORK/$name"
	local sdk
	sdk="$(xcrun --sdk "$sdk_name" --show-sdk-path)"
	echo "==> $name ($arch, $sdk_name)"

	cmake -S "$MGBA" -B "$dir/cmake" -G "Unix Makefiles" \
		-DCMAKE_SYSTEM_NAME=iOS \
		-DCMAKE_OSX_SYSROOT="$sdk_name" \
		-DCMAKE_OSX_ARCHITECTURES="$arch" \
		-DCMAKE_OSX_DEPLOYMENT_TARGET="$MIN_IOS" \
		-DCMAKE_BUILD_TYPE=Release \
		-DCMAKE_TRY_COMPILE_TARGET_TYPE=STATIC_LIBRARY \
		-DHAVE_POPCOUNT32=0 -DHAVE_CRC32=0 \
		-DLIBMGBA_ONLY=ON -DM_CORE_GB=OFF -DM_CORE_GBA=ON \
		-DBUILD_STATIC=ON -DBUILD_SHARED=OFF -DENABLE_SCRIPTING=OFF \
		>"$dir.cmake.log" 2>&1 || { tail -40 "$dir.cmake.log" >&2; echo "cmake falhou ($name)" >&2; exit 1; }
	cmake --build "$dir/cmake" --target mgba -j "$(sysctl -n hw.ncpu)" -- -k \
		>"$dir.build.log" 2>&1 || { tail -40 "$dir.build.log" >&2; echo "build do mGBA falhou ($name)" >&2; exit 1; }

	# A ponte é compilada com as mesmas definições e pastas de include do mGBA.
	local flags="$dir/cmake/CMakeFiles/mgba.dir/flags.make"
	local defs incs
	defs="$(sed -n 's/^C_DEFINES = //p' "$flags")"
	incs="$(sed -n 's/^C_INCLUDES = //p' "$flags")"
	local src
	for src in gbab gbab_netlink; do
		# shellcheck disable=SC2086
		xcrun --sdk "$sdk_name" clang -target "$triple" -isysroot "$sdk" -std=gnu11 -O2 -fwrapv \
			-Wall -Wextra -Wno-missing-field-initializers -DNDEBUG $defs $incs -I"$CORE/Bridge" \
			-c "$CORE/Bridge/$src.c" -o "$dir/$src.o"
	done

	# Conquistas: a camada gbab_ra + o rcheevos (sem avisos: o código não é nosso).
	local rc_objs=() rc_src rc_obj
	mkdir -p "$dir/rc"
	for rc_src in "${RC_SRC_FILES[@]}"; do
		rc_obj="$dir/rc/rc_$(basename "$rc_src" .c).o"
		xcrun --sdk "$sdk_name" clang -target "$triple" -isysroot "$sdk" -std=gnu11 -O2 -fwrapv -w -DNDEBUG \
			"${RC_DEFINES[@]}" "${RC_INCLUDES[@]}" -c "$RC_DIR/$rc_src" -o "$rc_obj"
		rc_objs+=("$rc_obj")
	done
	xcrun --sdk "$sdk_name" clang -target "$triple" -isysroot "$sdk" -std=gnu11 -O2 -fwrapv \
		-Wall -Wextra -Wno-missing-field-initializers -DNDEBUG "${RC_DEFINES[@]}" "${RC_INCLUDES[@]}" \
		-I"$CORE/Bridge" -c "$CORE/Bridge/gbab_ra.c" -o "$dir/gbab_ra.o"

	libtool -static -o "$dir/libgbab.a" "$dir/cmake/libmgba.a" "$dir/gbab.o" "$dir/gbab_netlink.o" \
		"$dir/gbab_ra.o" "${rc_objs[@]}" 2>/dev/null
}

rm -rf "$WORK/device" "$WORK/sim-arm64" "$WORK/sim-x86_64" "$WORK/simulator"
build_slice device iphoneos arm64 "arm64-apple-ios${MIN_IOS}"

# GBAB_DEVICE_ONLY=1: só a fatia do iPhone (mais rápido; é o que o build na nuvem usa).
XC_ARGS=(-library "$WORK/device/libgbab.a")
if [ "${GBAB_DEVICE_ONLY:-0}" != "1" ]; then
	build_slice sim-arm64 iphonesimulator arm64 "arm64-apple-ios${MIN_IOS}-simulator"
	build_slice sim-x86_64 iphonesimulator x86_64 "x86_64-apple-ios${MIN_IOS}-simulator"
	mkdir -p "$WORK/simulator"
	lipo -create "$WORK/sim-arm64/libgbab.a" "$WORK/sim-x86_64/libgbab.a" -output "$WORK/simulator/libgbab.a"
	XC_ARGS+=(-library "$WORK/simulator/libgbab.a")
fi

rm -rf "$OUT/GBABridge.xcframework"
xcodebuild -create-xcframework "${XC_ARGS[@]}" -output "$OUT/GBABridge.xcframework"

echo
echo "Pronto: $OUT/GBABridge.xcframework"
echo "Próximo passo: xcodegen generate && open GBAEmu.xcodeproj"

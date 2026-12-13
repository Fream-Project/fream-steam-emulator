#!/bin/bash
# Builds Fream's Steam emulator (gbe_fork, see fream/UPSTREAM) for Windows games: out/steam_api.dll (32-bit) and
# out/steam_api64.dll (64-bit). System tools only: git, cmake, gcc/g++, mingw32/mingw64 gcc-c++ and
# winpthreads-static (Fedora: mingw{32,64}-gcc-c++, mingw{32,64}-winpthreads-static).
# Network on the first run: the dependency tarballs (gbe_fork's deps branch) and abseil (protobuf's CMake fetches it).
#
# Usage: fream/build.sh [--debug-log]
#   --debug-log: the DLLs write STEAM_LOG_*.log next to themselves (every Steam API call; for crashes).
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
WORK=$ROOT/.build
OUT=$ROOT/out
DEBUG_LOG=OFF; [ "${1:-}" = "--debug-log" ] && DEBUG_LOG=ON
DEPS_COMMIT=$(sed -n 's/^deps commit[^:]*: *\([0-9a-f]*\).*/\1/p' "$ROOT/fream/UPSTREAM")
J=$(nproc)
mkdir -p "$WORK" "$OUT"

# --- dependency tarballs (gbe_fork's branch third-party/deps/common at a fixed commit) ------------------------------
TARBALLS=$WORK/deps-tarballs
if [ ! -d "$TARBALLS/zlib" ]; then
    echo "fetching dependency sources"
    rm -rf "$TARBALLS"; git init -q "$TARBALLS"
    git -C "$TARBALLS" fetch -q --depth 1 https://github.com/Detanup01/gbe_fork.git "$DEPS_COMMIT"
    git -C "$TARBALLS" checkout -q FETCH_HEAD
fi
DEPSRC=$WORK/depsrc; mkdir -p "$DEPSRC"
for d in zlib mbedtls curl protobuf libssq opus portaudio sdl; do
    [ -d "$DEPSRC/$d" ] || tar -xzf "$TARBALLS/$d/$d.tar.gz" -C "$DEPSRC"
done

# --- dependencies (static, per architecture) ------------------------------------------------------------------------
build_deps() {
    local A=$1 P=$WORK/deps$1 TC=/usr/share/mingw/toolchain-mingw$1.cmake
    [ -f "$P/.done" ] && return
    local COMMON="-DCMAKE_TOOLCHAIN_FILE=$TC -DCMAKE_BUILD_TYPE=Release -DCMAKE_POSITION_INDEPENDENT_CODE=True -DBUILD_SHARED_LIBS=OFF -DCMAKE_CXX_STANDARD=17 -DCMAKE_INSTALL_LIBDIR=lib -DCMAKE_INSTALL_BINDIR=bin -DCMAKE_INSTALL_INCLUDEDIR=include -DCMAKE_INSTALL_PREFIX=$P"
    b() { local d=$1; shift; echo "  $d ($A-bit)"; cmake -S "$DEPSRC/$d" -B "$WORK/build$A/$d" $COMMON "$@" > "$WORK/build$A-$d.log" 2>&1 && cmake --build "$WORK/build$A/$d" -j"$J" >> "$WORK/build$A-$d.log" 2>&1 && cmake --install "$WORK/build$A/$d" >> "$WORK/build$A-$d.log" 2>&1 || { tail -30 "$WORK/build$A-$d.log"; exit 1; }; }
    local ZL="-DZLIB_USE_STATIC_LIBS=ON -DZLIB_ROOT=$P -DZLIB_INCLUDE_DIR=$P/include -DZLIB_LIBRARY=$P/lib/libzs.a"
    b zlib -DZLIB_BUILD_EXAMPLES=OFF
    [ -f "$P/lib/libzs.a" ] || cp "$P/lib/libzlibstatic.a" "$P/lib/libzs.a" 2>/dev/null || cp "$P/lib/libz.a" "$P/lib/libzs.a"
    b mbedtls -DUSE_STATIC_MBEDTLS_LIBRARY=ON -DUSE_SHARED_MBEDTLS_LIBRARY=OFF -DENABLE_TESTING=OFF -DENABLE_PROGRAMS=OFF -DMBEDTLS_FATAL_WARNINGS=OFF -DLINK_WITH_PTHREAD=ON
    b curl -DBUILD_CURL_EXE=OFF -DBUILD_STATIC_CURL=OFF -DBUILD_STATIC_LIBS=ON -DBUILD_MISC_DOCS=OFF -DBUILD_TESTING=OFF -DBUILD_LIBCURL_DOCS=OFF -DENABLE_CURL_MANUAL=OFF -DCURL_USE_OPENSSL=OFF -DCURL_ZLIB=ON -DCURL_USE_MBEDTLS=ON -DCURL_CA_FALLBACK=OFF -DCURL_USE_LIBSSH2=OFF -DCURL_USE_LIBPSL=OFF -DUSE_LIBIDN2=OFF -DCURL_DISABLE_LDAP=ON -DUSE_NGHTTP2=OFF -DCURL_BROTLI=OFF -DCURL_ZSTD=OFF $ZL -DMBEDTLS_INCLUDE_DIRS=$P/include -DMBEDTLS_LIBRARY=$P/lib/libmbedtls.a -DMBEDCRYPTO_LIBRARY=$P/lib/libmbedcrypto.a -DMBEDX509_LIBRARY=$P/lib/libmbedx509.a
    b protobuf -DABSL_PROPAGATE_CXX_STD=ON -Dprotobuf_BUILD_PROTOBUF_BINARIES=ON -Dprotobuf_BUILD_PROTOC_BINARIES=OFF -Dprotobuf_BUILD_LIBPROTOC=OFF -Dprotobuf_BUILD_LIBUPB=OFF -Dprotobuf_BUILD_TESTS=OFF -Dprotobuf_BUILD_EXAMPLES=OFF -Dprotobuf_DISABLE_RTTI=ON -Dprotobuf_BUILD_CONFORMANCE=OFF -Dprotobuf_BUILD_SHARED_LIBS=OFF -Dprotobuf_WITH_ZLIB=ON -Dprotobuf_FORCE_FETCH_DEPENDENCIES=ON $ZL
    b libssq
    b opus -DOPUS_BUILD_SHARED_LIBRARY=OFF -DOPUS_BUILD_TESTING=OFF -DOPUS_BUILD_PROGRAMS=OFF -DOPUS_CUSTOM_MODES=OFF
    b portaudio -DPA_BUILD_SHARED_LIBS=OFF -DPA_BUILD_TESTS=OFF -DPA_BUILD_EXAMPLES=OFF -DPA_ENABLE_DEBUG_OUTPUT=OFF -DPA_USE_SKELETON=OFF -DPA_USE_ASIO=OFF -DPA_USE_DS=ON -DPA_USE_WMME=ON -DPA_USE_WASAPI=ON -DPA_USE_WDMKS=ON -DPA_USE_WDMKS_DEVICE_INFO=ON
    b sdl -DSDL_SHARED=OFF -DSDL_STATIC=ON -DSDL_AUDIO=OFF -DSDL_VIDEO=OFF -DSDL_HIDAPI=OFF -DSDL_SENSOR=OFF -DSDL_DIALOG=OFF -DSDL_TRAY=OFF -DSDL_TEST_LIBRARY=OFF
    touch "$P/.done"
}
echo "dependencies"
build_deps 64
build_deps 32

# --- protoc of the same protobuf version (generated code must match the library) ---------------------------------
PROTOC=$WORK/buildhost/protobuf/protoc
if [ ! -x "$PROTOC" ]; then
    echo "  protoc (host)"
    cmake -S "$DEPSRC/protobuf" -B "$WORK/buildhost/protobuf" -DCMAKE_BUILD_TYPE=Release -Dprotobuf_BUILD_TESTS=OFF -Dprotobuf_BUILD_EXAMPLES=OFF -Dprotobuf_BUILD_CONFORMANCE=OFF -Dprotobuf_BUILD_LIBUPB=ON -Dprotobuf_WITH_ZLIB=OFF -Dprotobuf_FORCE_FETCH_DEPENDENCIES=ON -DABSL_PROPAGATE_CXX_STD=ON -DCMAKE_CXX_STANDARD=17 > "$WORK/buildhost.log" 2>&1
    cmake --build "$WORK/buildhost/protobuf" --target protoc -j"$J" >> "$WORK/buildhost.log" 2>&1
fi
(
    cd "$ROOT"
    P="$PROTOC -I$DEPSRC/protobuf/src"
    mkdir -p proto_gen/win/tf2
    $P dll/gc_steam/steammessages.proto -I./dll/gc_steam --cpp_out=proto_gen/win
    $P dll/gc_tf2/*.proto -I./dll/gc_steam -I./dll/gc_tf2 --cpp_out=proto_gen/win/tf2 2>/dev/null
    $P dll/net.proto -I./dll/ --cpp_out=proto_gen/win
)

# --- headers named in mixed case (Windows is case-insensitive, MinGW's headers are lower case) --------------------
SHIM=$WORK/shim; mkdir -p "$SHIM"
grep -rhoE "#\s*include\s*<[A-Za-z0-9_]+\.h>" "$ROOT/dll" "$ROOT/crash_printer" "$ROOT/helpers" "$ROOT/libs/gamepad" "$ROOT/libs/simpleini" \
    | grep -oE "<[^>]+>" | tr -d '<>' | sort -u | while read -r h; do
    l=$(echo "$h" | tr 'A-Z' 'a-z')
    if [ "$h" != "$l" ] && [ -f "/usr/x86_64-w64-mingw32/sys-root/mingw/include/$l" ] && [ ! -f "/usr/x86_64-w64-mingw32/sys-root/mingw/include/$h" ]; then
        echo "#include <$l>" > "$SHIM/$h"
    fi
done

# --- the DLLs --------------------------------------------------------------------------------------------------------
for A in 64 32; do
    NAME=steam_api64; TRIPLE=x86_64-w64-mingw32
    [ "$A" = 32 ] && NAME=steam_api && TRIPLE=i686-w64-mingw32
    echo "steam_api ($A-bit)"
    cmake -S "$ROOT/fream" -B "$WORK/emu$A" -DCMAKE_TOOLCHAIN_FILE=/usr/share/mingw/toolchain-mingw$A.cmake \
        -DCMAKE_BUILD_TYPE=Release -DGBE_SRC="$ROOT" -DGBE_DEPS="$WORK/deps$A" -DGBE_SSQ_INCLUDE="$DEPSRC/libssq/include" \
        -DGBE_SHIM="$SHIM" -DGBE_NAME=$NAME -DGBE_DEBUG_LOG=$DEBUG_LOG > "$WORK/emu$A.log" 2>&1
    cmake --build "$WORK/emu$A" -j"$J" >> "$WORK/emu$A.log" 2>&1 || { grep -E " error|undefined" "$WORK/emu$A.log" | head -20; exit 1; }
    $TRIPLE-strip -o "$OUT/$NAME.dll" "$WORK/emu$A/$NAME.dll"
done
echo "done: $OUT/steam_api.dll, $OUT/steam_api64.dll"

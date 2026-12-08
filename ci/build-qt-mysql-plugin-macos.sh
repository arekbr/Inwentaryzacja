#!/bin/bash
# Build Qt QMYSQL SQL driver plugin on macOS CI runners.
#
# Qt distribuowane przez aqtinstall nie zawiera pluginu MySQL/MariaDB
# (kwestia licencji). Żeby installer macOS miał driver QMYSQL, trzeba go
# zbudować z Qt source'ów qtbase dla tej samej wersji Qt, a następnie
# skopiować do $QT_PATH/plugins/sqldrivers — wtedy package-macos.sh
# i macdeployqt podchwyci go automatycznie.
#
# OpenSSL i MariaDB Connector/C (libmariadb) budujemy ze źródeł pod
# MACOSX_DEPLOYMENT_TARGET. Butelki brew z runnera macos-15 mają minos 15.0
# (1.7.2 nie startowała na macOS 14), a od grudnia 2026 Homebrew nie ma już
# butelek dla macOS Intel.
#
# Wymagania:
#   - Qt zainstalowane (qmake w PATH)
#   - Python z aqtinstall (aqt)
#   - MACOSX_DEPLOYMENT_TARGET (ustawia workflow)
#   - curl, perl, ninja + cmake (standardowo na runnerach macOS GitHub Actions)
set -euo pipefail

QT_VERSION="${QT_VERSION:-6.8.2}"
QT_PATH="$(qmake -query QT_INSTALL_PREFIX)"
SRC_OUT="${SRC_OUT:-$RUNNER_TEMP/QtSrc}"
BUILD_DIR="${BUILD_DIR:-$RUNNER_TEMP/build_qmysql}"
DEPLOY_TARGET="${MACOSX_DEPLOYMENT_TARGET:?Ustaw MACOSX_DEPLOYMENT_TARGET (workflow)}"
DEPS_PREFIX="${DEPS_PREFIX:-$RUNNER_TEMP/macos-deps}"
DEPS_SRC="${DEPS_SRC:-$RUNNER_TEMP/macos-deps-src}"
JOBS="$(sysctl -n hw.logicalcpu 2>/dev/null || echo 4)"

OPENSSL_VERSION="3.5.10"
OPENSSL_SHA256="809c73022dfbda5dc7c6c6908cb838d59cbbace61c02f4e6b5cbf0b3c456ca03"
MARIADB_CC_VERSION="3.4.11"
MARIADB_CC_SHA256="521c0712e9291fa96558df9e2ff431376a3a79329f13751896b694cae12765b4"

HOST_ARCH="$(uname -m)"
case "$HOST_ARCH" in
    arm64|x86_64) TARGET_ARCH="$HOST_ARCH" ;;
    *) echo "❌ Nieznana architektura runner'a: $HOST_ARCH"; exit 1 ;;
esac

echo "▶ Qt install prefix: $QT_PATH"
echo "▶ Qt version: $QT_VERSION"
echo "▶ Target arch: $TARGET_ARCH"
echo "▶ Minimalny macOS: $DEPLOY_TARGET"

# 1. OpenSSL i libmariadb ze źródeł o przypiętej sumie SHA-256
fetch_verified() {
    local url="$1" file="$2" sha="$3"
    curl -fsSL --retry 3 -o "$file" "$url"
    echo "$sha  $file" | shasum -a 256 -c -
}

rm -rf "$DEPS_PREFIX" "$DEPS_SRC"
mkdir -p "$DEPS_PREFIX" "$DEPS_SRC"

fetch_verified "https://github.com/openssl/openssl/releases/download/openssl-$OPENSSL_VERSION/openssl-$OPENSSL_VERSION.tar.gz" \
    "$DEPS_SRC/openssl.tar.gz" "$OPENSSL_SHA256"
mkdir -p "$DEPS_SRC/openssl"
tar -xzf "$DEPS_SRC/openssl.tar.gz" -C "$DEPS_SRC/openssl" --strip-components=1
case "$TARGET_ARCH" in
    x86_64) OPENSSL_TARGET="darwin64-x86_64-cc" ;;
    arm64)  OPENSSL_TARGET="darwin64-arm64-cc" ;;
esac
echo "▶ OpenSSL $OPENSSL_VERSION ($OPENSSL_TARGET)…"
(
    cd "$DEPS_SRC/openssl"
    ./Configure "$OPENSSL_TARGET" shared no-tests no-docs \
        --prefix="$DEPS_PREFIX" --openssldir="$DEPS_PREFIX/ssl" --libdir=lib \
        "-mmacosx-version-min=$DEPLOY_TARGET"
    make -j "$JOBS" build_sw >/dev/null
    make install_sw >/dev/null
)

fetch_verified "https://archive.mariadb.org/connector-c-$MARIADB_CC_VERSION/mariadb-connector-c-$MARIADB_CC_VERSION-src.tar.gz" \
    "$DEPS_SRC/mariadb-cc.tar.gz" "$MARIADB_CC_SHA256"
mkdir -p "$DEPS_SRC/mariadb-cc"
tar -xzf "$DEPS_SRC/mariadb-cc.tar.gz" -C "$DEPS_SRC/mariadb-cc" --strip-components=1
echo "▶ MariaDB Connector/C ${MARIADB_CC_VERSION}…"  # klamry: bash 3.2 wlicza bajty „…” do nazwy zmiennej
# Nazwa instalacyjna = pełna ścieżka (jak w brew), żeby macdeployqt znalazł i przepiął bibliotekę.
# OpenSSL wskazany wprost — brew na runnerze ma własny openssl@3.
# DEFAULT_SSL_VERIFY_SERVER_CERT=OFF jak w libmariadb z brew do 1.7.2 (w binarce brak napisu
# MARIADB_TLS_DISABLE_PEER_VERIFICATION): przy ON klient sam wymusza TLS z weryfikacją certyfikatu
# (plugins/auth/my_auth.c), czyli zmienia zachowanie połączeń z istniejącymi serwerami.
cmake -S "$DEPS_SRC/mariadb-cc" -B "$DEPS_SRC/mariadb-cc-build" -G Ninja \
    -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_OSX_ARCHITECTURES="$TARGET_ARCH" \
    -DCMAKE_OSX_DEPLOYMENT_TARGET="$DEPLOY_TARGET" \
    -DCMAKE_INSTALL_PREFIX="$DEPS_PREFIX" \
    -DCMAKE_INSTALL_NAME_DIR="$DEPS_PREFIX/lib/mariadb" \
    -DWITH_SSL=OPENSSL \
    -DOPENSSL_ROOT_DIR="$DEPS_PREFIX" \
    -DOPENSSL_INCLUDE_DIR="$DEPS_PREFIX/include" \
    -DOPENSSL_SSL_LIBRARY="$DEPS_PREFIX/lib/libssl.dylib" \
    -DOPENSSL_CRYPTO_LIBRARY="$DEPS_PREFIX/lib/libcrypto.dylib" \
    -DDEFAULT_SSL_VERIFY_SERVER_CERT=OFF \
    -DWITH_UNIT_TESTS=OFF \
    -DWITH_CURL=OFF >/dev/null
cmake --build "$DEPS_SRC/mariadb-cc-build" -j "$JOBS" >/dev/null
cmake --install "$DEPS_SRC/mariadb-cc-build" >/dev/null

MARIADB_LIB="$DEPS_PREFIX/lib/mariadb"
MARIADB_INCLUDE="$DEPS_PREFIX/include/mariadb"
if [[ ! -f "$MARIADB_LIB/libmariadb.dylib" || ! -f "$MARIADB_INCLUDE/mysql.h" ]]; then
    echo "❌ Brak libmariadb.dylib albo mysql.h w $DEPS_PREFIX"
    find "$DEPS_PREFIX" -name 'libmariadb*' -o -name 'mysql.h' | head -10
    exit 1
fi

# Biblioteki mają wskazywać wyłącznie siebie nawzajem i system — nie brew z runnera.
for lib in "$MARIADB_LIB/libmariadb.dylib" "$DEPS_PREFIX/lib/libssl.dylib" "$DEPS_PREFIX/lib/libcrypto.dylib"; do
    echo "▶ $(otool -D "$lib" | tail -n1)"
    otool -L "$lib" | tail -n +2
    FOREIGN="$(otool -L "$lib" | tail -n +2 | awk '{print $1}' \
        | grep -vE "^($DEPS_PREFIX/|/usr/lib/|/System/)" || true)"
    if [[ -n "$FOREIGN" ]]; then
        echo "❌ ${lib##*/} wskazuje biblioteki spoza $DEPS_PREFIX i systemu:"
        echo "$FOREIGN"
        exit 1
    fi
done
if ! grep -qF "$DEPS_PREFIX/lib/libssl" <<< "$(otool -L "$MARIADB_LIB/libmariadb.dylib")"; then
    echo "❌ libmariadb nie jest połączona z OpenSSL z $DEPS_PREFIX"
    exit 1
fi
if grep -qF MARIADB_TLS_DISABLE_PEER_VERIFICATION <<< "$(strings -a "$MARIADB_LIB/libmariadb.dylib")"; then
    echo "❌ libmariadb zbudowana z DEFAULT_SSL_VERIFY_SERVER_CERT=ON — wymusi TLS z weryfikacją"
    exit 1
fi

echo "✓ MariaDB lib: $MARIADB_LIB/libmariadb.dylib"
echo "✓ MariaDB include: $MARIADB_INCLUDE"

# 2. Pobierz Qt source dla qtbase
if [[ ! -d "$SRC_OUT/$QT_VERSION/Src/qtbase/src/plugins/sqldrivers" ]]; then
    echo "▶ Pobieram Qt sources (qtbase) przez aqt…"
    python -m aqt install-src mac "$QT_VERSION" --archives qtbase --outputdir "$SRC_OUT"
fi

SQLDRIVERS_SRC="$SRC_OUT/$QT_VERSION/Src/qtbase/src/plugins/sqldrivers"
if [[ ! -d "$SQLDRIVERS_SRC/mysql" ]]; then
    echo "❌ Brakuje źródeł mysql drivera w: $SQLDRIVERS_SRC/mysql"
    ls -la "$SQLDRIVERS_SRC/" || true
    exit 1
fi
echo "✓ SQL drivers sources: $SQLDRIVERS_SRC"

# 3. Wygeneruj CMakeLists dla pluginu i buduj
rm -rf "$BUILD_DIR"
mkdir -p "$BUILD_DIR"
echo "▶ Qt QtCore framework arch:"
lipo -info "$QT_PATH/lib/QtCore.framework/Versions/A/QtCore" 2>&1 || true
echo "▶ MariaDB dylib arch:"
lipo -info "$MARIADB_LIB/libmariadb.dylib" 2>&1 || true

cat > "$BUILD_DIR/CMakeLists.txt" <<EOF
cmake_minimum_required(VERSION 3.20)
set(CMAKE_OSX_ARCHITECTURES "$TARGET_ARCH" CACHE STRING "" FORCE)
project(BuildQMYSQL LANGUAGES CXX)
set(CMAKE_PREFIX_PATH "$QT_PATH")
set(QT_FEATURE_sql_mysql ON)

add_library(MySQL::MySQL UNKNOWN IMPORTED)
set_target_properties(MySQL::MySQL PROPERTIES
    IMPORTED_LOCATION "$MARIADB_LIB/libmariadb.dylib"
    INTERFACE_INCLUDE_DIRECTORIES "$MARIADB_INCLUDE"
)

add_subdirectory("$SQLDRIVERS_SRC" sqldrivers)

# Qt CMake helpers potrafią zignorować CMAKE_OSX_ARCHITECTURES — wymuś na target
foreach(_target QMYSQLDriverPlugin QSQLiteDriverPlugin)
    if(TARGET \${_target})
        set_property(TARGET \${_target} PROPERTY OSX_ARCHITECTURES "$TARGET_ARCH")
        message(STATUS "Wymuszam OSX_ARCHITECTURES=$TARGET_ARCH na \${_target}")
    endif()
endforeach()
EOF

echo "▶ cmake configure…"
cd "$BUILD_DIR"
export CMAKE_OSX_ARCHITECTURES="$TARGET_ARCH"
cmake -G Ninja . \
    -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_OSX_ARCHITECTURES="$TARGET_ARCH" \
    -DCMAKE_OSX_DEPLOYMENT_TARGET="$DEPLOY_TARGET" \
    -DCMAKE_HOST_SYSTEM_PROCESSOR="$TARGET_ARCH" \
    -DCMAKE_SYSTEM_PROCESSOR="$TARGET_ARCH" \
    -DMySQL_INCLUDE_DIRS="$MARIADB_INCLUDE" \
    -DMySQL_LIBRARIES="$MARIADB_LIB/libmariadb.dylib"

echo "▶ Effective OSX_ARCHITECTURES after configure:"
grep -E "^CMAKE_OSX_ARCHITECTURES" "$BUILD_DIR/CMakeCache.txt" || true

echo "▶ cmake build…"
cmake --build . -j "$(sysctl -n hw.logicalcpu 2>/dev/null || echo 4)"

# 4. Znajdź plugin i skopiuj do Qt plugins
PLUGIN="$(find "$BUILD_DIR" -name "libqsqlmysql.dylib" -type f | head -n1)"
if [[ -z "$PLUGIN" ]]; then
    echo "❌ Nie znaleziono libqsqlmysql.dylib po buildzie"
    echo "🔍 Dostępne pliki .dylib:"
    find "$BUILD_DIR" -name "*.dylib" -type f
    exit 1
fi

echo "✓ Plugin: $PLUGIN"
file "$PLUGIN"

mkdir -p "$QT_PATH/plugins/sqldrivers"
cp "$PLUGIN" "$QT_PATH/plugins/sqldrivers/libqsqlmysql.dylib"
echo "✅ Skopiowano do $QT_PATH/plugins/sqldrivers/libqsqlmysql.dylib"

# 5. Weryfikacja — zależności pluginu
echo "▶ Zależności pluginu:"
otool -L "$QT_PATH/plugins/sqldrivers/libqsqlmysql.dylib"

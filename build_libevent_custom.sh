#!/data/data/com.termux/files/usr/bin/bash
set -euo pipefail

# ---------- Configuracion autocontenida ----------
# Herramienta opcional de la cadena LP64 (MPI/paralela). No forma parte de los
# 9 pasos secuenciales y nunca debe escribir en fake_root64.
export APP_PREFIX="${APP_PREFIX:-/data/data/com.diamon.aster/files/usr}"
export DESTDIR="${DESTDIR:-${DEST_DIR:-$HOME/fake_root}}"
export FAKE_USR="${FAKE_USR:-$DESTDIR$APP_PREFIX}"
export TMX_PREFIX="${TMX_PREFIX:-/data/data/com.termux/files/usr}"
JOBS="${JOBS:-$(nproc)}"

log() {
  printf '\n=== %s ===\n' "$*"
}

warn() {
  printf 'ADVERTENCIA: %s\n' "$*" >&2
}

die() {
  printf 'ERROR: %s\n' "$*" >&2
  exit 1
}

need_cmd() {
  local cmd
  for cmd in "$@"; do
    command -v "$cmd" >/dev/null 2>&1 \
      || die "Falta '$cmd' en PATH. Instala los prerrequisitos antes de continuar."
  done
}

case "$DESTDIR" in
  *fake_root64*)
    die "DESTDIR=$DESTDIR es la cadena ILP64. Este script es para fake_root (LP64)."
    ;;
esac

cd "$HOME" || exit 1

mkdir -p "$FAKE_USR/include" "$FAKE_USR/lib" "$FAKE_USR/bin" "$FAKE_USR/lib/pkgconfig"

# No se ejecuta "pkg update": puede degradar GCC 16.
need_cmd wget tar make clang pkg-config readelf
need_file "$TMX_PREFIX/lib/libandroid-shmem.so"
need_file "$TMX_PREFIX/lib/libandroid-posix-semaphore.so"

export CC="${CC:-clang}"
export CXX="${CXX:-clang++}"
export AR="${AR:-llvm-ar}"
export RANLIB="${RANLIB:-llvm-ranlib}"
export LD="${LD:-ld.lld}"

export PATH="$FAKE_USR/bin:$TMX_PREFIX/bin:$PATH"
export CPPFLAGS="-I$FAKE_USR/include -I$TMX_PREFIX/include"
export CFLAGS="-fPIC -fPIE -O2 -ffile-prefix-map=$DESTDIR= $CPPFLAGS"
export CXXFLAGS="-fPIC -fPIE -O2 -ffile-prefix-map=$DESTDIR= $CPPFLAGS"
export LDFLAGS="-pie -Wl,-z,max-page-size=16384 -Wl,-z,common-page-size=16384 -L$FAKE_USR/lib -L$TMX_PREFIX/lib"
export PKG_CONFIG_PATH="$FAKE_USR/lib/pkgconfig:$TMX_PREFIX/lib/pkgconfig:${PKG_CONFIG_PATH:-}"
export LD_LIBRARY_PATH="$FAKE_USR/lib:$TMX_PREFIX/lib:${LD_LIBRARY_PATH:-}"

VER="${LIBEVENT_VERSION:-2.1.12-stable}"
TAR="$HOME/libevent-${VER}.tar.gz"
SRC="$HOME/libevent-${VER}"
BUILD="$HOME/libevent-build-${VER}"

rm -rf "$SRC" "$BUILD"
rm -f "$TAR"

log "Descargando libevent $VER"
wget -O "$TAR" "https://github.com/libevent/libevent/releases/download/release-${VER}/libevent-${VER}.tar.gz"
tar -xzf "$TAR" -C "$HOME"
rm -f "$TAR"

mkdir -p "$BUILD"
cd "$BUILD" || exit 1

bash "$SRC/configure" \
  --prefix="$APP_PREFIX" \
  --libdir="$APP_PREFIX/lib" \
  --disable-static \
  --enable-shared \
  --disable-openssl \
  CC="$CC" \
  CPPFLAGS="$CPPFLAGS" \
  CFLAGS="$CFLAGS" \
  LDFLAGS="$LDFLAGS"

make -j"$JOBS"
make install DESTDIR="$DESTDIR"

log "Bibliotecas instaladas"
find "$FAKE_USR/lib" -maxdepth 1 -name 'libevent*.so*' | sort

log "Headers instalados"
find "$FAKE_USR/include" -maxdepth 2 \( -name 'event.h' -o -path '*/event2/*' \) | sort | head -n 50

log "pkg-config"
find "$FAKE_USR/lib/pkgconfig" -maxdepth 1 -name 'libevent*.pc' | sort
sed -n '1,120p' "$FAKE_USR/lib/pkgconfig/libevent.pc" || true

log "Dependencias de libevent.so"
if [ -f "$FAKE_USR/lib/libevent.so" ]; then
  readelf -d "$FAKE_USR/lib/libevent.so" | grep NEEDED || true
fi

log "Alineacion 16KB"
if [ -f "$FAKE_USR/lib/libevent.so" ]; then
  readelf -l "$FAKE_USR/lib/libevent.so" | grep LOAD || true
fi

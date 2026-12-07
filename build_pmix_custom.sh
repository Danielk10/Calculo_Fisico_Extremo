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

need_file() {
  [ -e "$1" ] || die "Falta el archivo: $1"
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
need_file "$FAKE_USR/lib/libevent.so"
need_file "$FAKE_USR/lib/libhwloc.so"
need_file "$FAKE_USR/lib/pkgconfig/libevent.pc"
need_file "$FAKE_USR/lib/pkgconfig/hwloc.pc"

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

VER="${PMIX_VERSION:-5.0.11}"
TAR="$HOME/pmix-${VER}.tar.gz"
SRC="$HOME/pmix-${VER}"
BUILD="$HOME/pmix-build-${VER}"

rm -rf "$SRC" "$BUILD"
rm -f "$TAR"

log "Descargando PMIx $VER"
wget -O "$TAR" "https://github.com/openpmix/openpmix/releases/download/v${VER}/pmix-${VER}.tar.gz"
tar -xzf "$TAR" -C "$HOME"
rm -f "$TAR"

mkdir -p "$BUILD"
cd "$BUILD" || exit 1

log "Dependencias detectadas"
pkg-config --modversion libevent
pkg-config --modversion hwloc

set +e
bash "$SRC/configure" \
  --prefix="$APP_PREFIX" \
  --libdir="$APP_PREFIX/lib" \
  --includedir="$APP_PREFIX/include" \
  --disable-static \
  --enable-shared \
  --enable-devel-headers \
  --with-libevent="$FAKE_USR" \
  --with-libevent-libdir="$FAKE_USR/lib" \
  --with-hwloc="$FAKE_USR" \
  --with-hwloc-libdir="$FAKE_USR/lib" \
  CC="$CC" \
  CXX="$CXX" \
  CPPFLAGS="$CPPFLAGS" \
  CFLAGS="$CFLAGS" \
  CXXFLAGS="$CXXFLAGS" \
  LDFLAGS="$LDFLAGS" \
  PKG_CONFIG_PATH="$PKG_CONFIG_PATH"
cfg_status=$?
set -e

if [ "$cfg_status" -ne 0 ]; then
  tail -n 120 config.log || true
  exit "$cfg_status"
fi

make -j"$JOBS"
make install DESTDIR="$DESTDIR"

log "Bibliotecas instaladas"
find "$FAKE_USR/lib" -maxdepth 1 -name 'libpmix*.so*' | sort

log "Headers instalados"
find "$FAKE_USR/include" -maxdepth 3 \( -name 'pmix*.h' -o -path '*/pmix/*.h' \) | sort | head -n 120

log "Binarios instalados"
find "$FAKE_USR/bin" -maxdepth 1 \( -name 'pmix*' -o -name 'p*tool*' \) | sort || true

log "pkg-config"
find "$FAKE_USR/lib/pkgconfig" -maxdepth 1 -name 'pmix*.pc' | sort
sed -n '1,180p' "$FAKE_USR/lib/pkgconfig/pmix.pc" || true

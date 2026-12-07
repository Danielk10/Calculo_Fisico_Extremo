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
need_file "$FAKE_USR/lib/libpmix.so"
need_file "$FAKE_USR/lib/libhwloc.so"
need_file "$FAKE_USR/lib/libevent.so"
need_file "$FAKE_USR/lib/pkgconfig/pmix.pc"

export CC="${CC:-clang}"
export CXX="${CXX:-clang++}"
export AR="${AR:-llvm-ar}"
export RANLIB="${RANLIB:-llvm-ranlib}"
export LD="${LD:-ld.lld}"

# PRRTE se niega a compilar si encuentra archivos .la de PMIx en el prefijo.
# Se apartan temporalmente y se restauran SIEMPRE al salir, incluso si falla.
LA_BACKUP="$HOME/la_files_backup_prrte"
rm -rf "$LA_BACKUP"
mkdir -p "$LA_BACKUP"

restore_la_files() {
  if [ -d "$LA_BACKUP" ]; then
    find "$LA_BACKUP" -maxdepth 1 -name '*.la' -exec mv -f {} "$FAKE_USR/lib/" \; 2>/dev/null || true
    rmdir "$LA_BACKUP" 2>/dev/null || true
  fi
}
trap restore_la_files EXIT INT TERM

if [ -d "$FAKE_USR/lib" ]; then
  log "Apartando archivos .la temporalmente"
  find "$FAKE_USR/lib" -maxdepth 1 -name '*.la' -exec mv -f {} "$LA_BACKUP/" \; 2>/dev/null || true
fi

export PATH="$FAKE_USR/bin:$TMX_PREFIX/bin:$PATH"
export CPPFLAGS="-I$FAKE_USR/include -I$FAKE_USR/include/pmix -I$TMX_PREFIX/include"
export CFLAGS="-fPIC -fPIE -O2 -ffile-prefix-map=$DESTDIR= -Wno-error=implicit-function-declaration $CPPFLAGS"
export CXXFLAGS="-fPIC -fPIE -O2 -ffile-prefix-map=$DESTDIR= -Wno-error=implicit-function-declaration $CPPFLAGS"

# Micro-biblioteca de compatibilidad para Android Bionic (rindex/getdtablesize).
log "Creando compatibilidad Bionic para PRRTE"
cat > "$HOME/prrte_compat.c" <<'EOF'
#include <unistd.h>
#include <string.h>

int getdtablesize(void) {
    return sysconf(_SC_OPEN_MAX);
}

char *rindex(const char *s, int c) {
    return strrchr(s, c);
}
EOF
"$CC" -fPIC -O2 -c "$HOME/prrte_compat.c" -o "$HOME/prrte_compat.o"
"$AR" rcs "$FAKE_USR/lib/libprrte_compat.a" "$HOME/prrte_compat.o"
rm -f "$HOME/prrte_compat.c" "$HOME/prrte_compat.o"

export LDFLAGS="-pie -Wl,-z,max-page-size=16384 -Wl,-z,common-page-size=16384 -L$FAKE_USR/lib -L$TMX_PREFIX/lib -lprrte_compat"
export PKG_CONFIG_PATH="$FAKE_USR/lib/pkgconfig:$TMX_PREFIX/lib/pkgconfig:${PKG_CONFIG_PATH:-}"
export LD_LIBRARY_PATH="$FAKE_USR/lib:$TMX_PREFIX/lib:${LD_LIBRARY_PATH:-}"

VER="${PRRTE_VERSION:-3.0.13}"
TAR="$HOME/prrte-${VER}.tar.gz"
SRC="$HOME/prrte-${VER}"
BUILD="$HOME/prrte-build-${VER}"

rm -rf "$SRC" "$BUILD"
rm -f "$TAR"

log "Descargando PRRTE $VER"
wget -O "$TAR" "https://github.com/openpmix/prrte/releases/download/v${VER}/prrte-${VER}.tar.gz"
tar -xzf "$TAR" -C "$HOME"
rm -f "$TAR"

mkdir -p "$BUILD"
cd "$BUILD" || exit 1

log "Verificando dependencias en fake_root"
pkg-config --modversion pmix
pkg-config --modversion hwloc
pkg-config --modversion libevent

set +e
bash "$SRC/configure" \
  --prefix="$APP_PREFIX" \
  --libdir="$APP_PREFIX/lib" \
  --disable-static \
  --enable-shared \
  --disable-debug \
  --with-libevent="$FAKE_USR" \
  --with-hwloc="$FAKE_USR" \
  --with-pmix="$FAKE_USR" \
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

# Restauracion inmediata; el trap queda como red de seguridad.
restore_la_files
trap - EXIT INT TERM

log "Binarios de PRRTE instalados"
find "$FAKE_USR/bin" -maxdepth 1 \( -name 'prte*' -o -name 'pterm*' -o -name 'prun*' \) | sort || true

log "Bibliotecas de PRRTE instaladas"
find "$FAKE_USR/lib" -maxdepth 1 -name 'libprrte*.so*' | sort || true

log "Dependencias de libprrte.so"
if [ -f "$FAKE_USR/lib/libprrte.so" ]; then
  readelf -d "$FAKE_USR/lib/libprrte.so" | grep NEEDED || true
fi

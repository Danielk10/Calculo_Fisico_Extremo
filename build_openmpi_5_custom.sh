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
need_cmd wget tar make clang gfortran pkg-config readelf
need_file "$TMX_PREFIX/lib/libandroid-shmem.so"
need_file "$TMX_PREFIX/lib/libandroid-posix-semaphore.so"
need_file "$FAKE_USR/lib/libpmix.so"
need_file "$FAKE_USR/lib/libprrte.so"
need_file "$FAKE_USR/lib/libhwloc.so"
need_file "$FAKE_USR/lib/libevent.so"

export CC="${CC:-clang}"
export CXX="${CXX:-clang++}"
export FC="${FC:-gfortran}"
export F77="${F77:-gfortran}"
export AR="${AR:-llvm-ar}"
export RANLIB="${RANLIB:-llvm-ranlib}"
export LD="${LD:-ld.lld}"

export OPAL_DESTDIR="$DESTDIR"
export OPAL_PREFIX="$APP_PREFIX"

export PATH="$FAKE_USR/bin:$TMX_PREFIX/bin:$PATH"
export CPPFLAGS="-I$FAKE_USR/include -I$FAKE_USR/include/pmix -I$TMX_PREFIX/include"

export CFLAGS="-fPIC -fPIE -O2 -ffile-prefix-map=$DESTDIR= $CPPFLAGS"
export CXXFLAGS="-fPIC -fPIE -O2 -ffile-prefix-map=$DESTDIR= $CPPFLAGS"
export FCFLAGS="-fPIC -fPIE -O2"
export FFLAGS="-fPIC -fPIE -O2"

export LDFLAGS="-pie -Wl,-z,max-page-size=16384 -Wl,-z,common-page-size=16384 -L$FAKE_USR/lib -L$TMX_PREFIX/lib -landroid-shmem -landroid-posix-semaphore -Wl,--allow-shlib-undefined"
export PKG_CONFIG_PATH="$FAKE_USR/lib/pkgconfig:$TMX_PREFIX/lib/pkgconfig:${PKG_CONFIG_PATH:-}"
export LD_LIBRARY_PATH="$FAKE_USR/lib:$TMX_PREFIX/lib:${LD_LIBRARY_PATH:-}"

VER="${OPENMPI_VERSION:-5.0.11}"
TAR="$HOME/openmpi-${VER}.tar.gz"
SRC="$HOME/openmpi-${VER}"
BUILD="$HOME/openmpi-build-${VER}"

rm -rf "$SRC" "$BUILD"
rm -f "$TAR"

log "Descargando Open MPI $VER"
wget -O "$TAR" "https://download.open-mpi.org/release/open-mpi/v5.0/openmpi-${VER}.tar.gz"
tar -xzf "$TAR" -C "$HOME"
rm -f "$TAR"

# Bypass para la trampa de malloc.h de Bionic.
log "Protegiendo malloc.h contra inclusiones tempranas del sistema"
{
  echo '#ifndef BEGIN_C_DECLS'
  echo '#include_next <malloc.h>'
  echo '#else'
  cat "$SRC/opal/util/malloc.h"
  echo '#endif'
} > "$SRC/opal/util/malloc.h.tmp"
mv "$SRC/opal/util/malloc.h.tmp" "$SRC/opal/util/malloc.h"

mkdir -p "$BUILD"
cd "$BUILD" || exit 1

log "Ejecutando configure"
bash "$SRC/configure" \
  --prefix="$APP_PREFIX" \
  --libdir="$APP_PREFIX/lib" \
  --disable-static \
  --enable-shared \
  --disable-io-romio \
  --disable-picky \
  --with-libevent="$FAKE_USR" \
  --with-hwloc="$FAKE_USR" \
  --with-pmix="$FAKE_USR" \
  --with-prrte="$FAKE_USR" \
  --enable-mca-no-build=memory_patcher \
  --enable-mpi-fortran=all \
  CC="$CC" \
  CXX="$CXX" \
  FC="$FC" \
  F77="$F77" \
  CPPFLAGS="$CPPFLAGS" \
  CFLAGS="$CFLAGS" \
  CXXFLAGS="$CXXFLAGS" \
  FCFLAGS="$FCFLAGS" \
  FFLAGS="$FFLAGS" \
  LDFLAGS="$LDFLAGS" \
  PKG_CONFIG_PATH="$PKG_CONFIG_PATH"

# Wrappers de compilacion: Bionic no tiene bcmp y algunas cabeceras necesitan
# stdlib/string/strings antes de usarlas.
log "Creando interceptores de compilacion"
FORCED_FLAGS="-include stdlib.h -include string.h -include strings.h -DSHMLBA=4096 -Dbcmp=memcmp -Wno-error=implicit-function-declaration -Wno-error=int-conversion -Wno-int-conversion"

cat > "$HOME/ompi_clang_wrapper" <<EOF
#!/data/data/com.termux/files/usr/bin/bash
exec clang $FORCED_FLAGS "\$@"
EOF

cat > "$HOME/ompi_clangxx_wrapper" <<EOF
#!/data/data/com.termux/files/usr/bin/bash
exec clang++ $FORCED_FLAGS "\$@"
EOF

chmod +x "$HOME/ompi_clang_wrapper" "$HOME/ompi_clangxx_wrapper"

log "Compilando Open MPI"
make -j"$JOBS" CC="$HOME/ompi_clang_wrapper" CXX="$HOME/ompi_clangxx_wrapper"
make install DESTDIR="$DESTDIR"

rm -f "$HOME/ompi_clang_wrapper" "$HOME/ompi_clangxx_wrapper"

log "Binarios instalados"
find "$FAKE_USR/bin" -maxdepth 1 \( -name 'mpicc' -o -name 'mpirun' -o -name 'ompi_info' \) | sort || true

log "Dependencias de libmpi.so"
if [ -f "$FAKE_USR/lib/libmpi.so" ]; then
  readelf -d "$FAKE_USR/lib/libmpi.so" | grep NEEDED || true
fi

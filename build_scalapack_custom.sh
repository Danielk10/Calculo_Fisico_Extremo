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
need_cmd wget tar make cmake clang pkg-config readelf
need_file "$TMX_PREFIX/lib/libandroid-shmem.so"
need_file "$TMX_PREFIX/lib/libandroid-posix-semaphore.so"
need_file "$FAKE_USR/bin/mpicc"
need_file "$FAKE_USR/bin/mpifort"
need_file "$FAKE_USR/lib/libopenblas.so"

export OPAL_DESTDIR="$DESTDIR"
export OPAL_PREFIX="$APP_PREFIX"

export PATH="$FAKE_USR/bin:$TMX_PREFIX/bin:$PATH"
export LD_LIBRARY_PATH="$FAKE_USR/lib:$TMX_PREFIX/lib:${LD_LIBRARY_PATH:-}"

export CC="$FAKE_USR/bin/mpicc"
export FC="$FAKE_USR/bin/mpifort"
export CXX="$FAKE_USR/bin/mpic++"
export AR="${AR:-llvm-ar}"
export RANLIB="${RANLIB:-llvm-ranlib}"
export LD="${LD:-ld.lld}"

export CPPFLAGS="-I$FAKE_USR/include -I$TMX_PREFIX/include"

export CFLAGS="-fPIC -fPIE -O2 -Wno-error=implicit-function-declaration -ffile-prefix-map=$DESTDIR= $CPPFLAGS"
export CXXFLAGS="-fPIC -fPIE -O2 -Wno-error=implicit-function-declaration -ffile-prefix-map=$DESTDIR= $CPPFLAGS"
export FFLAGS="-fPIC -fPIE -O2"
export FCFLAGS="-fPIC -fPIE -O2"

# Ejecutables con -pie; librerias compartidas sin -pie.
export EXE_LDFLAGS="-pie -fuse-ld=lld -Wl,-z,max-page-size=16384 -Wl,-z,common-page-size=16384 -L$FAKE_USR/lib -L$TMX_PREFIX/lib -landroid-shmem -landroid-posix-semaphore -lpthread"
export SHARED_LDFLAGS="-fuse-ld=lld -Wl,-z,max-page-size=16384 -Wl,-z,common-page-size=16384 -L$FAKE_USR/lib -L$TMX_PREFIX/lib -landroid-shmem -landroid-posix-semaphore -lpthread"

export PKG_CONFIG_PATH="$FAKE_USR/lib/pkgconfig:$TMX_PREFIX/lib/pkgconfig:${PKG_CONFIG_PATH:-}"

VER="${SCALAPACK_VERSION:-2.2.2}"
TAR="$HOME/scalapack-${VER}.tar.gz"
SRC="$HOME/scalapack-${VER}"
BUILD="$HOME/scalapack-build-${VER}"

rm -rf "$SRC" "$BUILD"
rm -f "$TAR"

log "Descargando ScaLAPACK $VER"
wget -O "$TAR" "https://github.com/Reference-ScaLAPACK/scalapack/archive/refs/tags/v${VER}.tar.gz"
tar -xzf "$TAR" -C "$HOME"
rm -f "$TAR"

log "Actualizando politica de CMake para CMake 4"
find "$SRC" -name "CMakeLists.txt" -exec sed -i 's/cmake_minimum_required[[:space:]]*(VERSION[[:space:]]*[0-9.]*)/cmake_minimum_required(VERSION 3.10)/g' {} +

mkdir -p "$BUILD"
cd "$BUILD" || exit 1

log "Verificando entorno OpenMPI/OpenBLAS"
"$FAKE_USR/bin/mpicc" --showme || true
"$FAKE_USR/bin/mpifort" --showme || true

log "Configurando ScaLAPACK"
cmake "$SRC" \
  -DCMAKE_INSTALL_PREFIX="$APP_PREFIX" \
  -DCMAKE_INSTALL_LIBDIR=lib \
  -DBUILD_SHARED_LIBS=ON \
  -DBUILD_STATIC_LIBS=OFF \
  -DBUILD_TESTING=OFF \
  -DCMAKE_C_COMPILER="$CC" \
  -DCMAKE_CXX_COMPILER="$CXX" \
  -DCMAKE_Fortran_COMPILER="$FC" \
  -DMPI_C_COMPILER="$CC" \
  -DMPI_CXX_COMPILER="$CXX" \
  -DMPI_Fortran_COMPILER="$FC" \
  -DCMAKE_C_FLAGS="$CFLAGS" \
  -DCMAKE_CXX_FLAGS="$CXXFLAGS" \
  -DCMAKE_Fortran_FLAGS="$FFLAGS" \
  -DCMAKE_EXE_LINKER_FLAGS="$EXE_LDFLAGS" \
  -DCMAKE_SHARED_LINKER_FLAGS="$SHARED_LDFLAGS" \
  -DBLAS_LIBRARIES="$FAKE_USR/lib/libopenblas.so" \
  -DLAPACK_LIBRARIES="$FAKE_USR/lib/libopenblas.so" \
  -DSCALAPACK_BUILD_TESTS=OFF

log "Compilando ScaLAPACK"
cmake --build . -j"$JOBS"

log "Instalando ScaLAPACK en fake_root"
DESTDIR="$DESTDIR" cmake --install .

log "Bibliotecas instaladas"
find "$FAKE_USR/lib" -maxdepth 1 -name 'libscalapack*.so*' | sort || true

log "Dependencias de libscalapack.so"
if [ -f "$FAKE_USR/lib/libscalapack.so" ]; then
  readelf -d "$FAKE_USR/lib/libscalapack.so" | grep NEEDED || true
fi

log "Alineacion 16KB"
if [ -f "$FAKE_USR/lib/libscalapack.so" ]; then
  readelf -l "$FAKE_USR/lib/libscalapack.so" | grep LOAD || true
fi

log "ScaLAPACK $VER compilado correctamente"

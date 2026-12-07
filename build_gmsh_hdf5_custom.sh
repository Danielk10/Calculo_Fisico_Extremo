#!/data/data/com.termux/files/usr/bin/bash
set -euo pipefail

# ---------- Configuracion autocontenida ----------
# Herramienta opcional de la cadena LP64. Compila Gmsh con OCCT, HDF5 y MED.
# No forma parte de los 9 pasos secuenciales y nunca debe escribir en
# fake_root64.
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

# No se ejecuta "pkg update": puede degradar GCC 16.
need_cmd git cmake clang gfortran pkg-config readelf

export CC="${CC:-clang}"
export CXX="${CXX:-clang++}"
export FC="${FC:-gfortran}"

export COMMON_CFLAGS="-fPIC -fPIE -Oz -ffile-prefix-map=$DESTDIR= -I$FAKE_USR/include -I$TMX_PREFIX/include"
export COMMON_CXXFLAGS="-fPIC -fPIE -Oz -ffile-prefix-map=$DESTDIR= -I$FAKE_USR/include -I$TMX_PREFIX/include"
export COMMON_FFLAGS="-fPIC -fPIE -Oz -fallow-argument-mismatch -Wno-error"

export BASE_LDFLAGS="-Wl,-z,max-page-size=16384 -Wl,-z,common-page-size=16384 -L$FAKE_USR/lib -L$TMX_PREFIX/lib"
export EXE_LDFLAGS="-pie $BASE_LDFLAGS"
export SHARED_LDFLAGS="$BASE_LDFLAGS"

export PKG_CONFIG_PATH="$FAKE_USR/lib/pkgconfig:$TMX_PREFIX/lib/pkgconfig:${PKG_CONFIG_PATH:-}"
export LD_LIBRARY_PATH="$FAKE_USR/lib:$TMX_PREFIX/lib:${LD_LIBRARY_PATH:-}"

log "Verificando OpenCASCADE"
find "$FAKE_USR/lib" -maxdepth 1 \( -name 'libTKBRep.so' -o -name 'libTKTopAlgo.so' -o -name 'libTKernel.so' \) | sort
need_file "$FAKE_USR/lib/libTKernel.so"

log "Verificando HDF5 propio en fake_root"
need_file "$FAKE_USR/lib/libhdf5.so"
need_file "$FAKE_USR/lib/libhdf5_hl.so"
need_file "$FAKE_USR/include/hdf5.h"

log "Verificando MEDfile propio en fake_root"
need_file "$FAKE_USR/lib/libmedC.so"
need_file "$FAKE_USR/include/med.h"

GMSH_REF="${GMSH_REF:-}"

if [ -n "$GMSH_REF" ]; then
  log "Clonando Gmsh ($GMSH_REF)"
  rm -rf "$HOME/gmsh"
  git clone --branch "$GMSH_REF" --depth 1 https://gitlab.onelab.info/gmsh/gmsh.git "$HOME/gmsh"
else
  log "Clonando Gmsh (rama por defecto)"
  rm -rf "$HOME/gmsh"
  git clone --depth 1 https://gitlab.onelab.info/gmsh/gmsh.git "$HOME/gmsh"
fi
cd "$HOME/gmsh" || exit 1

log "Configurando Gmsh con CMake para Termux/Android"
mkdir -p build
cd build || exit 1
rm -rf ./*

cmake .. \
  -DCMAKE_INSTALL_PREFIX="$APP_PREFIX" \
  -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_C_COMPILER="$CC" \
  -DCMAKE_CXX_COMPILER="$CXX" \
  -DCMAKE_Fortran_COMPILER="$FC" \
  -DCMAKE_C_FLAGS="$COMMON_CFLAGS" \
  -DCMAKE_CXX_FLAGS="$COMMON_CXXFLAGS" \
  -DCMAKE_Fortran_FLAGS="$COMMON_FFLAGS" \
  -DCMAKE_SHARED_LINKER_FLAGS="$SHARED_LDFLAGS" \
  -DCMAKE_EXE_LINKER_FLAGS="$EXE_LDFLAGS" \
  -DCMAKE_PREFIX_PATH="$FAKE_USR;$TMX_PREFIX" \
  -DHDF5_ROOT="$FAKE_USR" \
  -DHDF5_NO_FIND_PACKAGE_CONFIG_FILE=ON \
  -DHDF5_INCLUDE_DIR="$FAKE_USR/include" \
  -DHDF5_LIBRARY="$FAKE_USR/lib/libhdf5.so" \
  -DHDF5_HL_LIBRARY="$FAKE_USR/lib/libhdf5_hl.so" \
  -DHDF5_C_LIBRARY="$FAKE_USR/lib/libhdf5.so" \
  -DMEDFILE_ROOT_DIR="$FAKE_USR" \
  -DMEDFILE_INCLUDE_DIR="$FAKE_USR/include" \
  -DMEDFILE_LIBRARY="$FAKE_USR/lib/libmedC.so" \
  -DENABLE_FLTK=OFF \
  -DENABLE_OPENGL=OFF \
  -DENABLE_MPI=OFF \
  -DENABLE_BUILD_DYNAMIC=ON \
  -DENABLE_BUILD_SHARED=ON \
  -DENABLE_NETGEN=ON \
  -DENABLE_TETGEN=ON \
  -DENABLE_MED=ON \
  -DENABLE_OCC=ON

log "Compilando Gmsh"
cmake --build . --parallel "$JOBS"

log "Instalando en fake_root"
DESTDIR="$DESTDIR" cmake --install .

log "Compilacion de Gmsh finalizada"

if [ -f "$FAKE_USR/lib/libgmsh.so" ]; then
  ls -lh "$FAKE_USR/lib/libgmsh.so"
else
  die "No se encontro libgmsh.so."
fi

if [ -f "$FAKE_USR/bin/gmsh" ]; then
  ls -lh "$FAKE_USR/bin/gmsh"
else
  warn "No se genero el ejecutable gmsh; en build headless puede interesar solo libgmsh.so."
fi

log "Alineacion 16KB"
readelf -l "$FAKE_USR/lib/libgmsh.so" | grep LOAD || true

log "Dependencias directas de libgmsh.so"
readelf -d "$FAKE_USR/lib/libgmsh.so" | grep NEEDED || true

log "Verificando OpenCASCADE en Gmsh"
readelf -d "$FAKE_USR/lib/libgmsh.so" | grep TK || warn "No se detectaron dependencias TK directas; puede haber enlace indirecto."

log "Verificando HDF5 en Gmsh"
readelf -d "$FAKE_USR/lib/libgmsh.so" | grep -i hdf5 || warn "No se detecto libhdf5.so como dependencia directa."

log "Verificando MED en Gmsh"
readelf -d "$FAKE_USR/lib/libgmsh.so" | grep -i medc || warn "No se detecto libmedC.so como dependencia directa."

log "Simbolos OCC dentro de libgmsh.so"
nm -D "$FAKE_USR/lib/libgmsh.so" 2>/dev/null | grep -E "TopoDS_|BRep_|Geom_|STEPControl_" | head || true

log "Simbolos MED dentro de libgmsh.so"
nm -D "$FAKE_USR/lib/libgmsh.so" 2>/dev/null | grep -iE "MED|H5" | head || true

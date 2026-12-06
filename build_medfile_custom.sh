#!/data/data/com.termux/files/usr/bin/bash
set -euo pipefail

# ---------- Configuracion autocontenida ----------
# Este script se puede ejecutar solo; no depende de otros scripts.
# Respeta el orden de la cadena secuencial:
#   OpenBLAS -> Boost -> NumPy -> HDF5 -> METIS -> SCOTCH -> MUMPS -> MED -> Code_Aster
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

need_dir() {
  [ -d "$1" ] || die "Falta el directorio: $1"
}

verify_git_commit() {
  local repo="$1"
  local expected="$2"
  local actual
  actual="$(git -C "$repo" rev-parse HEAD)"
  [ "$actual" = "$expected" ] \
    || die "Commit inesperado en $repo: $actual (esperado $expected)."
}

check_elf_16k() {
  local file="$1"
  local align count=0

  need_file "$file"
  command -v readelf >/dev/null 2>&1 || die "Falta readelf (binutils)."

  while read -r align; do
    [ -n "$align" ] || continue
    count=$((count + 1))
    if (( align < 16384 )); then
      die "$file tiene un segmento LOAD con alineacion $((align)) < 16384."
    fi
  done < <(readelf -lW "$file" | awk '$1 == "LOAD" {print $NF}')

  [ "$count" -gt 0 ] || die "No se encontraron segmentos LOAD en $file."
  echo "OK: $file alineado a 16 KB ($count segmentos LOAD)."
}

check_hdf5_1_14() {
  local header="$FAKE_USR/include/H5public.h"
  local major minor release

  need_file "$header"

  major="$(awk '$1 == "#define" && $2 == "H5_VERS_MAJOR" {print $3; exit}' "$header")"
  minor="$(awk '$1 == "#define" && $2 == "H5_VERS_MINOR" {print $3; exit}' "$header")"
  release="$(awk '$1 == "#define" && $2 == "H5_VERS_RELEASE" {print $3; exit}' "$header")"

  [ -n "$major" ] && [ -n "$minor" ] && [ -n "$release" ] \
    || die "No se pudo determinar la version de HDF5 en $header."

  if [ "$major" != "1" ] || [ "$minor" != "14" ]; then
    die "HDF5 instalado es ${major}.${minor}.${release}; MED 6.0.1 exige la rama 1.14."
  fi

  echo "OK: HDF5 ${major}.${minor}.${release} compatible con MED 6.0.1."
}

# MED 6.0.1 exige HDF5 1.14.x. Se valida la version en lugar de parchear
# el chequeo de CMake con IF (FALSE).
MED_VERSION="6.0.1"
MED_COMMIT="2802c28811a11039da90071b938b5411e56c0ef6"
SRC="$HOME/med-${MED_VERSION}"
BUILD="$HOME/medfile-build"

need_cmd git cmake clang gfortran make readelf

check_hdf5_1_14

rm -rf "$SRC" "$BUILD"
log "Descargando MED ${MED_VERSION}"
git clone --depth 1 --branch "v${MED_VERSION}" \
  https://github.com/chennes/med.git "$SRC"
verify_git_commit "$SRC" "$MED_COMMIT"

mkdir -p "$BUILD"
cd "$BUILD" || die "No se pudo entrar en $BUILD"

export CC="$TMX_PREFIX/bin/clang"
export CXX="$TMX_PREFIX/bin/clang++"
export FC="$TMX_PREFIX/bin/gfortran"

export COMMON_CFLAGS="-fPIC -fPIE -Oz -ffile-prefix-map=$DESTDIR= -I$FAKE_USR/include -I$TMX_PREFIX/include"
export COMMON_CXXFLAGS="$COMMON_CFLAGS"
export COMMON_FCFLAGS="-fPIC -fPIE -Oz -fallow-argument-mismatch -ffile-prefix-map=$DESTDIR= -I$FAKE_USR/include -I$TMX_PREFIX/include"
export BASE_LDFLAGS="-Wl,-z,max-page-size=16384 -Wl,-z,common-page-size=16384 -L$FAKE_USR/lib -L$TMX_PREFIX/lib"
export EXE_LDFLAGS="-pie $BASE_LDFLAGS"
export SHARED_LDFLAGS="$BASE_LDFLAGS"

export PKG_CONFIG_PATH="$FAKE_USR/lib/pkgconfig:$TMX_PREFIX/lib/pkgconfig:${PKG_CONFIG_PATH:-}"
export LD_LIBRARY_PATH="$FAKE_USR/lib:$TMX_PREFIX/lib:${LD_LIBRARY_PATH:-}"

log "Configurando MED ${MED_VERSION} contra HDF5 1.14.6"
cmake "$SRC" \
  -DCMAKE_INSTALL_PREFIX="$APP_PREFIX" \
  -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_C_COMPILER="$CC" \
  -DCMAKE_CXX_COMPILER="$CXX" \
  -DCMAKE_Fortran_COMPILER="$FC" \
  -DCMAKE_C_FLAGS="$COMMON_CFLAGS" \
  -DCMAKE_CXX_FLAGS="$COMMON_CXXFLAGS" \
  -DCMAKE_Fortran_FLAGS="$COMMON_FCFLAGS" \
  -DCMAKE_SHARED_LINKER_FLAGS="$SHARED_LDFLAGS" \
  -DCMAKE_EXE_LINKER_FLAGS="$EXE_LDFLAGS" \
  -DCMAKE_PREFIX_PATH="$FAKE_USR;$TMX_PREFIX" \
  -DCMAKE_POLICY_VERSION_MINIMUM=3.5 \
  -DHDF5_ROOT_DIR="$FAKE_USR" \
  -DHDF5_INCLUDE_DIR="$FAKE_USR/include" \
  -DHDF5_LIBRARY="$FAKE_USR/lib/libhdf5.so" \
  -DHDF5_Fortran_LIBRARY="$FAKE_USR/lib/libhdf5_fortran.so" \
  -DHDF5_Fortran_INCLUDE_DIR="$FAKE_USR/include" \
  -DHDF5_NO_FIND_PACKAGE_CONFIG_FILE=ON \
  -DMEDFILE_BUILD_TESTS=OFF \
  -DMEDFILE_BUILD_SHARED_LIBS=ON \
  -DMEDFILE_BUILD_STATIC_LIBS=OFF \
  -DMEDFILE_BUILD_PYTHON=OFF \
  -DMEDFILE_INSTALL_DOC=OFF \
  -DMEDFILE_USE_MPI=OFF \
  -DBUILD_SHARED_LIBS=ON

log "Compilando MED ${MED_VERSION}"
cmake --build . --parallel "$JOBS"

log "Instalando MED en fake_root"
DESTDIR="$DESTDIR" cmake --install .

log "Verificando MED"
for lib in libmedC.so libmed.so libmedfwrap.so; do
  need_file "$FAKE_USR/lib/$lib"
done
need_file "$FAKE_USR/include/med.h"

check_elf_16k "$FAKE_USR/lib/libmedC.so"

readelf -d "$FAKE_USR/lib/libmedC.so" | grep NEEDED || true

log "MED ${MED_VERSION} instalado en $FAKE_USR"

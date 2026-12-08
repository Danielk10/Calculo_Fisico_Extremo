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

# HDF5 1.14.6: version exigida por MED 6.0.1.
# No se usa master (2.3.0) ni se desactiva el chequeo de version de MED.
HDF5_VERSION="1.14.6"
HDF5_TAG="hdf5_1.14.6"
HDF5_COMMIT="7bf340440909d468dbb3cf41f0ea0d87f5050cea"
SRC="$HOME/hdf5-${HDF5_VERSION}"
BUILD="$SRC/build"

need_cmd git cmake clang gfortran make readelf

rm -rf "$SRC"
log "Descargando HDF5 ${HDF5_VERSION}"
git clone --branch "$HDF5_TAG" --depth 1 \
  https://github.com/HDFGroup/hdf5.git "$SRC"
verify_git_commit "$SRC" "$HDF5_COMMIT"

mkdir -p "$FAKE_USR/lib" "$FAKE_USR/include" "$BUILD"
cd "$BUILD" || die "No se pudo entrar en $BUILD"

export CC="$TMX_PREFIX/bin/clang"
export CXX="$TMX_PREFIX/bin/clang++"
export FC="$TMX_PREFIX/bin/gfortran"

export COMMON_CPPFLAGS="-I$FAKE_USR/include -I$TMX_PREFIX/include"
export COMMON_CFLAGS="-fPIC -fPIE -Oz -ffile-prefix-map=$DESTDIR="
export COMMON_CXXFLAGS="-fPIC -fPIE -Oz -ffile-prefix-map=$DESTDIR="
export COMMON_FCFLAGS="-fPIC -fPIE -Oz -ffile-prefix-map=$DESTDIR="

export BASE_LDFLAGS="-Wl,-z,max-page-size=16384 -Wl,-z,common-page-size=16384 -L$FAKE_USR/lib -L$TMX_PREFIX/lib"
export EXE_LDFLAGS="-pie $BASE_LDFLAGS"
export SHARED_LDFLAGS="$BASE_LDFLAGS"

export PKG_CONFIG_PATH="$FAKE_USR/lib/pkgconfig:$TMX_PREFIX/lib/pkgconfig:${PKG_CONFIG_PATH:-}"

log "Configurando HDF5 ${HDF5_VERSION}"
cmake "$SRC" \
  -G "Unix Makefiles" \
  -DCMAKE_INSTALL_PREFIX="$APP_PREFIX" \
  -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_SKIP_RPATH=ON \
  -DCMAKE_SKIP_BUILD_RPATH=ON \
  -DCMAKE_BUILD_WITH_INSTALL_RPATH=OFF \
  -DCMAKE_C_COMPILER="$CC" \
  -DCMAKE_CXX_COMPILER="$CXX" \
  -DCMAKE_Fortran_COMPILER="$FC" \
  -DCMAKE_C_FLAGS="$COMMON_CFLAGS $COMMON_CPPFLAGS" \
  -DCMAKE_CXX_FLAGS="$COMMON_CXXFLAGS $COMMON_CPPFLAGS" \
  -DCMAKE_Fortran_FLAGS="$COMMON_FCFLAGS $COMMON_CPPFLAGS" \
  -DCMAKE_EXE_LINKER_FLAGS="$EXE_LDFLAGS" \
  -DCMAKE_SHARED_LINKER_FLAGS="$SHARED_LDFLAGS" \
  -DCMAKE_PREFIX_PATH="$FAKE_USR;$TMX_PREFIX" \
  -DCMAKE_POLICY_VERSION_MINIMUM=3.5 \
  -DCMAKE_POSITION_INDEPENDENT_CODE=ON \
  -DBUILD_SHARED_LIBS=ON \
  -DBUILD_TESTING=OFF \
  -DHDF5_BUILD_EXAMPLES=OFF \
  -DHDF5_BUILD_TOOLS=OFF \
  -DHDF5_BUILD_CPP_LIB=OFF \
  -DHDF5_BUILD_FORTRAN=ON \
  -DHDF5_BUILD_JAVA=OFF \
  -DHDF5_BUILD_HL_LIB=ON \
  -DHDF5_ENABLE_DEPRECATED_SYMBOLS=ON \
  -DHDF5_ENABLE_NONSTANDARD_FEATURES=OFF \
  -DHDF5_ENABLE_NONSTANDARD_FEATURE_FLOAT16=OFF \
  -DHDF5_ENABLE_PARALLEL=OFF \
  -DHDF5_ENABLE_Z_LIB_SUPPORT=ON \
  -DHDF5_ENABLE_SZIP_SUPPORT=OFF \
  -DZLIB_INCLUDE_DIR="$TMX_PREFIX/include" \
  -DZLIB_LIBRARY_RELEASE="$TMX_PREFIX/lib/libz.so" \
  -DZLIB_LIBRARY="$TMX_PREFIX/lib/libz.so"

log "Compilando HDF5 ${HDF5_VERSION}"
cmake --build . --parallel "$JOBS"

log "Instalando HDF5 en fake_root"
DESTDIR="$DESTDIR" cmake --install .

log "Verificando HDF5"
for lib in libhdf5.so libhdf5_hl.so libhdf5_fortran.so libhdf5_hl_fortran.so; do
  need_file "$FAKE_USR/lib/$lib"
done

check_hdf5_1_14
check_elf_16k "$FAKE_USR/lib/libhdf5.so"

readelf -d "$FAKE_USR/lib/libhdf5.so" | grep NEEDED || true
readelf -d "$FAKE_USR/lib/libhdf5.so" | grep -i libz \
  || warn "libz no aparece como dependencia de HDF5; revisa el soporte zlib."

log "HDF5 ${HDF5_VERSION} instalado en $FAKE_USR"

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

# Rama code_aster de METIS, fijada al commit verificado.
METIS_COMMIT="699afe383cc8"
SRC="$HOME/metis-aster"
BUILD="$SRC/build"

need_cmd hg cmake clang make llvm-ar llvm-ranlib readelf

mkdir -p "$FAKE_USR/include" "$FAKE_USR/lib" "$FAKE_USR/bin"

log "Descargando METIS (rama code_aster, commit ${METIS_COMMIT})"
rm -rf "$SRC"
hg clone -b code_aster -u "$METIS_COMMIT" \
  http://hg.code.sf.net/p/prereq/metis "$SRC"

ACTUAL_COMMIT="$(hg -R "$SRC" id -i | sed 's/+$//')"
[ "$ACTUAL_COMMIT" = "$METIS_COMMIT" ] \
  || die "Commit inesperado de METIS: $ACTUAL_COMMIT (esperado $METIS_COMMIT)."

cd "$SRC" || die "No se pudo entrar en $SRC"

log "Parcheando CMakeLists para CMake moderno"
find "$SRC" -maxdepth 3 -name CMakeLists.txt -exec \
  sed -E -i 's/cmake_minimum_required[[:space:]]*(VERSION[[:space:]]*[0-9.]+)/cmake_minimum_required(VERSION 3.10)/g' {} +

grep -R "^cmake_minimum_required" "$SRC" || true

log "Configurando METIS con enteros de 64 bits"
sed -i 's/#define IDXTYPEWIDTH .*/#define IDXTYPEWIDTH 64/g' include/metis.h
sed -i 's/#define REALTYPEWIDTH .*/#define REALTYPEWIDTH 64/g' include/metis.h

# GKlib usa execinfo/backtrace, no disponible de forma util en Bionic.
if [ -f "GKlib/error.c" ]; then
  sed -i 's/HAVE_EXECINFO_H/HAVE_EXECINFO_H_DISABLED/g' GKlib/error.c
fi

mkdir -p "$BUILD"
cd "$BUILD" || die "No se pudo entrar en $BUILD"

export CC="$TMX_PREFIX/bin/clang"
export CXX="$TMX_PREFIX/bin/clang++"
export AR="llvm-ar"
export RANLIB="llvm-ranlib"

export CPPFLAGS="-I$FAKE_USR/include -I$TMX_PREFIX/include"
export CFLAGS="-fPIC -fPIE -O2 -ffile-prefix-map=$DESTDIR= $CPPFLAGS"
export CXXFLAGS="-fPIC -fPIE -O2 -ffile-prefix-map=$DESTDIR= $CPPFLAGS"
export BASE_LDFLAGS="-Wl,-z,max-page-size=16384 -Wl,-z,common-page-size=16384 -L$FAKE_USR/lib -L$TMX_PREFIX/lib"
export EXE_LDFLAGS="-pie $BASE_LDFLAGS"
export SHARED_LDFLAGS="$BASE_LDFLAGS"

log "Configurando METIS"
cmake "$SRC" \
  -DCMAKE_POLICY_VERSION_MINIMUM=3.5 \
  -DCMAKE_INSTALL_PREFIX="$APP_PREFIX" \
  -DCMAKE_INSTALL_LIBDIR=lib \
  -DCMAKE_POSITION_INDEPENDENT_CODE=ON \
  -DSHARED=1 \
  -DCMAKE_C_COMPILER="$CC" \
  -DCMAKE_CXX_COMPILER="$CXX" \
  -DCMAKE_C_FLAGS="$CFLAGS" \
  -DCMAKE_CXX_FLAGS="$CXXFLAGS" \
  -DCMAKE_EXE_LINKER_FLAGS="$EXE_LDFLAGS" \
  -DCMAKE_SHARED_LINKER_FLAGS="$SHARED_LDFLAGS" \
  -DGKLIB_PATH="$SRC/GKlib"

log "Compilando METIS"
cmake --build . --parallel "$JOBS"

log "Instalando METIS en fake_root"
DESTDIR="$DESTDIR" cmake --install .

log "Copiando headers exigidos por Code_Aster y ParMETIS"
cp -rf ../include/*.h "$FAKE_USR/include/"
cp -rf ../GKlib/*.h "$FAKE_USR/include/"

need_file "$FAKE_USR/include/metis.h"
if grep -q "NOT THE ORIGINAL INCLUDE FILE" "$FAKE_USR/include/metis.h"; then
  die "metis.h instalado es el de compatibilidad de Scotch, no el de METIS."
fi
IDXW="$(grep -oE '^#define[[:space:]]+IDXTYPEWIDTH[[:space:]]+[0-9]+' "$FAKE_USR/include/metis.h" | awk '{print $3}' | tail -1 || true)"
[ "$IDXW" = "64" ] || die "metis.h no quedo en IDXTYPEWIDTH=64 (valor: ${IDXW:-desconocido})."

check_elf_16k "$FAKE_USR/lib/libmetis.so"
readelf -d "$FAKE_USR/lib/libmetis.so" | grep NEEDED || true

log "METIS (${METIS_COMMIT}) instalado en $FAKE_USR"

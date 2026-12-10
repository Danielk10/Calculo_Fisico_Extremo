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

# OpenBLAS 0.3.34 es la version estable usada por la cadena. No se clona master.
OPENBLAS_VERSION="0.3.34"
OPENBLAS_COMMIT="e0166008be8e466242aa76b2ff75ce3f0fbf574a"
SRC="$HOME/OpenBLAS-${OPENBLAS_VERSION}"

# OpenBLAS usa pthreads (USE_OPENMP=0). NUM_THREADS es el maximo de hilos
# que puede usar; en ejecucion se controla con OPENBLAS_NUM_THREADS.
OPENBLAS_MAX_THREADS="${OPENBLAS_MAX_THREADS:-$(nproc)}"
# Nunca compilar por debajo de 8 hilos: la app puede ejecutarse en telefonos
# de 8 nucleos aunque el equipo que compila tenga menos. OpenBLAS ajusta el
# numero real de hilos a los nucleos disponibles en tiempo de ejecucion.
if [ "$OPENBLAS_MAX_THREADS" -lt 8 ]; then
  OPENBLAS_MAX_THREADS=8
fi

need_cmd git make clang gfortran llvm-ar llvm-ranlib ld.lld
need_cmd readelf

log "Descargando OpenBLAS ${OPENBLAS_VERSION}"
rm -rf "$SRC"
git clone --branch "v${OPENBLAS_VERSION}" --depth 1 \
  https://github.com/OpenMathLib/OpenBLAS.git "$SRC"
verify_git_commit "$SRC" "$OPENBLAS_COMMIT"

mkdir -p "$FAKE_USR/include" "$FAKE_USR/lib"
cd "$SRC" || die "No se pudo entrar en $SRC"

export CC="$TMX_PREFIX/bin/clang"
export HOSTCC="$TMX_PREFIX/bin/clang"
export FC="$TMX_PREFIX/bin/gfortran"
export AR="llvm-ar"
export RANLIB="llvm-ranlib"
export LD="ld.lld"

export CFLAGS="-fPIC -Oz -ffile-prefix-map=$DESTDIR="
export FFLAGS="-fPIC -Oz"
export LDFLAGS="-Wl,-z,max-page-size=16384 -Wl,-z,common-page-size=16384"

log "Compilando OpenBLAS ${OPENBLAS_VERSION} con LAPACK"
make \
  TARGET=ARMV8 \
  BINARY=64 \
  ONLYCBLAS=0 \
  NOFORTRAN=0 \
  DYNAMIC_ARCH=1 \
  USE_THREAD=1 \
  USE_OPENMP=0 \
  NUM_THREADS="$OPENBLAS_MAX_THREADS" \
  CROSS=1 \
  CC="$CC" \
  HOSTCC="$HOSTCC" \
  FC="$FC" \
  CFLAGS="$CFLAGS" \
  FFLAGS="$FFLAGS" \
  LDFLAGS="$LDFLAGS" \
  AR="$AR" \
  RANLIB="$RANLIB" \
  LD="$LD" \
  -j"$JOBS"

log "Instalando OpenBLAS en fake_root"
make \
  PREFIX="$APP_PREFIX" \
  TARGET=ARMV8 \
  BINARY=64 \
  ONLYCBLAS=0 \
  NOFORTRAN=0 \
  DYNAMIC_ARCH=1 \
  USE_THREAD=1 \
  USE_OPENMP=0 \
  NUM_THREADS="$OPENBLAS_MAX_THREADS" \
  CROSS=1 \
  CC="$CC" \
  HOSTCC="$HOSTCC" \
  FC="$FC" \
  CFLAGS="$CFLAGS" \
  FFLAGS="$FFLAGS" \
  LDFLAGS="$LDFLAGS" \
  AR="$AR" \
  RANLIB="$RANLIB" \
  LD="$LD" \
  install

log "Verificando OpenBLAS"
need_file "$FAKE_USR/lib/libopenblas.so"
need_file "$FAKE_USR/include/cblas.h"
need_file "$FAKE_USR/include/lapacke.h"

readelf -d "$FAKE_USR/lib/libopenblas.so" | grep NEEDED || true
check_elf_16k "$FAKE_USR/lib/libopenblas.so"

log "OpenBLAS ${OPENBLAS_VERSION} instalado en $FAKE_USR"

#!/data/data/com.termux/files/usr/bin/bash
# 01 - OpenBLAS 0.3.34 ILP64 (enteros BLAS/LAPACK de 64 bits).
#
# Resultado en fake_root64:
#   lib/libopenblas64.so, lib/libopenblas64.so.0
#   lib/libopenblas.so -> libopenblas64.so   (para -lopenblas sin parchear)
#   lib/pkgconfig/openblas64.pc, openblas.pc
#   include/openblas_config.h con OPENBLAS_USE64BITINT
#
# No se toca ~/fake_root ni la OpenBLAS LP64 de Termux.

set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# --- Configuracion 64-bit (inline: este script es autosuficiente) ---
export APP_PREFIX="${APP_PREFIX:-/data/data/com.diamon.aster/files/usr}"
export DESTDIR="${DESTDIR:-${DEST_DIR:-$HOME/fake_root64}}"
export FAKE_USR="${FAKE_USR:-$DESTDIR$APP_PREFIX}"
export TMX_PREFIX="${TMX_PREFIX:-/data/data/com.termux/files/usr}"
export DEPS64="${DEPS64:-$HOME/aster-deps64}"
export SRC64="${SRC64:-$DEPS64/src}"
export PKG64="${PKG64:-$DEPS64/pkgconfig}"
export LOGDIR="${LOGDIR:-$DEPS64/logs}"
export BOOST64_DIR="${BOOST64_DIR:-$DEPS64/boost}"
export NUMPY64_TARGET="${NUMPY64_TARGET:-$FAKE_USR/lib/python3.11/site-packages}"
export JOBS="${JOBS:-$(nproc)}"
export KEEP_SRC="${KEEP_SRC:-0}"
export PY311_BIN="${PY311_BIN:-$TMX_PREFIX/bin/python3.11}"
export PY311_PREFIX="${PY311_PREFIX:-$(dirname "$(dirname "$PY311_BIN")")}"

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

canonical_path() {
  local p="$1"
  if command -v realpath >/dev/null 2>&1; then
    realpath -m "$p"
  else
    (cd "$(dirname "$p")" 2>/dev/null && printf '%s/%s\n' "$PWD" "$(basename "$p")") \
      || printf '%s\n' "$p"
  fi
}

# Evita por completo reutilizar o escribir dentro de la build LP64 validada.
guard_lp64_prefix() {
  local dest lp64 target

  dest="$(canonical_path "$DESTDIR")"
  lp64="$(canonical_path "$HOME/fake_root")"

  case "$dest/" in
    "$lp64/"*)
      die "DESTDIR=$DESTDIR apunta a fake_root (LP64). Usa un prefijo nuevo, por defecto $HOME/fake_root64."
      ;;
  esac

  if [ -L "$DESTDIR" ]; then
    target="$(canonical_path "$DESTDIR")"
    case "$target/" in
      "$lp64/"*)
        die "DESTDIR=$DESTDIR es un enlace hacia fake_root. Usa un prefijo real y separado."
        ;;
    esac
  fi

  if [ -e "$FAKE_USR" ] && [ -L "$FAKE_USR" ]; then
    target="$(canonical_path "$FAKE_USR")"
    case "$target/" in
      "$lp64/"*)
        die "FAKE_USR=$FAKE_USR es un enlace hacia fake_root. No se reutiliza la build LP64."
        ;;
    esac
  fi
}

ensure_prefix() {
  mkdir -p \
    "$FAKE_USR/include" \
    "$FAKE_USR/include_seq" \
    "$FAKE_USR/lib" \
    "$FAKE_USR/lib/pkgconfig" \
    "$FAKE_USR/bin" \
    "$DEPS64" "$SRC64" "$PKG64" "$LOGDIR"
}

# Devuelve 1 si no hay espacio suficiente. Los scripts lo llaman con || true
# para avisar sin abortar; el espacio se comprueba antes de cada paso.
check_disk_space() {
  local min_gb="${1:-2}" avail_kb avail_gb
  avail_kb="$(df -Pk "$HOME" | awk 'NR == 2 {print $4}')"
  if [ -z "$avail_kb" ]; then
    warn "No se pudo determinar el espacio libre en $HOME."
    return 0
  fi
  avail_gb=$((avail_kb / 1024 / 1024))
  if [ "$avail_kb" -lt $((min_gb * 1024 * 1024)) ]; then
    warn "Espacio libre: ${avail_gb} GB; la cadena 64-bit recomienda al menos ${min_gb} GB."
    return 1
  fi
  echo "OK: espacio libre ${avail_gb} GB (minimo ${min_gb} GB)."
  return 0
}

verify_git_commit() {
  local repo="$1" expected="$2" actual
  actual="$(git -C "$repo" rev-parse HEAD)"
  [ "$actual" = "$expected" ] \
    || die "Commit inesperado en $repo: $actual (esperado $expected)."
}

check_elf_16k() {
  local file="$1" align count=0

  need_file "$file"
  command -v readelf >/dev/null 2>&1 || die "Falta readelf (binutils)."

  while read -r align; do
    [ -n "$align" ] || continue
    count=$((count + 1))
    if ((align < 16384)); then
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

download_with_retry() {
  local url="$1" out="$2" attempts="${3:-5}" attempt
  need_cmd wget
  rm -f "$out"
  for attempt in $(seq 1 "$attempts"); do
    if wget --tries=1 --timeout=60 -O "$out" "$url"; then
      [ -s "$out" ] && return 0
    fi
    warn "Descarga fallida (intento ${attempt}/${attempts}): $url"
    if [ "$attempt" -lt "$attempts" ]; then
      sleep 30
    fi
  done
  rm -f "$out"
  die "No se pudo descargar $url. Si GitLab devuelve 429, espera y reintenta."
}

# Borra una fuente solo si esta bajo $SRC64. KEEP_SRC=1 la conserva.
cleanup_source() {
  local src="$1" src_canon root_canon
  if [ "${KEEP_SRC:-0}" = "1" ]; then
    log "KEEP_SRC=1: se conserva $src"
    return 0
  fi
  src_canon="$(canonical_path "$src")"
  root_canon="$(canonical_path "$SRC64")"
  case "$src_canon/" in
    "$root_canon/"*) rm -rf "$src" ;;
    *) die "cleanup_source: $src no esta bajo $SRC64; no se borra." ;;
  esac
}

check_python311() {
  need_file "$PY311_BIN"
  "$PY311_BIN" -c 'import sys; raise SystemExit(sys.version_info[:2] != (3, 11))' \
    || die "$PY311_BIN no es Python 3.11."
  echo "OK: Python 3.11 en $PY311_BIN"
}

guard_lp64_prefix
ensure_prefix
check_disk_space 2 || true

OPENBLAS_VERSION="0.3.34"
OPENBLAS_COMMIT="e0166008be8e466242aa76b2ff75ce3f0fbf574a"
SRC="$SRC64/OpenBLAS-${OPENBLAS_VERSION}"
OPENBLAS_MAX_THREADS="${OPENBLAS_MAX_THREADS:-$(nproc)}"
# Nunca compilar por debajo de 8 hilos: la app puede ejecutarse en telefonos
# de 8 nucleos aunque el equipo que compila tenga menos. OpenBLAS ajusta el
# numero real de hilos a los nucleos disponibles en tiempo de ejecucion.
if [ "$OPENBLAS_MAX_THREADS" -lt 8 ]; then
  OPENBLAS_MAX_THREADS=8
fi

need_cmd git make clang gfortran llvm-ar llvm-ranlib ld.lld readelf pkg-config
need_file "$TMX_PREFIX/lib/libpython3.11.so" 2>/dev/null || true

log "OpenBLAS ${OPENBLAS_VERSION} ILP64 -> $FAKE_USR"
rm -rf "$SRC"
git clone --branch "v${OPENBLAS_VERSION}" --depth 1 \
  https://github.com/OpenMathLib/OpenBLAS.git "$SRC"
verify_git_commit "$SRC" "$OPENBLAS_COMMIT"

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

MAKE_OPTS=(
  TARGET=ARMV8
  BINARY=64
  INTERFACE64=1
  LIBNAMESUFFIX=64
  ONLYCBLAS=0
  NOFORTRAN=0
  DYNAMIC_ARCH=1
  USE_THREAD=1
  USE_OPENMP=0
  NUM_THREADS="$OPENBLAS_MAX_THREADS"
  CROSS=1
  CC="$CC"
  HOSTCC="$HOSTCC"
  FC="$FC"
  CFLAGS="$CFLAGS"
  FFLAGS="$FFLAGS"
  LDFLAGS="$LDFLAGS"
  AR="$AR"
  RANLIB="$RANLIB"
  LD="$LD"
)

log "Compilando OpenBLAS ILP64 (INTERFACE64=1, LIBNAMESUFFIX=64, USE_OPENMP=0)"
make "${MAKE_OPTS[@]}" -j"$JOBS"

log "Instalando OpenBLAS ILP64 en fake_root64"
# DESTDIR ya esta exportado; PREFIX es el prefijo Android.
make PREFIX="$APP_PREFIX" "${MAKE_OPTS[@]}" install

LIB64="$FAKE_USR/lib/libopenblas64.so"
need_file "$LIB64"
need_file "$FAKE_USR/lib/libopenblas64.so.0"
need_file "$FAKE_USR/lib/pkgconfig/openblas64.pc"
need_file "$FAKE_USR/include/openblas_config.h"
need_file "$FAKE_USR/include/cblas.h"
need_file "$FAKE_USR/include/lapacke.h"

grep -q '^#define OPENBLAS_USE64BITINT 1$' "$FAKE_USR/include/openblas_config.h" \
  || die "openblas_config.h no define OPENBLAS_USE64BITINT; la BLAS no quedo ILP64."

# Enlaces estables para que Code_Aster/MUMPS usen -lopenblas sin tocar binarios.
ln -sfn "libopenblas64.so" "$FAKE_USR/lib/libopenblas.so"
ln -sfn "libopenblas64.so.0" "$FAKE_USR/lib/libopenblas.so.0"

# El .pc generado por OpenBLAS apunta a $APP_PREFIX, no al DESTDIR. Se corrige
# el texto para que pkg-config encuentre la instalacion dentro de fake_root64.
for pc in openblas64.pc; do
  sed -i \
    -e "s|^libdir=.*|libdir=$FAKE_USR/lib|" \
    -e "s|^includedir=.*|includedir=$FAKE_USR/include|" \
    "$FAKE_USR/lib/pkgconfig/$pc"
done
ln -sfn "openblas64.pc" "$FAKE_USR/lib/pkgconfig/openblas.pc"

# Copia de trabajo para NumPy: openblas.pc debe apuntar a libopenblas64.
mkdir -p "$PKG64"
cp -f "$FAKE_USR/lib/pkgconfig/openblas64.pc" "$PKG64/openblas.pc"
cp -f "$FAKE_USR/lib/pkgconfig/openblas64.pc" "$PKG64/openblas64.pc"

PKG_CONFIG_PATH="$PKG64" pkg-config --exists openblas \
  || die "pkg-config no encuentra openblas.pc en $PKG64."
OPENBLAS_LIBS="$(PKG_CONFIG_PATH="$PKG64" pkg-config --libs openblas)"
case "$OPENBLAS_LIBS" in
  *-lopenblas64*) ;;
  *) die "openblas.pc no apunta a -lopenblas64: $OPENBLAS_LIBS" ;;
esac
echo "OK: pkg-config openblas -> $OPENBLAS_LIBS"

nm -D "$LIB64" | grep -q ' T dgemm_$' \
  || die "libopenblas64.so no exporta dgemm_."
nm -D "$LIB64" | grep -q ' T cblas_dgemm$' \
  || die "libopenblas64.so no exporta cblas_dgemm."
check_elf_16k "$LIB64"
readelf -d "$LIB64" | grep NEEDED || true

cleanup_source "$SRC"

log "OpenBLAS ${OPENBLAS_VERSION} ILP64 instalado y verificado en $FAKE_USR"
echo "Siguiente paso: ./64bit/02_boost.sh"

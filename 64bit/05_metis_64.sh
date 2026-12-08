#!/data/data/com.termux/files/usr/bin/bash
# 05 - METIS (rama code_aster) con IDXTYPEWIDTH=64.
#
# Se recompila desde cero en ~/aster-deps64/src/metis-aster. No se copia
# libmetis.so de fake_root ni de Termux.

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

METIS_COMMIT="699afe383cc8"
SRC="$SRC64/metis-aster"
BUILD="$SRC/build"

need_cmd hg cmake clang make llvm-ar llvm-ranlib readelf

log "METIS (rama code_aster, commit ${METIS_COMMIT}) -> $FAKE_USR"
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

log "Instalando METIS en fake_root64"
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

cleanup_source "$SRC"

log "METIS (${METIS_COMMIT}) 64-bit instalado en $FAKE_USR"
echo "Siguiente paso: ./64bit/06_scotch_64.sh"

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

# Boost 1.92.0: solo Boost.Python, instalado en ~/aster-deps/boost.
cd "$HOME" || die "No se pudo entrar en $HOME."
unset PYTHONPATH

BOOST_VERSION="${BOOST_VERSION:-1.92.0}"
BOOST_BUILD_DIR="$HOME/boost_${BOOST_VERSION//./_}"
BOOST_INSTALL_DIR="${BOOST_INSTALL_DIR:-$HOME/aster-deps/boost}"
BOOST_INCLUDE_DIR="$BOOST_INSTALL_DIR/include"
BOOST_LIB_DIR="$BOOST_INSTALL_DIR/lib"

mkdir -p "$HOME/aster-deps"

# ---------- Detectar Python 3.11 ----------
PY311_BIN=""
for cand in "$TMX_PREFIX/bin/python3.11" "$(command -v python3.11 2>/dev/null || true)"; do
  if [ -n "$cand" ] && [ -x "$cand" ]; then
    PY311_BIN="$cand"
    break
  fi
done
[ -n "$PY311_BIN" ] || die "No se encontró python3.11 en Termux."
PY311_PREFIX="$(dirname "$(dirname "$PY311_BIN")")"
echo "Python seleccionado: $PY311_BIN"

echo "=== Verificando herramientas base ==="
need_cmd wget tar make clang clang++ readelf python3.11
need_file "$TMX_PREFIX/lib/libpython3.11.so"

if [ -f "$BOOST_LIB_DIR/libboost_python311.so" ] \
   && [ -f "$BOOST_LIB_DIR/libboost_graph.so" ] \
   && [ -f "$BOOST_LIB_DIR/libboost_container.so" ] \
   && [ -d "$BOOST_INCLUDE_DIR/boost" ]; then
  echo "=== Boost ya está instalado en $BOOST_INSTALL_DIR; se omite la compilación ==="
else
  echo "=== Descargando Boost $BOOST_VERSION ==="
  rm -rf "$BOOST_BUILD_DIR"
  wget -O "$HOME/boost_${BOOST_VERSION}.tar.gz" \
    "https://archives.boost.io/release/${BOOST_VERSION}/source/boost_${BOOST_VERSION//./_}.tar.gz"
  tar -xzf "$HOME/boost_${BOOST_VERSION}.tar.gz" -C "$HOME"
  rm -f "$HOME/boost_${BOOST_VERSION}.tar.gz"

  # Termux no tiene /usr/bin/env; build.sh de Boost usa ese shebang.
  sed -i '1s|^#!/usr/bin/env sh$|#!/data/data/com.termux/files/usr/bin/bash|' \
    "$BOOST_BUILD_DIR/tools/build/src/engine/build.sh"

  cd "$BOOST_BUILD_DIR" || die "No se pudo entrar en $BOOST_BUILD_DIR."
  # El motor b2 se compila con clang: g++ 16 + LLD falla al enlazar en Termux.
  ./bootstrap.sh --with-toolset=clang --with-python="$PY311_BIN"

  ./b2 --with-python --with-graph --with-container \
    python=3.11 \
    target-os=android \
    toolset=clang \
    variant=release \
    link=shared \
    threading=multi \
    cxxflags="-fPIC -std=c++17 -I$PY311_PREFIX/include/python3.11" \
    linkflags="-L$TMX_PREFIX/lib -lpython3.11" \
    -j"$JOBS" \
    install --prefix="$BOOST_INSTALL_DIR"

  cd "$HOME"
  rm -rf "$BOOST_BUILD_DIR"
fi

echo "=== Verificando instalación de Boost ==="
for lib in libboost_python311.so libboost_graph.so libboost_container.so; do
  need_file "$BOOST_LIB_DIR/$lib"
done
need_file "$BOOST_INCLUDE_DIR/boost/python.hpp"
readelf -d "$BOOST_LIB_DIR/libboost_python311.so" | grep -i soname || true
echo "OK: Boost $BOOST_VERSION instalado en $BOOST_INSTALL_DIR."
echo "Siguiente paso: ./build_numpy_custom.sh"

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

# NumPy 1.26.4 compilado contra Python 3.11 y OpenBLAS.
cd "$HOME" || die "No se pudo entrar en $HOME."
unset PYTHONPATH

NUMPY_VERSION="${NUMPY_VERSION:-1.26.4}"
NUMPY_SRC_DIR="$HOME/numpy-$NUMPY_VERSION"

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
need_cmd git make clang clang++ gfortran cmake ninja pkg-config patchelf readelf find python3.11
need_file "$TMX_PREFIX/lib/libopenblas.so"
need_file "$TMX_PREFIX/include/openblas/cblas.h"

echo "=== Limpiando residuos de NumPy/Cython previos ==="
"$PY311_BIN" -m pip uninstall -y numpy cython 2>&1 || true
find "$PY311_PREFIX/lib/python3.11/site-packages" -maxdepth 1 -iname "numpy*" -exec rm -rf {} + 2>/dev/null || true

"$PY311_BIN" -m ensurepip --upgrade || true
"$PY311_BIN" -m pip install --upgrade pip setuptools wheel packaging
# NumPy 1.26.4 exige meson-python >=0.15,<0.16. No usar la version mas nueva.
"$PY311_BIN" -m pip install "meson-python==0.15.0" "meson>=1.2.0,<1.5.0" ninja

echo "=== Instalando Cython < 3.0 (compatible con numpy/math.pxd de 1.26.4) ==="
"$PY311_BIN" -m pip install "cython<3.0,>=0.29.34"

echo "=== Clonando NumPy $NUMPY_VERSION en $NUMPY_SRC_DIR ==="
rm -rf "$NUMPY_SRC_DIR"
git clone --branch "v$NUMPY_VERSION" --depth 1 https://github.com/numpy/numpy.git "$NUMPY_SRC_DIR"
cd "$NUMPY_SRC_DIR" || die "No se pudo entrar en $NUMPY_SRC_DIR."
git submodule update --init

export CC="$TMX_PREFIX/bin/clang"
export CXX="$TMX_PREFIX/bin/clang++"
export LD_LIBRARY_PATH="$TMX_PREFIX/lib:${LD_LIBRARY_PATH:-}"
export MATHLIB="m"
export CFLAGS="-Wno-implicit-function-declaration -I$TMX_PREFIX/include"
export CXXFLAGS="$CFLAGS"
export LDFLAGS="-L$TMX_PREFIX/lib -lopenblas -lpython3.11"
export NPY_BLAS_ORDER="openblas"
export NPY_LAPACK_ORDER="openblas"
export PKG_CONFIG_PATH="$TMX_PREFIX/lib/pkgconfig:${PKG_CONFIG_PATH:-}"

echo "=== Compilando NumPy desde fuente con OpenBLAS ==="
"$PY311_BIN" -m pip install --no-build-isolation --no-cache-dir -v .

NUMPY_DIR="$PY311_PREFIX/lib/python3.11/site-packages/numpy"
SOFILE="$(find "$NUMPY_DIR" -name '_multiarray_umath*.so' | head -n1)"

if [ -n "$SOFILE" ] && readelf -d "$SOFILE" | grep -i "libpython3.11.so" >/dev/null; then
  echo "OK: libpython3.11.so quedó enlazado nativamente."
else
  echo "ADVERTENCIA: enlace NEEDED no detectado; aplicando patchelf de respaldo..."
  [ -n "$SOFILE" ] || die "No se encontró _multiarray_umath*.so."
  patchelf --add-needed libpython3.11.so "$SOFILE" || true
fi

cd "$HOME"

echo "=== Verificando NumPy ==="
NUMPY_FILE_CHECK="$("$PY311_BIN" -c "import numpy; print(numpy.__file__)" 2>/dev/null || true)"
[ -n "$NUMPY_FILE_CHECK" ] || die "NumPy quedó como namespace package vacío."
"$PY311_BIN" -c "
import numpy
print('NumPy version:', numpy.__version__)
print('NumPy file:', numpy.__file__)
print('NumPy include:', numpy.get_include())
numpy.show_config()
"

rm -rf "$NUMPY_SRC_DIR"
echo "OK: NumPy $NUMPY_VERSION compilado e instalado en $PY311_PREFIX."
echo "Siguiente paso: ./build_hdf5_custom.sh"

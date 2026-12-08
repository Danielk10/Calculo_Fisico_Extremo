#!/data/data/com.termux/files/usr/bin/bash
# 03 - NumPy 1.26.4 ILP64.
#
# Se compila con Meson/meson-python en un venv de herramientas separado y se
# instala con pip --target en:
#   $FAKE_USR/lib/python3.11/site-packages
#
# No se desinstala ni se modifica el NumPy LP64 de Termux. El lanzador y
# profile.sh ponen este directorio primero en PYTHONPATH.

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
check_disk_space 3 || true

NUMPY_VERSION="${NUMPY_VERSION:-1.26.4}"
SRC="$SRC64/numpy-${NUMPY_VERSION}"
VENV="$DEPS64/venv-numpy"
WHEELDIR="$DEPS64/wheels"

need_cmd git clang clang++ gfortran pkg-config readelf find
need_file "$FAKE_USR/lib/libopenblas64.so"
need_file "$FAKE_USR/lib/pkgconfig/openblas64.pc"
need_file "$FAKE_USR/include/openblas_config.h"
check_python311

grep -q '^#define OPENBLAS_USE64BITINT 1$' "$FAKE_USR/include/openblas_config.h" \
  || die "OpenBLAS no es ILP64; ejecuta primero 01_openblas_ilp64.sh."
[ -f "$PKG64/openblas.pc" ] \
  || die "Falta $PKG64/openblas.pc; ejecuta primero 01_openblas_ilp64.sh."

PKG_CONFIG_PATH="$PKG64" pkg-config --exists openblas \
  || die "pkg-config no encuentra openblas.pc en $PKG64."
OPENBLAS_LIBS="$(PKG_CONFIG_PATH="$PKG64" pkg-config --libs openblas)"
case "$OPENBLAS_LIBS" in
  *-lopenblas64*) ;;
  *) die "openblas.pc no apunta a -lopenblas64: $OPENBLAS_LIBS" ;;
esac
echo "OK: NumPy usara $OPENBLAS_LIBS"

log "Preparando venv de compilacion $VENV"
if [ ! -x "$VENV/bin/python" ]; then
  "$PY311_BIN" -m venv "$VENV"
fi
"$VENV/bin/python" -m pip install --upgrade pip setuptools wheel packaging
# NumPy 1.26.4 exige meson-python >=0.15,<0.16 y meson <1.5.
"$VENV/bin/python" -m pip install \
  "meson-python==0.15.0" "meson>=1.2.0,<1.5.0" ninja "cython<3.0,>=0.29.34"

log "Clonando NumPy $NUMPY_VERSION"
rm -rf "$SRC"
git clone --branch "v$NUMPY_VERSION" --depth 1 \
  https://github.com/numpy/numpy.git "$SRC"
cd "$SRC" || die "No se pudo entrar en $SRC"
git submodule update --init

# Limpiar solo la copia ILP64 dentro de fake_root64.
rm -rf \
  "$NUMPY64_TARGET/numpy" \
  "$NUMPY64_TARGET"/numpy-*.dist-info \
  "$NUMPY64_TARGET/numpy.libs"
mkdir -p "$NUMPY64_TARGET" "$WHEELDIR"

export CC="$TMX_PREFIX/bin/clang"
export CXX="$TMX_PREFIX/bin/clang++"
export FC="$TMX_PREFIX/bin/gfortran"
export CFLAGS="-O2 -fPIC -I$FAKE_USR/include -I$TMX_PREFIX/include"
export CXXFLAGS="$CFLAGS"
export LDFLAGS="-L$FAKE_USR/lib -L$TMX_PREFIX/lib"
# Solo nuestro openblas.pc: evita que se cuele el openblas LP64 de Termux o
# un scipy-openblas empaquetado por pip.
export PKG_CONFIG_PATH="$PKG64"
export PKG_CONFIG_LIBDIR="$PKG64"
export NPY_BLAS_ORDER="openblas"
export NPY_LAPACK_ORDER="openblas"

log "Compilando el wheel de NumPy ILP64"
rm -f "$WHEELDIR"/numpy-"$NUMPY_VERSION"-*.whl
"$VENV/bin/python" -m pip wheel \
  --no-build-isolation --no-deps --no-cache-dir \
  -w "$WHEELDIR" . \
  -Csetup-args=-Dblas=openblas \
  -Csetup-args=-Dlapack=openblas \
  -Csetup-args=-Duse-ilp64=true \
  -Csetup-args=-Dallow-noblas=false \
  -Csetup-args=-Dblas-symbol-suffix=

WHEEL="$(find "$WHEELDIR" -maxdepth 1 -name "numpy-${NUMPY_VERSION}-*.whl" | head -n 1)"
[ -n "$WHEEL" ] || die "No se genero el wheel de NumPy en $WHEELDIR."
echo "Wheel: $WHEEL"

log "Instalando NumPy ILP64 en $NUMPY64_TARGET"
"$VENV/bin/python" -m pip install \
  --no-deps --target "$NUMPY64_TARGET" --upgrade "$WHEEL"

log "Verificando NumPy ILP64"
NUMPY_CHECK="$(
  PYTHONPATH="$NUMPY64_TARGET" PYTHONNOUSERSITE=1 "$PY311_BIN" - <<'PY'
import contextlib
import io
import sys
import numpy as np

buf = io.StringIO()
with contextlib.redirect_stdout(buf):
    np.show_config()
cfg = buf.getvalue()

a = np.arange(9.0).reshape(3, 3)
b = np.eye(3)
if not np.allclose(a @ b, a):
    raise SystemExit("np.dot fallo")

print("NUMPY_FILE=" + np.__file__)
print("NUMPY_VERSION=" + np.__version__)
print("NUMPY_HAS_ILP64=" + str("USE_64BITINT=1" in cfg or "openblas64" in cfg).lower())
PY
)" || die "NumPy ILP64 no importa o falla la comprobacion basica."
printf '%s\n' "$NUMPY_CHECK"

case "$NUMPY_CHECK" in
  *"NUMPY_FILE=$NUMPY64_TARGET"*) ;;
  *) die "NumPy no se importo desde $NUMPY64_TARGET." ;;
esac
case "$NUMPY_CHECK" in
  *"NUMPY_VERSION=$NUMPY_VERSION"*) ;;
  *) die "La version de NumPy no es $NUMPY_VERSION." ;;
esac
case "$NUMPY_CHECK" in
  *"NUMPY_HAS_ILP64=true"*) ;;
  *) die "NumPy no reporta USE_64BITINT/openblas64; revisa la BLAS ILP64." ;;
esac

MULTIARRAY="$(find "$NUMPY64_TARGET/numpy" -name '_multiarray_umath*.so' | head -n 1)"
[ -n "$MULTIARRAY" ] || die "No se encontro _multiarray_umath*.so."
if ! readelf -d "$MULTIARRAY" | grep -q 'libopenblas64'; then
  die "NumPy no enlaza libopenblas64: $(readelf -d "$MULTIARRAY" | grep -i openblas || true)"
fi
echo "OK: NumPy enlaza libopenblas64."

# Comprobar que ninguna extension de NumPy quedó enlazada a la OpenBLAS LP64.
while IFS= read -r so; do
  if readelf -d "$so" 2>/dev/null | grep -q 'libopenblas\.so'; then
    die "$so sigue enlazando libopenblas.so (LP64)."
  fi
done < <(find "$NUMPY64_TARGET/numpy" -name '*.so')

cleanup_source "$SRC"

log "NumPy $NUMPY_VERSION ILP64 instalado en $NUMPY64_TARGET"
echo "Siguiente paso: ./64bit/04_hdf5.sh"

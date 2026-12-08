#!/data/data/com.termux/files/usr/bin/bash
# Code_Aster 15.5.0 64-bit (ILP64) paralelo con OpenMPI y MUMPS de 64 bits.
#
# Requisitos de ABI:
#   ASTER_INT_SIZE=8          (-fdefault-integer-8)
#   ASTER_MUMPS_INT_SIZE=8    (MUMPS con MPI e INTSIZE64)
#   ASTER_BLAS_INT_SIZE=8     (OpenBLAS ILP64)
#   ASTER_C_STRING_SIZE=size_t
#
# Requiere en fake_root64:
#   ParMETIS, PT-SCOTCH, ScaLAPACK y MUMPS compilado con MPI e INTSIZE64.
#   La cadena 64-bit secuencial de 64bit/ no incluye esas dependencias MPI:
#   hay que construirlas antes en fake_root64.
# OpenMPI se toma por defecto de fake_root (MPI_PREFIX); su ABI C es comun a
# LP64 e ILP64 y evita duplicar la instalacion. Si se compila OpenMPI dentro
# de fake_root64, basta con definir MPI_PREFIX=$HOME/fake_root64.
#
# No se usa patchelf, RPATH ni RUNPATH. Solo se copian/enlazan bibliotecas y
# se parchean archivos de texto (fuentes, wscript, headers y .pc).

set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# --- Configuracion 64-bit (inline: este script es autosuficiente) ---
export APP_PREFIX="${APP_PREFIX:-/data/data/com.diamon.aster/files/usr}"
export DESTDIR="${DESTDIR:-${DEST_DIR:-$HOME/fake_root64}}"
export FAKE_USR="${FAKE_USR:-$DESTDIR$APP_PREFIX}"
export TMX_PREFIX="${TMX_PREFIX:-/data/data/com.termux/files/usr}"
export MPI_PREFIX="${MPI_PREFIX:-$HOME/fake_root}"
export MPI_USR="${MPI_USR:-$MPI_PREFIX$APP_PREFIX}"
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
check_disk_space 4 || true

save_build_env() {
  local name="${1:-$(basename "$0" .sh)}"
  local outdir="${BUILD_ENV_DIR:-$HOME/aster_build_env}"
  local out="$outdir/${name}.env"

  mkdir -p "$outdir" || return 0
  {
    echo "# Entorno de build: $name"
    echo "# Fecha UTC: $(date -u +%Y-%m-%dT%H:%M:%SZ)"
    echo "# Code_Aster: ${VER:-15.5.0}"
    local v
    for v in APP_PREFIX DESTDIR FAKE_USR TMX_PREFIX JOBS CC CXX FC \
             CFLAGS CXXFLAGS FFLAGS CPPFLAGS LDFLAGS PKG_CONFIG_PATH \
             LD_LIBRARY_PATH PATH ASTER_INT_SIZE ASTER_MUMPS_INT_SIZE \
             ASTER_BLAS_INT_SIZE ASTER_MED_INT_SIZE; do
      if [ -n "${!v:-}" ]; then
        printf 'export %s=%q\n' "$v" "${!v}"
      fi
    done
  } > "$out" 2>/dev/null || return 0
  echo "Entorno de build guardado en $out"
  return 0
}

trap 'save_build_env' EXIT

cd "$HOME" || die "No se pudo entrar en $HOME."
unset ENABLE_MPI

if [ -f "$DEPS64/deps.env" ]; then
  # shellcheck disable=SC1091
  source "$DEPS64/deps.env"
fi

PY311_BIN="${PY311_BIN:-$TMX_PREFIX/bin/python3.11}"
PY311_PREFIX="${PY311_PREFIX:-$(dirname "$(dirname "$PY311_BIN")")}"
BOOST_INSTALL_DIR="${BOOST_INSTALL_DIR:-$BOOST64_DIR}"
BOOST_INCLUDE_DIR="${BOOST_INCLUDE_DIR:-$BOOST_INSTALL_DIR/include}"
BOOST_LIB_DIR="${BOOST_LIB_DIR:-$BOOST_INSTALL_DIR/lib}"
NUMPY_VERSION="${NUMPY_VERSION:-1.26.4}"
NUMPY64_TARGET="${NUMPY64_TARGET:-$FAKE_USR/lib/python3.11/site-packages}"
NUMPY_INCLUDE_DIR="${NUMPY_INCLUDE_DIR:-$(
  PYTHONPATH="$NUMPY64_TARGET" PYTHONNOUSERSITE=1 \
    "$PY311_BIN" -c 'import numpy; print(numpy.get_include())' 2>/dev/null || true
)}"

export DESTDIR="${DEST_DIR:-$DESTDIR}"
export FAKE_USR="$DESTDIR$APP_PREFIX"

# El NumPy ILP64 vive en fake_root64 y debe ir primero en PYTHONPATH.
export PYTHONPATH="$NUMPY64_TARGET${PYTHONPATH:+:$PYTHONPATH}"
export PYTHONNOUSERSITE=1

echo "=== Verificando Python, Boost y NumPy ILP64 ==="
[ -x "$PY311_BIN" ] || die "No se encontro Python 3.11 en $PY311_BIN."
[ -f "$BOOST_LIB_DIR/libboost_python311.so" ] \
  || die "Falta $BOOST_LIB_DIR/libboost_python311.so. Ejecuta 02_boost.sh."
[ -d "$BOOST_INCLUDE_DIR/boost" ] \
  || die "Faltan las cabeceras de Boost en $BOOST_INCLUDE_DIR."
[ -n "$NUMPY_INCLUDE_DIR" ] && [ -d "$NUMPY_INCLUDE_DIR" ] \
  || die "No se encontro NumPy $NUMPY_VERSION ILP64 en $NUMPY64_TARGET."
echo "OK: Python=$PY311_BIN"
echo "OK: Boost=$BOOST_INSTALL_DIR"
echo "OK: NumPy headers=$NUMPY_INCLUDE_DIR"

echo "=== Limpiando unicamente el arbol fuente de Code_Aster ==="
SRC="$SRC64/src-15.5.0"
rm -rf "$SRC"

mkdir -p "$FAKE_USR/include" "$FAKE_USR/lib" "$FAKE_USR/bin" "$FAKE_USR/lib/pkgconfig"

echo "=== Verificando dependencias 64-bit MPI ya compiladas en fake_root64 ==="
for lib in \
  libopenblas64.so \
  libopenblas.so \
  libmetis.so \
  libparmetis.so \
  libscotch.so \
  libptscotch.so \
  libesmumps.so \
  libptesmumps.so \
  libscalapack.so \
  libhdf5_hl_fortran.so \
  libhdf5_fortran.so \
  libmed.so \
  libmedC.so \
  libdmumps.so \
  libmumps_common.so; do
  need_file "$FAKE_USR/lib/$lib"
done
need_file "$MPI_USR/lib/libmpi.so"
need_file "$MPI_USR/bin/mpicc"
need_file "$MPI_USR/bin/mpic++"
need_file "$MPI_USR/bin/mpifort"
need_file "$MPI_USR/include/mpif.h"
need_file "$FAKE_USR/include/openblas_config.h"
grep -q '^#define OPENBLAS_USE64BITINT 1$' "$FAKE_USR/include/openblas_config.h" \
  || die "OpenBLAS no es ILP64."
# MUMPS debe haberse compilado con MPI: libdmumps.so enlaza libmpi.so.
readelf -d "$FAKE_USR/lib/libdmumps.so" | grep -q 'libmpi\.so' \
  || die "libdmumps.so no enlaza libmpi.so: MUMPS no es paralelo. Recompila MUMPS con MPI."
check_hdf5_1_14

export ORIGINAL_PATH="$PATH"

echo "=== Creando wrapper de enlazador robusto (via -B, ignora -fuse-ld) ==="
LD_WRAPPER_DIR="$DEPS64/ld_wrapper"
mkdir -p "$LD_WRAPPER_DIR"
cat > "$LD_WRAPPER_DIR/ld" <<'LDEOF'
#!/data/data/com.termux/files/usr/bin/bash
args=("$@")
if [[ " ${args[*]} " == *" -shared "* ]]; then
  filtered=()
  for a in "${args[@]}"; do
    [[ "$a" == "-pie" ]] && continue
    filtered+=("$a")
  done
  exec -a ld.lld "/data/data/com.termux/files/usr/bin/ld.lld" -L/system/lib64 -z execstack "${filtered[@]}"
else
  exec -a ld.lld "/data/data/com.termux/files/usr/bin/ld.lld" -L/system/lib64 -z execstack "$@"
fi
LDEOF
chmod +x "$LD_WRAPPER_DIR/ld"

echo "=== Verificando herramientas base ==="
need_cmd wget tar make clang gfortran cmake ninja pkg-config
need_cmd grep sed gawk readelf ld find df nproc sha256sum
need_file "$TMX_PREFIX/lib/libandroid-shmem.so"
need_file "$TMX_PREFIX/lib/libandroid-posix-semaphore.so"

echo "=== Habilitando pip para Python 3.11 ==="
"$PY311_BIN" -m ensurepip --upgrade || true
"$PY311_BIN" -m pip install --upgrade pip setuptools wheel packaging

echo "=== Verificando NumPy $NUMPY_VERSION ILP64 ==="
NUMPY_FILE="$(PYTHONPATH="$NUMPY64_TARGET" PYTHONNOUSERSITE=1 \
  "$PY311_BIN" -c "import numpy; print(numpy.__file__)" 2>/dev/null || echo "None")"
if [ "$NUMPY_FILE" = "None" ] || [ -z "$NUMPY_FILE" ]; then
  die "NumPy ILP64 no esta disponible. Ejecuta 03_numpy_ilp64.sh."
fi
case "$NUMPY_FILE" in
  "$NUMPY64_TARGET"/*) ;;
  *) die "NumPy se importo desde $NUMPY_FILE, no desde $NUMPY64_TARGET." ;;
esac
"$PY311_BIN" -c "import numpy; print('NumPy version:', numpy.__version__)"
echo "NumPy cargado desde: $NUMPY_FILE"

export PATH="$MPI_USR/bin:$FAKE_USR/bin:$TMX_PREFIX/bin:$PY311_PREFIX/bin:$ORIGINAL_PATH"
export LD_LIBRARY_PATH="$MPI_USR/lib:$FAKE_USR/lib:$BOOST_LIB_DIR:$TMX_PREFIX/lib:${LD_LIBRARY_PATH:-}"
export PKG_CONFIG_PATH="$MPI_USR/lib/pkgconfig:$FAKE_USR/lib/pkgconfig:$BOOST_LIB_DIR/pkgconfig:$TMX_PREFIX/lib/pkgconfig:${PKG_CONFIG_PATH:-}"

# OpenMPI de fake_root (LP64) para la capa MPI; la parte numerica es ILP64.
export OPAL_DESTDIR="$MPI_PREFIX"
export OPAL_PREFIX="$APP_PREFIX"
export OPAL_INCLUDEDIR="$MPI_USR/include"
export CC="$MPI_USR/bin/mpicc"
export CXX="$MPI_USR/bin/mpic++"
export FC="$MPI_USR/bin/mpifort"
export F77="$MPI_USR/bin/mpifort"
export REAL_FC="$TMX_PREFIX/bin/gfortran"
export PYTHON="$PY311_BIN"

LIBGOMP_A="$("$REAL_FC" -print-file-name=libgomp.a)"
[ -f "$LIBGOMP_A" ] || die "No se encontro libgomp.a. Revisa la instalacion de gfortran."
LIBGOMP_DIR="$(dirname "$LIBGOMP_A")"

PY_INC_FLAGS=""
PY_LD_FLAGS=""
if command -v python3.11-config >/dev/null 2>&1; then
  PY_INC_FLAGS="$(python3.11-config --includes 2>/dev/null || true)"
  PY_LD_FLAGS="$(python3.11-config --ldflags 2>/dev/null || true)"
fi
PY_INC_DIR="$PY311_PREFIX/include/python3.11"

# MUMPS con MPI: el mpif.h de OpenMPI debe ir antes que cualquier stub.
# -DINTSIZE64 hace que MUMPS_INT sea int64_t en las cabeceras C de MUMPS.
export CPPFLAGS="-I$MPI_USR/include -I$FAKE_USR/include -I$TMX_PREFIX/include -I$BOOST_INCLUDE_DIR -I$NUMPY_INCLUDE_DIR -DIDXTYPEWIDTH=64 -DINTSIZE64 -DAdd_ -DH5_USE_110_API -DM_MMAP_THRESHOLD=-1 ${PY_INC_FLAGS} -I$PY_INC_DIR"

export CFLAGS="-fPIC -O2 -B$LD_WRAPPER_DIR -ffile-prefix-map=$DESTDIR= -Wno-error=implicit-function-declaration -Wno-format $CPPFLAGS"
export CXXFLAGS="-std=c++17 -fPIC -O2 -B$LD_WRAPPER_DIR -ffile-prefix-map=$DESTDIR= -Wno-error=implicit-function-declaration -Wno-format $CPPFLAGS"
export FCFLAGS="-fPIC -O2 -B$LD_WRAPPER_DIR -ffile-prefix-map=$DESTDIR= -fdefault-integer-8 -fallow-argument-mismatch -fopenmp -DASTER_HAVE_OPENMP $CPPFLAGS"
export FFLAGS="$FCFLAGS"

export LDFLAGS="-B$LD_WRAPPER_DIR -Wl,-z,max-page-size=16384 -Wl,-z,common-page-size=16384 -L$MPI_USR/lib -L$FAKE_USR/lib -L$BOOST_LIB_DIR -L$TMX_PREFIX/lib -L/system/lib64 -landroid-shmem -landroid-posix-semaphore -lpthread -Wl,--allow-shlib-undefined $PY_LD_FLAGS"
export LINKFLAGS="$LDFLAGS"

# MUMPS mainline compilado con -DINTSIZE64 + -fdefault-integer-8.
# OpenBLAS ILP64 expone blasint de 64 bits.
export ASTER_MUMPS_INT_SIZE=8
export ASTER_BLAS_INT_SIZE=8

VER="15.5.0"
CODEASTER_SHA256="9d4344b0d4711aa1d4570b46f36c12bc5625db2b41f3d632abdcee07601ccd3d"
TAR="$SRC64/codeaster-${VER}.tar.gz"

echo "=== Descargando el archivo ligero del tag $VER ==="
download_with_retry \
  "https://gitlab.com/codeaster/src/-/archive/${VER}/src-${VER}.tar.gz" \
  "$TAR"
echo "${CODEASTER_SHA256}  ${TAR}" | sha256sum -c -
tar -xzf "$TAR" -C "$SRC64"
rm -f "$TAR"

cd "$SRC" || die "No se pudo entrar en $SRC."

echo "=== Creando pkginfo.py manual ==="
mkdir -p code_aster
BUILD_DATE="$(date +%d/%m/%Y)"
cat > code_aster/pkginfo.py <<PYEOF
pkginfo = [(15, 5, 0), 'n/a', 'n/a', '${BUILD_DATE}', 'n/a', 1, ['no source repository']]
PYEOF

if ! command -v ldd >/dev/null 2>&1; then
  cat > "$FAKE_USR/bin/ldd" <<'EOF'
#!/bin/sh
exit 0
EOF
  chmod +x "$FAKE_USR/bin/ldd"
fi

chmod +x waf
for f in waf waf_std waf_variant waf.main; do
  if [ -f "$f" ]; then
    sed -i '1s|^#!/bin/bash|#!/data/data/com.termux/files/usr/bin/bash|' "$f"
  fi
done
if [ -f waf.engine ]; then
  sed -i '1s|^#!/usr/bin/env python3|#!/data/data/com.termux/files/usr/bin/python3.11|' waf.engine
fi
grep -H -m1 '^#!' waf.main waf.engine 2>/dev/null || true

echo "=== Parche global de distutils -> packaging ==="
"$PY311_BIN" - <<'PY'
import os
from pathlib import Path

for root, _, files in os.walk("."):
    for name in files:
        if not (name.endswith(".py") or name == "wscript"):
            continue
        p = Path(root) / name
        try:
            txt = p.read_text()
        except Exception:
            continue
        orig = txt
        txt = txt.replace(
            "from distutils.version import LooseVersion",
            "from packaging.version import Version as LooseVersion"
        )
        txt = txt.replace(
            "from setuptools._distutils.version import LooseVersion",
            "from packaging.version import Version as LooseVersion"
        )
        if txt != orig:
            p.write_text(txt)
PY

echo "=== Parche para Android Bionic: stubs de backtrace ==="
TARGET_C_FILE=$(find . -path "*/bibc/*" -name "*.c" | head -n 1)
if [ -n "$TARGET_C_FILE" ]; then
  echo "Inyectando stubs de backtrace en: $TARGET_C_FILE"
  cat >> "$TARGET_C_FILE" << 'EOF'

/* --- STUBS DE BACKTRACE PARA ANDROID BIONIC (TERMUX) --- */
int backtrace(void **buffer, int size) {
    (void)buffer;
    (void)size;
    return 0;
}
char **backtrace_symbols(void *const *buffer, int size) {
    (void)buffer;
    (void)size;
    return (char**)0;
}
void backtrace_symbols_fd(void *const *buffer, int size, int fd) {
    (void)buffer;
    (void)size;
    (void)fd;
}
EOF
else
  die "No se encontro ningun archivo fuente en bibc para inyectar los stubs."
fi

echo "=== Aplicando bypass de NumPy a waf (ruta real de numpy.get_include()) ==="
export NUMPY_INCLUDE_DIR_ENV="$NUMPY_INCLUDE_DIR"
"$PY311_BIN" - <<'PY'
import os
from pathlib import Path

p_py = Path("waftools/python_cfg.py")
if p_py.exists():
    txt = p_py.read_text()
    orig = txt
    txt = txt.replace("self.check_python_module('numpy')", "pass")
    old_line = 'self.get_python_variables(["numpy.get_include()"], ["NUMPY_INCLUDE"])'
    numpy_inc = os.environ.get("NUMPY_INCLUDE_DIR_ENV", "")
    new_line = f'self.env.NUMPY_INCLUDE = "{numpy_inc}"'
    if old_line in txt:
        txt = txt.replace(old_line, new_line)
    if txt != orig:
        p_py.write_text(txt)
PY

echo "=== Creando configuracion personalizada para waf (MPI + ILP64) ==="
cat > custom_config_alt.py <<PYEOF
# -*- coding: utf-8 -*-
def configure(self):
    self.env.append_value("INCLUDES", ["$MPI_USR/include", "$FAKE_USR/include", "$BOOST_INCLUDE_DIR", "$TMX_PREFIX/include"])
    self.env.append_value("LIBPATH", ["$MPI_USR/lib", "$FAKE_USR/lib", "$BOOST_LIB_DIR", "$TMX_PREFIX/lib", "$LIBGOMP_DIR"])

    self.env.INCLUDES_BOOST = ["$BOOST_INCLUDE_DIR"]
    self.env.LIBPATH_BOOST = ["$BOOST_LIB_DIR"]
    self.env.LIB_BOOST = ["boost_python311"]

    self.env.append_value("LIB_MATH", ["openblas", "scalapack"])

    self.env.INCLUDES_MPI = ["$MPI_USR/include"]
    self.env.LIBPATH_MPI = ["$MPI_USR/lib", "$TMX_PREFIX/lib"]
    self.env.LIB_MPI = ["mpi_usempif08", "mpi_usempi_ignore_tkr", "mpi_mpifh", "mpi"]

    self.env.INCLUDES_SCALAPACK = ["$FAKE_USR/include"]
    self.env.LIBPATH_SCALAPACK = ["$FAKE_USR/lib", "$TMX_PREFIX/lib"]
    self.env.LIB_SCALAPACK = ["scalapack"]

    self.env.INCLUDES_MUMPS = ["$FAKE_USR/include"]
    self.env.LIBPATH_MUMPS = ["$FAKE_USR/lib", "$MPI_USR/lib", "$TMX_PREFIX/lib"]

    self.env.INCLUDES_METIS = ["$FAKE_USR/include"]
    self.env.LIBPATH_METIS = ["$FAKE_USR/lib", "$TMX_PREFIX/lib"]
    self.env.LIB_METIS = ["parmetis", "metis"]

    self.env.INCLUDES_SCOTCH = ["$FAKE_USR/include"]
    self.env.LIBPATH_SCOTCH = ["$FAKE_USR/lib", "$TMX_PREFIX/lib"]
    self.env.LIB_SCOTCH = ["ptesmumps", "ptscotch", "ptscotcherr", "scotch", "scotcherr", "esmumps"]

    self.env.INCLUDES_HDF5 = ["$FAKE_USR/include"]
    self.env.LIBPATH_HDF5 = ["$FAKE_USR/lib", "$TMX_PREFIX/lib"]

    self.env.INCLUDES_MED = ["$FAKE_USR/include"]
    self.env.LIBPATH_MED = ["$FAKE_USR/lib", "$TMX_PREFIX/lib"]

    self.env.INCLUDES = list(dict.fromkeys(self.env.INCLUDES))
    self.env.LIBPATH = list(dict.fromkeys(self.env.LIBPATH))
PYEOF

echo "=== Ajustando PYTHONPATH y mpiexec de catalo/wscript (MPI) ==="
export DESTDIR_ENV="$DESTDIR"
export APP_PREFIX_ENV="$APP_PREFIX"

"$PY311_BIN" - <<'PY'
import os
from pathlib import Path

p_cata = Path("catalo/wscript")
if p_cata.exists():
    txt = p_cata.read_text()
    orig = txt

    destdir = os.environ.get("DESTDIR_ENV", "")
    app_prefix = os.environ.get("APP_PREFIX_ENV", "")
    src_dir = os.getcwd()
    pp1 = f"{destdir}{app_prefix}/lib/python3.11/site-packages"
    pp2 = f"{destdir}{app_prefix}/lib/aster"
    new_env = f'dict(environ, PYTHONPATH="{pp1}:{pp2}:{src_dir}:" + environ.get("PYTHONPATH", ""))'
    txt = txt.replace('env=environ', f'env={new_env}')
    txt = txt.replace('self.env["base_mpiexec"]', '[]')
    txt = txt.replace("self.env['base_mpiexec']", '[]')

    if txt != orig:
        p_cata.write_text(txt)
        print("catalo/wscript parcheado (mpiexec bypass + PYTHONPATH).")
PY

echo "=== Ajustando limite de memoria del catalogo (Android reserva mucho VmSize) ==="
"$PY311_BIN" - <<'PY'
from pathlib import Path

p_cata = Path("catalo/wscript")
txt = p_cata.read_text()
old = 'memlim = 2047 if "32" in platform.architecture()[0] else 4096'
new = 'memlim = 2047 if "32" in platform.architecture()[0] else 32768'
if old in txt:
    txt = txt.replace(old, new)
    p_cata.write_text(txt)
elif new not in txt:
    raise SystemExit("No se pudo parchear el limite de memoria de catalo/wscript")
print("catalo/wscript: limite JEVEUX del catalogo = 32768 MB (64 bits).")
PY

echo "=== Parcheando catalo/wscript para respetar --destdir ==="
"$PY311_BIN" - <<'PY'
from pathlib import Path

p_cata = Path("catalo/wscript")
txt = p_cata.read_text()
repls = [
    ("from waflib import TaskGen, Logs, Utils, Errors, Task, Context",
     "from waflib import TaskGen, Logs, Utils, Errors, Task, Context, Options"),
    ('''    dest = osp.join(install_path, osp.basename(elem1.name))
    shutil.copy(elem1path, dest)''',
     '''    dest = osp.join(install_path, osp.basename(elem1.name))
    # waf install --destdir: the custom copy bypasses waf's install tasks,
    # so prepend the destination root explicitly.
    if getattr(Options.options, "destdir", ""):
        dest = osp.join(Options.options.destdir, dest.lstrip(os.sep))
    destdir = osp.dirname(dest)
    if destdir:
        os.makedirs(destdir, exist_ok=True)
    shutil.copy(elem1path, dest)'''),
]
missing = []
for old, new in repls:
    if old in txt:
        txt = txt.replace(old, new, 1)
    elif new not in txt:
        missing.append(old[:60])
if missing:
    raise SystemExit("No se pudieron aplicar parches destdir en catalo/wscript: %r" % missing)
p_cata.write_text(txt)
print("catalo/wscript: la copia de elem.1 respeta --destdir.")
PY

echo "=== Parcheando aster_core_module.c y aster_module.c para Python 3.11 (PY_SSIZE_T_CLEAN) ==="
"$PY311_BIN" - <<'PY'
from pathlib import Path


def add_py_ssize_clean(path):
    p = Path(path)
    txt = p.read_text()
    old = '#include "Python.h"'
    new = (
        '/* Python >= 3.10 requires PY_SSIZE_T_CLEAN for \'#\' formats. */\n'
        '#define PY_SSIZE_T_CLEAN\n'
        '#include "Python.h"'
    )
    if old in txt:
        txt = txt.replace(old, new, 1)
    elif '#define PY_SSIZE_T_CLEAN\n#include "Python.h"' not in txt:
        raise SystemExit("%s: no se pudo insertar PY_SSIZE_T_CLEAN" % path)
    return p, txt


def replace_all(txt, pairs, path):
    missing = []
    for old, new in pairs:
        if old in txt:
            txt = txt.replace(old, new)
        elif new not in txt:
            missing.append(old)
    if missing:
        raise SystemExit("%s: no se pudieron aplicar: %r" % (path, missing))
    return txt


p_core, txt = add_py_ssize_clean("bibc/supervis/aster_core_module.c")
txt = replace_all(
    txt,
    [
        ('"get_option", "s#", attr, l_attr)',
         '"get_option", "s#", attr, (Py_ssize_t)l_attr)'),
        ('"set_option", "s#l", attr, l_attr,',
         '"set_option", "s#l", attr, (Py_ssize_t)l_attr,'),
        ('args = Py_BuildValue("s#s#OOOi", typmess, ltype, idmess, lidmess, tup_valk,',
         'args = Py_BuildValue("s#s#OOOi", typmess, (Py_ssize_t)ltype, idmess, (Py_ssize_t)lidmess, tup_valk,'),
        ('res = PyObject_CallFunction(func, "s#s#", nomsd, lnom, typsd, ltyp);',
         'res = PyObject_CallFunction(func, "s#s#", nomsd, (Py_ssize_t)lnom, typsd, (Py_ssize_t)ltyp);'),
        ('args = Py_BuildValue("s#s#llld", refer, lref, legend, lleg,',
         'args = Py_BuildValue("s#s#llld", refer, (Py_ssize_t)lref, legend, (Py_ssize_t)lleg,'),
    ],
    "aster_core_module.c",
)
p_core.write_text(txt)

p_mod, txt = add_py_ssize_clean("bibc/supervis/aster_module.c")
pairs = []
for meth in (
    "get_algo",
    "get_info",
    "get_vari",
    "get_variexte",
    "get_type",
    "get_symbol",
    "get_symmetry",
    "get_deformldc",
    "get_reguvisc",
    "discard",
):
    pairs.append(
        ('"%s", "s#", compor, lcompor)' % meth,
         '"%s", "s#", compor, (Py_ssize_t)lcompor)' % meth)
    )
pairs.append(
    ('"query", "s#s#s#",\n                             compor, lcompor, prop, lprop, valeur, lvaleur);',
     '"query", "s#s#s#",\n                             compor, (Py_ssize_t)lcompor, prop, (Py_ssize_t)lprop, valeur, (Py_ssize_t)lvaleur);')
)
txt = replace_all(txt, pairs, "aster_module.c")
p_mod.write_text(txt)
print("aster_core_module.c y aster_module.c: formatos '#' adaptados a Python 3.11.")
PY

echo "=== Parcheando mempid.c (VmRSS/VmHWM en Android) ==="
"$PY311_BIN" - <<'PY'
from pathlib import Path

p_mem = Path("bibc/utilitai/mempid.c")
txt = p_mem.read_text()
old_buf = "static char sbuf[1024];"
new_buf = "static char sbuf[4096];"
old_mem = '''    S=strstr(sbuf,"VmSize:")+8;
    val[0] = (ASTERINTEGER)atoi(S);

    if ( strstr(sbuf,"VmPeak:") != NULL ) {
        S=strstr(sbuf,"VmPeak:")+8;
        val[1] = atoi(S);
    } else {
        val[1] = -1;
    }'''
new_mem = '''#if defined(__ANDROID__)
    /* Android reserves a huge virtual address space: VmSize can exceed 10 GB
       even for a small process. Use the resident set size, which reflects the
       memory actually used, so that the JEVEUX limit remains meaningful. */
    S = strstr(sbuf, "VmRSS:");
    val[0] = S ? (ASTERINTEGER)atoi(S + 6) : 0;
    S = strstr(sbuf, "VmHWM:");
    val[1] = S ? (ASTERINTEGER)atoi(S + 6) : -1;
#else
    S=strstr(sbuf,"VmSize:")+8;
    val[0] = (ASTERINTEGER)atoi(S);

    if ( strstr(sbuf,"VmPeak:") != NULL ) {
        S=strstr(sbuf,"VmPeak:")+8;
        val[1] = atoi(S);
    } else {
        val[1] = -1;
    }
#endif'''
missing = []
for old, new in ((old_buf, new_buf), (old_mem, new_mem)):
    if old in txt:
        txt = txt.replace(old, new, 1)
    elif new not in txt:
        missing.append(old[:40])
if missing:
    raise SystemExit("No se pudieron aplicar parches en mempid.c: %r" % missing)
p_mem.write_text(txt)
print("mempid.c: en Android usa VmRSS/VmHWM en lugar de VmSize/VmPeak.")
PY

echo "=== Parcheando bibfor/wscript (longitud oculta de cadenas = size_t) ==="
"$PY311_BIN" - <<'PY'
from pathlib import Path

p_wsc = Path("bibfor/wscript")
txt = p_wsc.read_text()
old = '''    if self.env.FC_NAME == 'IFORT':
        typ = "size_t"
    else:
        typ = "unsigned int"
    # because win64
    if self.is_defined('ASTER_HAVE_LONG_LONG'):
        typ = "size_t"'''
new = '''    if self.env.FC_NAME == 'IFORT':
        typ = "size_t"
    else:
        typ = "unsigned int"
    # gfortran uses the default integer kind for the hidden string length
    # arguments: with -fdefault-integer-8 they are 8 bytes wide.
    if str(self.env['ASTER_INT_SIZE']) == '8':
        typ = "size_t"
    # because win64
    if self.is_defined('ASTER_HAVE_LONG_LONG'):
        typ = "size_t"'''
if old in txt:
    txt = txt.replace(old, new)
    p_wsc.write_text(txt)
elif new not in txt:
    raise SystemExit("No se pudo parchear bibfor/wscript")
print("bibfor/wscript: ASTER_C_STRING_SIZE = size_t con enteros de 8 bytes.")
PY

echo "=== Parcheando alias obsoletos de NumPy 1.26 ==="
"$PY311_BIN" - <<'PY'
from pathlib import Path

p_sc = Path("code_aster/Cata/Language/SyntaxChecker.py")
txt = p_sc.read_text()
repls = [
    ("'I' : [int, numpy.int, numpy.int32, numpy.int64],",
     "'I' : [int, numpy.int32, numpy.int64],"),
    ("convTypes['R'] = [float, numpy.float, numpy.float32, numpy.float64] \\",
     "convTypes['R'] = [float, numpy.float32, numpy.float64] \\"),
    ("convTypes['C'] = [complex, numpy.complex, numpy.complex64,",
     "convTypes['C'] = [complex, numpy.complex64,"),
]
missing = []
for old, new in repls:
    if old in txt:
        txt = txt.replace(old, new, 1)
    elif new not in txt:
        missing.append(old)
if missing:
    raise SystemExit("No se pudieron aplicar parches en SyntaxChecker.py: %r" % missing)
p_sc.write_text(txt)

p_bu = Path("code_aster/Utilities/base_utils.py")
txt = p_bu.read_text()
old = "return isinstance(obj, (float, Decimal, numpy.float))"
new = "return isinstance(obj, (float, Decimal))"
if old in txt:
    txt = txt.replace(old, new, 1)
elif new not in txt:
    raise SystemExit("No se pudo parchear base_utils.py")
p_bu.write_text(txt)
print("code_aster: alias numpy.int/float/complex adaptados a NumPy 1.26.")
PY

export PATH="$FAKE_USR/bin:$TMX_PREFIX/bin:$ORIGINAL_PATH"
export ASTER_TMPDIR="$TMX_PREFIX/tmp"
mkdir -p "$ASTER_TMPDIR"
export CONFIG_PARAMETERS_python="python3.11"
export CONFIG_PARAMETERS_python_interactive="python3.11"

echo "=== Configurando Code_Aster 64-bit paralelo (MPI + ILP64) ==="
./waf configure \
  --prefix="$APP_PREFIX" \
  --install-tests \
  --without-hg \
  --disable-openmp \
  --enable-mpi \
  --enable-metis \
  --enable-parmetis \
  --enable-scotch \
  --use-config="custom_config_alt" \
  --python="$PY311_BIN" \
  --boost-includes="$BOOST_INCLUDE_DIR" \
  --boost-libs="$BOOST_LIB_DIR" \
  --maths-libs="openblas scalapack" \
  --enable-mumps \
  --mumps-libs="dmumps zmumps smumps cmumps mumps_common pord" \
  --metis-libs="parmetis metis" \
  --parmetis-libs="parmetis" \
  --scotch-libs="ptesmumps ptscotch ptscotcherr scotch scotcherr esmumps" \
  --hdf5-libs="hdf5_hl_fortran hdf5_fortran hdf5_hl hdf5" \
  --med-libs="med medC"

echo "=== Verificando configuracion generada ==="
ASTERC_H="build/release/asterc_config.h"
ASTERF_H="build/release/asterf_config.h"
[ -f "$ASTERC_H" ] && [ -f "$ASTERF_H" ] \
  || die "No se generaron las cabeceras de configuracion de Code_Aster."

# Si waf ignora ASTER_MUMPS_INT_SIZE/ASTER_BLAS_INT_SIZE, se corrige el texto
# generado. Las bibliotecas enlazadas ya son ILP64/INTSIZE64; el macro debe
# coincidir con ellas para que las estructuras C no queden truncadas.
fix_int_macro() {
  local header="$1" macro="$2" expected="$3"
  if grep -q "^#define $macro $expected$" "$header"; then
    return 0
  fi
  if grep -q "^#define $macro " "$header"; then
    warn "$header: $macro no es $expected; se corrige (bibliotecas de 64 bits)."
    sed -i -E "s|^#define $macro .*|#define $macro $expected|" "$header"
  else
    die "No existe $macro en $header."
  fi
}
for header in "$ASTERC_H" "$ASTERF_H"; do
  fix_int_macro "$header" ASTER_MUMPS_INT_SIZE 8
  fix_int_macro "$header" ASTER_BLAS_INT_SIZE 8
done

grep -q '^#define ASTER_INT_SIZE 8$' "$ASTERC_H" \
  || die "ASTER_INT_SIZE != 8. Revisa -fdefault-integer-8 en FCFLAGS."
grep -q '^#define ASTER_C_FORTRAN_INT long$' "$ASTERC_H" \
  || die "ASTER_C_FORTRAN_INT != long. Revisa -fdefault-integer-8 en FCFLAGS."
grep -q '^#define ASTER_C_STRING_SIZE size_t$' "$ASTERC_H" \
  || die "ASTER_C_STRING_SIZE != size_t. Las longitudes de cadena C/Fortran no coinciden."
grep -q '^#define ASTER_HAVE_MUMPS 1$' "$ASTERC_H" \
  || die "MUMPS no quedo habilitado. Revisa mpif.h de OpenMPI y las librerias MUMPS."
grep -q '^#define ASTER_MUMPS_INT_SIZE 8$' "$ASTERC_H" \
  || die "ASTER_MUMPS_INT_SIZE != 8 en asterc_config.h."
grep -q '^#define ASTER_MUMPS_INT_SIZE 8$' "$ASTERF_H" \
  || die "ASTER_MUMPS_INT_SIZE != 8 en asterf_config.h."
grep -q '^#define ASTER_BLAS_INT_SIZE 8$' "$ASTERC_H" \
  || die "ASTER_BLAS_INT_SIZE != 8 en asterc_config.h."
grep -q '^#define ASTER_BLAS_INT_SIZE 8$' "$ASTERF_H" \
  || die "ASTER_BLAS_INT_SIZE != 8 en asterf_config.h."
grep -q '^#define ASTER_HAVE_MPI 1$' "$ASTERC_H" \
  || die "MPI no quedo habilitado en asterc_config.h."
echo "OK: ASTER_INT_SIZE=8, MUMPS=ON (int64), BLAS=int64, MPI=ON"

echo "=== Compilando Code_Aster ==="
./waf build -j"$JOBS"

echo "=== Relinkando libbibfor.so con gfortran: libgfortran completa + libgomp ==="
GFORTRAN_A="$("$FC" -print-file-name=libgfortran.a)"
[ -f "$GFORTRAN_A" ] || die "No se encontro libgfortran.a"
COMBINED_GF="$PWD/build/release/libgfortran_all.o"
ld -r --whole-archive "$GFORTRAN_A" --no-whole-archive -o "$COMBINED_GF"
BIBFOR_SO="$PWD/build/release/bibfor/libbibfor.so"
[ -f "$BIBFOR_SO" ] || die "No se genero libbibfor.so"
RELINK_LOG="$PWD/build/release/relink_bibfor.log"
mv "$BIBFOR_SO" "$BIBFOR_SO.waf"
./waf build -v -j"$JOBS" > "$RELINK_LOG" 2>&1
"$PY311_BIN" - "$RELINK_LOG" "$COMBINED_GF" "$PWD/build/release" "$LIBGOMP_DIR" <<'PY'
import ast
import os
import subprocess
import sys

log, combined, workdir, libgomp_dir = sys.argv[1:5]
line = None
with open(log, errors="replace") as fobj:
    for entry in fobj:
        if "runner [" in entry and "libbibfor.so" in entry:
            line = entry.strip()
if not line:
    sys.exit("No se encontro la linea de enlace de libbibfor.so")
prefix = line.split("runner ", 1)[0] + "runner "
args = ast.literal_eval(line[len(prefix):])
if "gfortran" not in os.path.basename(args[0]):
    sys.exit(f"El enlace de libbibfor.so usa {args[0]}; se esperaba gfortran.")
if "-fopenmp" not in args:
    args.insert(1, "-fopenmp")
if libgomp_dir and not any(arg.startswith("-L" + libgomp_dir) for arg in args):
    args.insert(1, "-L" + libgomp_dir)
idx = next((i + 1 for i, arg in enumerate(args) if arg.endswith(".o")), len(args))
args.insert(idx, combined)
subprocess.run(args, cwd=workdir, check=True)
PY
rm -f "$BIBFOR_SO.waf" "$COMBINED_GF" "$RELINK_LOG"
for sym in _gfortran_st_open _gfortran_st_inquire _gfortran_st_close; do
  nm -D "$BIBFOR_SO" | grep " T $sym$" >/dev/null \
    || die "Falta $sym en libbibfor.so tras el relink."
done
if nm -D "$BIBFOR_SO" | grep ' U _gfortran_' >/dev/null; then
  die "libbibfor.so conserva simbolos _gfortran_ indefinidos."
fi
echo "OK: libbibfor.so incluye libgfortran completa."

echo "=== Verificando runtime OpenMP dentro de libbibfor.so ==="
nm -D "$BIBFOR_SO" | grep " T GOMP_parallel$" >/dev/null \
  || die "libbibfor.so no contiene GOMP_parallel; el enlace OpenMP no uso gfortran/libgomp."
if readelf -d "$BIBFOR_SO" | grep -qi "libomp"; then
  die "libbibfor.so depende de libomp; no debe mezclarse con libgomp."
fi
echo "OK: libbibfor.so contiene GOMP_parallel y no depende de libomp."

echo "=== Aplicando FIX FINAL DE LIBRERIAS PARA INSTALL ==="
export LD_LIBRARY_PATH="$FAKE_USR/lib/aster:$FAKE_USR/lib:$BOOST_LIB_DIR:$TMX_PREFIX/lib"
export PYTHONPATH="$NUMPY64_TARGET:$FAKE_USR/lib/aster:$FAKE_USR/lib/python3.11/site-packages:$TMX_PREFIX/lib/python3.11/site-packages"
export PATH="$FAKE_USR/bin:$TMX_PREFIX/bin:$PATH"

echo "=== Instalando Code_Aster en fake_root64 ==="
./waf install --destdir="$DESTDIR"

echo "=== Verificando simbolos de ordenacion de MUMPS ==="
MUMPS_COMMON="$FAKE_USR/lib/libmumps_common.so"
need_file "$MUMPS_COMMON"
for sym in mumps_metis_kway_64_ mumps_scotch_64_ mumps_pordf_; do
  nm -D "$MUMPS_COMMON" | grep " T $sym" >/dev/null \
    || die "Falta $sym en libmumps_common.so. Recompila MUMPS con ORDERINGSC."
done
echo "OK: wrappers METIS/SCOTCH/PORD de MUMPS presentes."

echo "=== Ajustando shebangs de run_aster/run_ctest para Android ==="
for f in "$FAKE_USR/bin/run_aster" "$FAKE_USR/bin/run_ctest"; do
  if [ -f "$f" ] && [ "$(head -1 "$f")" = '#!/bin/bash' ]; then
    sed -i '1s|^#!/bin/bash|#!/data/data/com.termux/files/usr/bin/bash|' "$f"
    echo "OK: shebang corregido en $f."
  fi
done

echo "=== Ajustando run_aster/run_ctest para usar Python 3.11 ==="
"$PY311_BIN" - "$FAKE_USR/bin/run_aster" "$FAKE_USR/bin/run_ctest" <<'PY'
from pathlib import Path
import sys

SELECTOR = '''ASTER_PYTHON=""
for _cand in "${prefix}/bin/python3.11" python3.11 "${prefix}/bin/python3" python3; do
    if command -v "$_cand" >/dev/null 2>&1 \\
       && "$_cand" -c 'import sys; raise SystemExit(sys.version_info[:2] != (3, 11))' 2>/dev/null; then
        ASTER_PYTHON="$_cand"
        break
    fi
done
if [ -z "$ASTER_PYTHON" ]; then
    echo "ERROR: se requiere Python 3.11 para ejecutar Code_Aster." >&2
    exit 1
fi
exec "$ASTER_PYTHON" -m run_aster.MODULE "${@}"'''

for name in sys.argv[1:]:
    path = Path(name)
    if not path.is_file():
        print(f"AVISO: no existe {path}")
        continue
    text = path.read_text()
    if "ASTER_PYTHON" in text:
        print(f"OK: {path} ya usa Python 3.11")
        continue
    module = "run_ctest_main" if path.name == "run_ctest" else "run_aster_main"
    old = f'python3 -m run_aster.{module} "${{@}}"\nexit ${{?}}'
    if old not in text:
        raise SystemExit(f"No se encontro el lanzador python3 en {path}")
    text = text.replace(old, SELECTOR.replace("MODULE", module), 1)
    path.write_text(text)
    print(f"OK: {path} usa Python 3.11")
PY

echo "=== Haciendo profile.sh relocalizable e incluyendo lib/ y NumPy ILP64 ==="
PROFILE_SH="$FAKE_USR/share/aster/profile.sh"
if [ -f "$PROFILE_SH" ]; then
  "$PY311_BIN" - "$PROFILE_SH" "$APP_PREFIX" <<'PY'
from pathlib import Path
import sys

path = Path(sys.argv[1])
prefix = sys.argv[2]
text = path.read_text()
if "ASTER_PROFILE_PREFIX" not in text:
    anchor = 'if [ ! -z "${ASTER_PROFILE_LOADED}" ]; then\n    return\nfi\n'
    if anchor not in text:
        raise SystemExit("No se encontro la guarda de profile.sh")
    text = text.replace(
        anchor,
        anchor
        + '\n# Prefijo deducido de la ubicacion de este archivo (../.. desde share/aster).\n'
          'ASTER_PROFILE_PREFIX=$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")/../.." && pwd)\n',
        1,
    )
    text = text.replace("=" + prefix + "/", "=${ASTER_PROFILE_PREFIX}/")
    text = text.replace(":" + prefix + "/", ":${ASTER_PROFILE_PREFIX}/")

old_ld = "LD_LIBRARY_PATH=${ASTER_PROFILE_PREFIX}/lib/aster:"
if old_ld in text:
    text = text.replace(
        old_ld,
        "LD_LIBRARY_PATH=${ASTER_PROFILE_PREFIX}/lib:${ASTER_PROFILE_PREFIX}/lib/aster:",
        1,
    )

old_py = "PYTHONPATH=${ASTER_PROFILE_PREFIX}/lib/aster:${PYTHONPATH}:."
new_py = "PYTHONPATH=${ASTER_PROFILE_PREFIX}/lib/python3.11/site-packages:${ASTER_PROFILE_PREFIX}/lib/aster:${PYTHONPATH}:."
if old_py in text:
    text = text.replace(old_py, new_py, 1)
elif "lib/python3.11/site-packages" not in text:
    print("AVISO: no se pudo insertar lib/python3.11/site-packages en profile.sh")

path.write_text(text)
print("OK: profile.sh relocalizable, lib/ y NumPy ILP64 en PYTHONPATH.")
PY
fi

echo "=== Copiando Boost.Python a fake_root64 para que profile.sh lo encuentre ==="
for lib in libboost_python311.so libboost_graph.so libboost_container.so; do
  need_file "$BOOST_LIB_DIR/$lib"
  cp -f "$BOOST_LIB_DIR/$lib" "$FAKE_USR/lib/"
done

echo "=== Instalando lanzador run_aster64 ==="
cp -f "$HERE/run_aster64.sh" "$FAKE_USR/bin/run_aster64"
chmod 755 "$FAKE_USR/bin/run_aster64"

echo "=== Verificando bibliotecas principales de Code_Aster ==="
ASTER_LIB="$(find "$FAKE_USR/lib" -maxdepth 2 -name 'libaster*.so' | head -n 1)"
[ -n "$ASTER_LIB" ] || die "No se encontro libaster*.so despues de waf install."
for lib in "$ASTER_LIB" \
           "$FAKE_USR/lib/aster/libbibfor.so" \
           "$FAKE_USR/lib/aster/libbibcxx.so" \
           "$FAKE_USR/lib/aster/libbibc.so"; do
  check_elf_16k "$lib"
done

echo "=== Verificando OpenMP en la instalacion ==="
INST_BIBFOR="$FAKE_USR/lib/aster/libbibfor.so"
need_file "$INST_BIBFOR"
nm -D "$INST_BIBFOR" | grep " T GOMP_parallel$" >/dev/null \
  || die "La libbibfor.so instalada no contiene GOMP_parallel."
if readelf -d "$FAKE_USR/lib/aster/libaster.so" | grep -qi "libomp"; then
  die "libaster.so depende de libomp; se esperaba solo libgomp."
fi
echo "OK: OpenMP Fortran con libgomp; libomp ausente."

if readelf -d "$FAKE_USR/lib/libmumps_common.so" | grep -q 'libopenblas64'; then
  echo "OK: MUMPS enlaza libopenblas64."
else
  warn "libmumps_common.so no muestra libopenblas64 en NEEDED."
fi

cleanup_source "$SRC"

echo
echo "=== Code_Aster $VER 64-bit instalado correctamente ==="
echo "Ejecuta con: $FAKE_USR/bin/run_aster64 ..."
echo "Verifica con: ./64bit/verify_64bit.sh"

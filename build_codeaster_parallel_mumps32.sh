#!/data/data/com.termux/files/usr/bin/bash
set -euo pipefail

# ---------- Configuracion autocontenida (MPI / paralela) ----------
# Este script se ejecuta despues de la cadena secuencial y de las herramientas
# MPI opcionales. No depende de otros scripts y nunca escribe en fake_root64.
#
# Requiere en fake_root:
#   OpenMPI (mpicc/mpic++/mpifort), ParMETIS, PT-SCOTCH y ScaLAPACK.
# Requiere de la cadena secuencial:
#   OpenBLAS, METIS, SCOTCH/ESMUMPS, MUMPS, HDF5, MED, Boost y NumPy.
#
# Nota: MUMPS se compila secuencialmente en esta cadena. Code_Aster puede usar
# MPI para su propio paralelismo, pero el solver MUMPS no sera paralelo salvo
# que se recompile MUMPS con MPI.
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

case "$DESTDIR" in
  *fake_root64*)
    die "DESTDIR=$DESTDIR es la cadena ILP64. Este script es para fake_root (LP64)."
    ;;
esac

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

cd "$HOME" || exit 1

# La variante paralela activa MPI en waf configure.

# ---------- Rutas de Python, Boost y NumPy ----------
# Si existe el manifiesto antiguo se reutiliza, pero NO es obligatorio.
if [ -f "$HOME/aster-deps/deps.env" ]; then
  # shellcheck disable=SC1091
  source "$HOME/aster-deps/deps.env"
fi

PY311_BIN="${PY311_BIN:-$TMX_PREFIX/bin/python3.11}"
PY311_PREFIX="${PY311_PREFIX:-$(dirname "$(dirname "$PY311_BIN")")}"
BOOST_INSTALL_DIR="${BOOST_INSTALL_DIR:-$HOME/aster-deps/boost}"
BOOST_INCLUDE_DIR="${BOOST_INCLUDE_DIR:-$BOOST_INSTALL_DIR/include}"
BOOST_LIB_DIR="${BOOST_LIB_DIR:-$BOOST_INSTALL_DIR/lib}"
NUMPY_VERSION="${NUMPY_VERSION:-1.26.4}"
NUMPY_INCLUDE_DIR="${NUMPY_INCLUDE_DIR:-$("$PY311_BIN" -c 'import numpy; print(numpy.get_include())' 2>/dev/null || true)}"

export FAKE_USR="$DESTDIR$APP_PREFIX"

# ---------- CRÍTICO: limpiar PYTHONPATH residual de sesiones/intentos anteriores ----------
unset PYTHONPATH

echo "=== Verificando Python, Boost y NumPy ==="
[ -x "$PY311_BIN" ] || die "No se encontró Python 3.11 en $PY311_BIN. Instala Python 3.11 antes de continuar."
[ -f "$BOOST_LIB_DIR/libboost_python311.so" ] \
  || die "Falta $BOOST_LIB_DIR/libboost_python311.so. Ejecuta build_boost_custom.sh."
[ -d "$BOOST_INCLUDE_DIR/boost" ] \
  || die "Faltan las cabeceras de Boost en $BOOST_INCLUDE_DIR. Ejecuta build_boost_custom.sh."
[ -n "$NUMPY_INCLUDE_DIR" ] && [ -d "$NUMPY_INCLUDE_DIR" ] \
  || die "No se encontró NumPy $NUMPY_VERSION. Ejecuta build_numpy_custom.sh."
echo "OK: Python=$PY311_BIN"
echo "OK: Boost=$BOOST_INSTALL_DIR"
echo "OK: NumPy headers=$NUMPY_INCLUDE_DIR"

# ---------- NO borrar fake_root: ahí viven MUMPS/METIS/SCOTCH/HDF5/MED ya compilados ----------
# ---------- Solo se limpia el árbol fuente de Code_Aster, nunca las dependencias en fake_root ----------
echo "=== Limpiando únicamente el árbol fuente de Code_Aster (src-15.5.0) ==="
rm -rf "$HOME/src-15.5.0"

mkdir -p "$FAKE_USR/include" "$FAKE_USR/include_seq" "$FAKE_USR/lib" "$FAKE_USR/bin" "$FAKE_USR/lib/pkgconfig"

echo "=== Verificando dependencias numericas ya compiladas en fake_root ==="
for lib in \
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
  libmumps_common.so \
  libmpi.so; do
  need_file "$FAKE_USR/lib/$lib"
done
need_file "$FAKE_USR/bin/mpicc"
need_file "$FAKE_USR/bin/mpic++"
need_file "$FAKE_USR/bin/mpifort"
check_hdf5_1_14

# Aviso honesto: la cadena secuencial compila MUMPS sin MPI. Code_Aster puede
# usar MPI para su ensamblaje, pero el solver MUMPS no se paralelizara.
if ! nm -D "$FAKE_USR/lib/libdmumps.so" 2>/dev/null | grep -E 'MPI_|mpi_' >/dev/null; then
  warn "MUMPS no muestra simbolos MPI; el solver MUMPS sera secuencial."
  warn "Para MUMPS paralelo hay que recompilarlo con OpenMPI/ScaLAPACK y MPI=ON."
fi

export ORIGINAL_PATH="$PATH"

echo "=== Creando wrapper de enlazador robusto (via -B, ignora -fuse-ld) ==="
LD_WRAPPER_DIR="$HOME/ld_wrapper"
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
echo "Wrapper creado en: $LD_WRAPPER_DIR/ld"

echo "=== Verificando herramientas base ==="
# No se ejecuta "pkg update" ni se instala gcc-default-14:
# eso podría cambiar GCC 16 por una versión anterior.
need_cmd wget tar make clang gfortran cmake ninja pkg-config
# "binutils", "coreutils" y "findutils" son paquetes, no comandos:
# se comprueban los comandos que realmente se usan.
need_cmd grep sed gawk readelf ld find df nproc sha256sum
need_file "$TMX_PREFIX/lib/libandroid-shmem.so"
need_file "$TMX_PREFIX/lib/libandroid-posix-semaphore.so"

echo "=== Python 3.11: $PY311_BIN ==="

echo "=== Habilitando pip para Python 3.11 ==="
"$PY311_BIN" -m ensurepip --upgrade || true

echo "=== Instalando dependencias Python para Code_Aster ==="
"$PY311_BIN" -m pip install --upgrade pip setuptools wheel packaging
"$PY311_BIN" -m pip install meson meson-python ninja

echo "=== Verificando Numpy $NUMPY_VERSION (ya compilado desde fuente, con OpenBLAS) ==="
NUMPY_FILE="$("$PY311_BIN" -c "import numpy; print(numpy.__file__)" 2>/dev/null || echo "None")"
if [ "$NUMPY_FILE" = "None" ] || [ -z "$NUMPY_FILE" ]; then
  echo "ERROR CRITICO: Numpy no está disponible o es un namespace package vacío."
  echo "Corre primero build_numpy_custom.sh (con PYTHONPATH limpio) antes de continuar."
  exit 1
fi
"$PY311_BIN" -c "import numpy; print('Numpy version:', numpy.__version__)"
echo "Numpy cargó correctamente desde: $NUMPY_FILE"

export PATH="$FAKE_USR/bin:$TMX_PREFIX/bin:$PY311_PREFIX/bin:$ORIGINAL_PATH"
export LD_LIBRARY_PATH="$FAKE_USR/lib:$BOOST_LIB_DIR:$TMX_PREFIX/lib:${LD_LIBRARY_PATH:-}"
export PKG_CONFIG_PATH="$FAKE_USR/lib/pkgconfig:$BOOST_LIB_DIR/pkgconfig:$TMX_PREFIX/lib/pkgconfig:${PKG_CONFIG_PATH:-}"

# --- Compiladores MPI de fake_root ---
export OPAL_DESTDIR="$DESTDIR"
export OPAL_PREFIX="$APP_PREFIX"
export OPAL_INCLUDEDIR="$FAKE_USR/include"
export CC="$FAKE_USR/bin/mpicc"
export CXX="$FAKE_USR/bin/mpic++"
export FC="$FAKE_USR/bin/mpifort"
export F77="$FAKE_USR/bin/mpifort"
export PYTHON="$PY311_BIN"

# OpenMPI en Android no debe intentar afinidad de hwloc ni interfaces de red
# distintas de loopback durante la compilacion/pruebas.
export OMPI_MCA_rmaps_base_oversubscribe=1
export OMPI_MCA_hwloc_base_binding_policy=none
export OMPI_MCA_btl_tcp_if_include="lo"
export OMPI_MCA_oob_tcp_if_include="lo"
export PRTE_MCA_oob_tcp_if_include="lo"

PY_INC_FLAGS=""
PY_LD_FLAGS=""

if command -v python3.11-config >/dev/null 2>&1; then
PY_INC_FLAGS="$(python3.11-config --includes 2>/dev/null || true)"
PY_LD_FLAGS="$(python3.11-config --ldflags 2>/dev/null || true)"
fi

PY_INC_DIR="$PY311_PREFIX/include/python3.11"

# include_seq PRIMERO: su mpif.h es el stub secuencial de MUMPS/libseq.
# Si se cuela antes el mpif.h de OpenMPI de $TMX_PREFIX/include, el configure
# de Code_Aster falla y desactiva MUMPS (ASTER_HAVE_MUMPS queda indefinido).
export CPPFLAGS="-I$FAKE_USR/include_seq -I$FAKE_USR/include -I$TMX_PREFIX/include -I$BOOST_INCLUDE_DIR -I$NUMPY_INCLUDE_DIR -DIDXTYPEWIDTH=64 -DAdd_ -DH5_USE_110_API -DM_MMAP_THRESHOLD=-1 ${PY_INC_FLAGS} -I$PY_INC_DIR"

export CFLAGS="-fPIC -O2 -B$LD_WRAPPER_DIR -ffile-prefix-map=$DESTDIR= -Wno-error=implicit-function-declaration -Wno-format $CPPFLAGS"
export CXXFLAGS="-std=c++17 -fPIC -O2 -B$LD_WRAPPER_DIR -ffile-prefix-map=$DESTDIR= -Wno-error=implicit-function-declaration -Wno-format $CPPFLAGS"
# Code_Aster esta disenado para enteros de 8 bytes en plataformas de 64 bits.
# Sin -fdefault-integer-8, ASTERINTEGER y ASTERINTEGER4 colisionan en C++
# (ambos son 'int') y falla JeveuxAllowedTypes.h.
export FCFLAGS="-fPIC -O2 -B$LD_WRAPPER_DIR -ffile-prefix-map=$DESTDIR= -fdefault-integer-8 -fallow-argument-mismatch $CPPFLAGS"
export FFLAGS="$FCFLAGS"

export LDFLAGS="-B$LD_WRAPPER_DIR -Wl,-z,max-page-size=16384 -Wl,-z,common-page-size=16384 -L$FAKE_USR/lib -L$BOOST_LIB_DIR -L$TMX_PREFIX/lib -L/system/lib64 -landroid-shmem -landroid-posix-semaphore -lpthread -Wl,--allow-shlib-undefined $PY_LD_FLAGS"
export LINKFLAGS="$LDFLAGS"

# ---------- MUMPS for_aster 5.2.1 declara la interfaz Fortran con INTEGER(4).
# ASTER_MUMPS_INT_SIZE=4 debe coincidir con sizeof(dmumps_struc%n)=4.
# METIS/SCOTCH siguen en 64 bits: MUMPS adapta esas llamadas de ordenacion.
# OpenBLAS/LAPACK usan enteros de 32 bits (default).
export ASTER_MUMPS_INT_SIZE=4
export ASTER_BLAS_INT_SIZE=4

VER="15.5.0"
CODEASTER_SHA256="9d4344b0d4711aa1d4570b46f36c12bc5625db2b41f3d632abdcee07601ccd3d"
TAR="$HOME/codeaster-${VER}.tar.gz"
SRC="$HOME/src-${VER}"

echo "=== Descargando el archivo ligero del tag $VER ==="
rm -rf "$SRC"
rm -f "$TAR"
wget -O "$TAR" "https://gitlab.com/codeaster/src/-/archive/${VER}/src-${VER}.tar.gz"
echo "${CODEASTER_SHA256}  ${TAR}" | sha256sum -c -
tar -xzf "$TAR" -C "$HOME"
rm -f "$TAR"

cd "$SRC" || exit 1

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

# Termux no tiene /bin/bash. La cadena waf -> waf_std -> waf_variant
# invoca ademas a waf.main: parchear todos los niveles.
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
# Termux ya proporciona <execinfo.h> (API 24+), asi que se mantiene el include:
# sus prototipos evitan que clang 21 trate backtrace_symbols como 'int'.
# Lo que falta es la implementacion en libc, por eso se inyectan stubs vacios
# en un archivo C que forma parte de libbibc.

# Encontrar un archivo C que vaya dentro de libbibc.so e inyectarle los stubs vacíos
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
  echo "ERROR: No se encontró ningún archivo fuente en bibc para inyectar los stubs."
  exit 1
fi

echo "=== Aplicando Bypass de NumPy a waf (ruta real de numpy.get_include()) ==="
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

echo "=== Creando configuracion personalizada para waf (Boost real + OpenBLAS + MUMPS/METIS/SCOTCH/HDF5/MED en fake_root) ==="
cat > custom_config_alt.py <<PYEOF
# -*- coding: utf-8 -*-
def configure(self):
    self.env.append_value("INCLUDES", ["$FAKE_USR/include", "$BOOST_INCLUDE_DIR", "$TMX_PREFIX/include"])
    self.env.append_value("LIBPATH", ["$FAKE_USR/lib", "$BOOST_LIB_DIR", "$TMX_PREFIX/lib"])

    self.env.INCLUDES_BOOST = ["$BOOST_INCLUDE_DIR"]
    self.env.LIBPATH_BOOST = ["$BOOST_LIB_DIR"]
    self.env.LIB_BOOST = ["boost_python311"]

    self.env.append_value("LIB_MATH", ["openblas", "scalapack"])

    self.env.INCLUDES_MPI = ["$FAKE_USR/include"]
    self.env.LIBPATH_MPI = ["$FAKE_USR/lib", "$TMX_PREFIX/lib"]
    self.env.LIB_MPI = ["mpi_usempif08", "mpi_usempi_ignore_tkr", "mpi_mpifh", "mpi"]

    self.env.INCLUDES_SCALAPACK = ["$FAKE_USR/include"]
    self.env.LIBPATH_SCALAPACK = ["$FAKE_USR/lib", "$TMX_PREFIX/lib"]
    self.env.LIB_SCALAPACK = ["scalapack"]

    # --- MUMPS: include e include_seq son obligatorios por separado (doc oficial) ---
    self.env.INCLUDES_MUMPS = ["$FAKE_USR/include", "$FAKE_USR/include_seq"]
    self.env.LIBPATH_MUMPS = ["$FAKE_USR/lib", "$TMX_PREFIX/lib"]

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

echo "=== Parcheando data/wscript para no invocar mpiexec en Android ==="
"$PY311_BIN" - <<'PY'
from pathlib import Path

p_data = Path("data/wscript")
if p_data.exists():
    txt = p_data.read_text()
    orig = txt
    old_snippet = '    out = self.cmd_and_log(self.env["base_mpiexec"] + ["env"])'
    new_snippet = (
        "    try:\n"
        "        out = self.cmd_and_log(self.env[\"base_mpiexec\"] + [\"env\"])\n"
        "    except Exception:\n"
        "        out = \"OMPI_COMM_WORLD_RANK\""
    )
    if old_snippet in txt:
        txt = txt.replace(old_snippet, new_snippet)
        if txt != orig:
            p_data.write_text(txt)
            print("data/wscript parcheado para tolerar mpiexec en Android.")
PY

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
# La copia de elem.1 es un post-build propio y no pasa por las tareas install
# de waf, asi que hay que anteponer el DESTDIR manualmente.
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
# gfortran usa el tipo entero por defecto para las longitudes ocultas de las
# cadenas. Con -fdefault-integer-8 son de 8 bytes; si el prototipo C dice
# 'unsigned int' (4 bytes), clang solo escribe 4 bytes en la pila y gfortran
# lee basura en los 4 altos. Eso corrompe los mensajes (p. ej. JEVEUX_45).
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
# NumPy 1.24 elimino numpy.int, numpy.float y numpy.complex. Code_Aster 15.5
# los usa en el verificador de sintaxis del catalogo y en base_utils.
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

# Android no permite escribir en /tmp. data/wscript lee ASTER_TMPDIR para
# incrustar el directorio temporal en share/aster/config.json.
export ASTER_TMPDIR="$TMX_PREFIX/tmp"
mkdir -p "$ASTER_TMPDIR"

# Los modulos C se compilan contra Python 3.11, pero 'python3' en Termux es
# 3.14. data/wscript incrusta estos valores en share/aster/config.json.
export CONFIG_PARAMETERS_python="python3.11"
export CONFIG_PARAMETERS_python_interactive="python3.11"

echo "=== Configurando Code_Aster paralelo (MPI + ParMETIS + PT-SCOTCH + ScaLAPACK) ==="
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
grep -q '^#define ASTER_INT_SIZE 8$' "$ASTERC_H" \
  || die "ASTER_INT_SIZE != 8. Revisa -fdefault-integer-8 en FCFLAGS."
grep -q '^#define ASTER_C_FORTRAN_INT long$' "$ASTERC_H" \
  || die "ASTER_C_FORTRAN_INT != long. Revisa -fdefault-integer-8 en FCFLAGS."
grep -q '^#define ASTER_C_STRING_SIZE size_t$' "$ASTERC_H" \
  || die "ASTER_C_STRING_SIZE != size_t. Las longitudes de cadena C/Fortran no coinciden."
grep -q '^#define ASTER_HAVE_MUMPS 1$' "$ASTERC_H" \
  || die "MUMPS no quedo habilitado. Revisa el mpif.h de include_seq."
grep -q '^#define ASTER_MUMPS_INT_SIZE 4$' "$ASTERF_H" \
  || die "ASTER_MUMPS_INT_SIZE != 4 (debe coincidir con MUMPS_INT de 32 bits)."
grep -q '^#define ASTER_HAVE_MPI 1$' "$ASTERC_H" \
  || die "MPI no quedo habilitado. Revisa --enable-mpi y los wrappers de OpenMPI."
echo "OK: ASTER_INT_SIZE=8, MUMPS=ON (int32), MPI=ON"

echo "=== Compilando Code_Aster ==="
./waf build -j"${JOBS}"

echo "=== Relinkando libbibfor.so con libgfortran completa ==="
# En Bionic, libbibfor puede definir _gfortran_st_open y a la vez importar
# _gfortran_st_inquire/_gfortran_st_close de las libMUMPS. Cada copia tiene su
# propia tabla de unidades y OPEN/INQUIRE dejan de ser coherentes. Incluimos
# libgfortran.a completa en libbibfor.so para que use una unica tabla.
GFORTRAN_A="$("$FC" -print-file-name=libgfortran.a)"
[ -f "$GFORTRAN_A" ] || die "No se encontro libgfortran.a"
COMBINED_GF="$PWD/build/release/libgfortran_all.o"
ld -r --whole-archive "$GFORTRAN_A" --no-whole-archive -o "$COMBINED_GF"
BIBFOR_SO="$PWD/build/release/bibfor/libbibfor.so"
[ -f "$BIBFOR_SO" ] || die "No se genero libbibfor.so"
RELINK_LOG="$PWD/build/release/relink_bibfor.log"
mv "$BIBFOR_SO" "$BIBFOR_SO.waf"
./waf build -v -j"${JOBS}" > "$RELINK_LOG" 2>&1
"$PY311_BIN" - "$RELINK_LOG" "$COMBINED_GF" "$PWD/build/release" <<'PY'
import ast
import subprocess
import sys

log, combined, workdir = sys.argv[1], sys.argv[2], sys.argv[3]
line = None
with open(log, errors="replace") as fobj:
    for entry in fobj:
        if "runner [" in entry and "libbibfor.so" in entry:
            line = entry.strip()
if not line:
    sys.exit("No se encontro la linea de enlace de libbibfor.so")
prefix = line.split("runner ", 1)[0] + "runner "
args = ast.literal_eval(line[len(prefix):])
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
echo "OK: libbibfor.so incluye libgfortran completa (open/inquire/close unificados)."

echo "=== Aplicando FIX FINAL DE LIBRERIAS PARA INSTALL ==="
export LD_LIBRARY_PATH="$FAKE_USR/lib/aster:$FAKE_USR/lib:$BOOST_LIB_DIR:$TMX_PREFIX/lib"
export PYTHONPATH="$FAKE_USR/lib/aster:$FAKE_USR/lib/python3.11/site-packages:$TMX_PREFIX/lib/python3.11/site-packages"

export PATH="$FAKE_USR/bin:$TMX_PREFIX/bin:$PATH"

echo "=== Instalando Code_Aster en fake_root ==="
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
# 'python3' es 3.14 en Termux, pero los modulos C se compilan para 3.11.
# Se elige un 3.11 del prefijo o del PATH antes de lanzar Code_Aster.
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

echo "=== Haciendo profile.sh relocalizable e incluyendo lib/ (MUMPS, METIS, SCOTCH, MED, HDF5) ==="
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
path.write_text(text)
print("OK: profile.sh relocalizable e incluye lib/.")
PY
fi

echo "=== Copiando Boost.Python a fake_root para que profile.sh lo encuentre ==="
for lib in libboost_python311.so libboost_graph.so libboost_container.so; do
  need_file "$BOOST_LIB_DIR/$lib"
  cp -f "$BOOST_LIB_DIR/$lib" "$FAKE_USR/lib/"
done

echo "=== Verificando bibliotecas principales de Code_Aster ==="
ASTER_LIB="$(find "$FAKE_USR/lib" -maxdepth 2 -name 'libaster*.so' | head -n 1)"
[ -n "$ASTER_LIB" ] || die "No se encontro libaster*.so despues de waf install."
for lib in "$ASTER_LIB" \
           "$FAKE_USR/lib/aster/libbibfor.so" \
           "$FAKE_USR/lib/aster/libbibcxx.so" \
           "$FAKE_USR/lib/aster/libbibc.so"; do
  check_elf_16k "$lib"
done

echo "=== Code_Aster $VER paralelo (MPI) instalado correctamente, con Boost 1.92.0 y Numpy 1.26.4 propios ==="

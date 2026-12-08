#!/data/data/com.termux/files/usr/bin/bash
set -euo pipefail

# Preflight de dependencias de Code_Aster 15.5.0.
#
# Comprueba, sobre un prefijo ya compilado, que contiene las bibliotecas
# esperadas, que las versiones son compatibles con Code_Aster 15.5 y que no
# hay dependencias rotas ni alineaciones ELF incompatibles con Android 16 KB.
# Ejecutalo antes de usar Code_Aster o despues de recompilar una dependencia.
#
# Uso:
#   ./smoke/preflight_deps.sh              # cadena LP64 (~/fake_root)
#   ./smoke/preflight_deps.sh --ilp64      # cadena ILP64 (~/fake_root64)
#   ./smoke/preflight_deps.sh --strict     # cualquier aviso es un fallo
#
# Variables:
#   APP_PREFIX, DESTDIR, FAKE_USR, TMX_PREFIX, BOOST_LIB_DIR, JOBS
#   MIN_FREE_GB (por defecto 5)

MODE="lp64"
STRICT="${STRICT:-0}"

usage() {
  sed -n '4,18p' "$0" | sed 's/^# \{0,1\}//'
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    --ilp64) MODE="ilp64" ;;
    --lp64) MODE="lp64" ;;
    --strict) STRICT=1 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "ERROR: opcion desconocida: $1" >&2; usage >&2; exit 2 ;;
  esac
  shift
done

export APP_PREFIX="${APP_PREFIX:-/data/data/com.diamon.aster/files/usr}"
export TMX_PREFIX="${TMX_PREFIX:-/data/data/com.termux/files/usr}"

if [ "$MODE" = "ilp64" ]; then
  export DESTDIR="${DESTDIR:-${DEST_DIR:-$HOME/fake_root64}}"
  export BOOST_LIB_DIR="${BOOST_LIB_DIR:-${DEPS64:-$HOME/aster-deps64}/boost/lib}"
  RUN_ASTER_NAME="run_aster64"
else
  export DESTDIR="${DESTDIR:-${DEST_DIR:-$HOME/fake_root}}"
  export BOOST_LIB_DIR="${BOOST_LIB_DIR:-$HOME/aster-deps/boost/lib}"
  RUN_ASTER_NAME="run_aster"
fi
export FAKE_USR="${FAKE_USR:-$DESTDIR$APP_PREFIX}"
export JOBS="${JOBS:-$(nproc)}"
export PY311_BIN="${PY311_BIN:-$TMX_PREFIX/bin/python3.11}"

export LD_LIBRARY_PATH="$FAKE_USR/lib/aster:$FAKE_USR/lib:$BOOST_LIB_DIR:$TMX_PREFIX/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
export PYTHONPATH="$FAKE_USR/lib/aster:$FAKE_USR/lib/python3.11/site-packages:$TMX_PREFIX/lib/python3.11/site-packages${PYTHONPATH:+:$PYTHONPATH}"
export PATH="$FAKE_USR/bin:$TMX_PREFIX/bin${PATH:+:$PATH}"

FAILURES=0
WARNINGS=0

pass() { printf 'OK   %s\n' "$*"; }
warn() { printf 'AVISO %s\n' "$*" >&2; WARNINGS=$((WARNINGS + 1)); }
fail() { printf 'FALLO %s\n' "$*" >&2; FAILURES=$((FAILURES + 1)); }

section() { printf '\n=== %s ===\n' "$*"; }

need_cmd() {
  local cmd
  for cmd in "$@"; do
    if command -v "$cmd" >/dev/null 2>&1; then
      pass "comando $cmd"
    else
      fail "falta el comando $cmd"
    fi
  done
}

need_file() {
  local desc="$1"
  local file="$2"
  if [ -e "$file" ]; then
    pass "$desc: $file"
  else
    fail "$desc: no existe $file"
  fi
}

check_elf_16k() {
  local lib="$1"
  local align count=0

  if [ ! -f "$lib" ]; then
    fail "no existe $lib"
    return
  fi

  while read -r align; do
    [ -n "$align" ] || continue
    count=$((count + 1))
    if (( align < 16384 )); then
      fail "$(basename "$lib"): LOAD alineado a $((align)) < 16384"
      return
    fi
  done < <(readelf -lW "$lib" 2>/dev/null | awk '$1 == "LOAD" {print $NF}')

  if [ "$count" -eq 0 ]; then
    fail "$(basename "$lib"): sin segmentos LOAD"
  else
    pass "$(basename "$lib"): $count segmentos LOAD a 16 KB"
  fi
}

check_no_rpath() {
  local lib="$1"
  local found

  [ -f "$lib" ] || return
  found="$(readelf -d "$lib" 2>/dev/null | grep -E 'RPATH|RUNPATH' || true)"
  if [ -z "$found" ]; then
    pass "$(basename "$lib"): sin RPATH/RUNPATH"
    return
  fi

  # El clang de Termux inyecta un RUNPATH por defecto hacia $PREFIX/lib.
  # No lo anade ninguno de nuestros scripts y solo es un problema si apunta
  # al prefijo de la build o usa $ORIGIN (rompe la reubicacion).
  if printf '%s' "$found" | grep -Fq "$DESTDIR"; then
    fail "$(basename "$lib") contiene RPATH/RUNPATH de la build: $found"
  elif printf '%s' "$found" | grep -Fq '$ORIGIN'; then
    if [ "$MODE" = "ilp64" ]; then
      fail "$(basename "$lib") contiene RUNPATH con \$ORIGIN: $found"
    else
      warn "$(basename "$lib") contiene RUNPATH con \$ORIGIN (build antigua): $found"
    fi
  else
    pass "$(basename "$lib"): solo RUNPATH por defecto del toolchain Termux"
  fi
}

read_define() {
  local file="$1"
  local macro="$2"
  awk -v m="$macro" '$1 == "#define" && $2 == m {print $3; exit}' "$file" 2>/dev/null
}

cd "$HOME" || { echo "ERROR: no se pudo entrar en $HOME" >&2; exit 1; }

printf 'Preflight Code_Aster 15.5.0 (%s)\n' "$MODE"
printf 'FAKE_USR=%s\n' "$FAKE_USR"
printf 'BOOST_LIB_DIR=%s\n' "$BOOST_LIB_DIR"
printf 'JOBS=%s nproc=%s\n' "$JOBS" "$(nproc)"

section "1. Herramientas"
need_cmd bash clang clang++ gfortran make cmake git hg wget tar \
  readelf nm ldd find awk sed
need_file "Python 3.11" "$PY311_BIN"
if [ "$MODE" = "ilp64" ]; then
  need_cmd ninja meson
else
  command -v ninja >/dev/null 2>&1 || warn "ninja no esta en PATH (solo necesario para NumPy ILP64)."
fi

if [ "$JOBS" -le 0 ] 2>/dev/null; then
  fail "JOBS debe ser un entero positivo (valor: $JOBS)"
elif [ "$JOBS" -gt "$(nproc)" ]; then
  warn "JOBS=$JOBS supera nproc=$(nproc); se saturara la CPU."
else
  pass "JOBS=$JOBS dentro de nproc=$(nproc)"
fi

section "2. Binarios y bibliotecas del prefijo"
need_file "lanzador Code_Aster" "$FAKE_USR/bin/$RUN_ASTER_NAME"
need_file "libaster" "$FAKE_USR/lib/aster/libaster.so"
need_file "libbibfor" "$FAKE_USR/lib/aster/libbibfor.so"
need_file "libbibcxx" "$FAKE_USR/lib/aster/libbibcxx.so"
need_file "libbibc" "$FAKE_USR/lib/aster/libbibc.so"
need_file "MUMPS comun" "$FAKE_USR/lib/libmumps_common.so"
need_file "MUMPS doble" "$FAKE_USR/lib/libdmumps.so"
need_file "PORD" "$FAKE_USR/lib/libpord.so"
need_file "METIS" "$FAKE_USR/lib/libmetis.so"
need_file "SCOTCH" "$FAKE_USR/lib/libscotch.so"
need_file "ESMUMPS" "$FAKE_USR/lib/libesmumps.so"
need_file "HDF5" "$FAKE_USR/lib/libhdf5.so"
need_file "MED C" "$FAKE_USR/lib/libmedC.so"
need_file "OpenBLAS" "$FAKE_USR/lib/libopenblas.so"

for lib in libboost_python311.so libboost_graph.so libboost_container.so; do
  if [ -f "$BOOST_LIB_DIR/$lib" ]; then
    pass "Boost: $BOOST_LIB_DIR/$lib"
  elif [ -f "$FAKE_USR/lib/$lib" ]; then
    pass "Boost: $FAKE_USR/lib/$lib"
  else
    fail "falta $lib en $BOOST_LIB_DIR y en $FAKE_USR/lib"
  fi
done

section "3. Versiones compatibles con Code_Aster 15.5"
H5_HEADER="$FAKE_USR/include/H5public.h"
if [ -f "$H5_HEADER" ]; then
  H5_MAJOR="$(read_define "$H5_HEADER" H5_VERS_MAJOR)"
  H5_MINOR="$(read_define "$H5_HEADER" H5_VERS_MINOR)"
  H5_RELEASE="$(read_define "$H5_HEADER" H5_VERS_RELEASE)"
  if [ "$H5_MAJOR" = "1" ] && [ "$H5_MINOR" = "14" ]; then
    pass "HDF5 $H5_MAJOR.$H5_MINOR.$H5_RELEASE (MED 6.0.1 exige 1.14)"
  else
    fail "HDF5 $H5_MAJOR.$H5_MINOR.$H5_RELEASE incompatible; se esperaba 1.14.x"
  fi
else
  fail "no existe $H5_HEADER"
fi

METIS_HEADER="$FAKE_USR/include/metis.h"
if [ -f "$METIS_HEADER" ]; then
  METIS_MAJOR="$(read_define "$METIS_HEADER" METIS_VER_MAJOR)"
  METIS_MINOR="$(read_define "$METIS_HEADER" METIS_VER_MINOR)"
  IDXTYPEWIDTH="$(read_define "$METIS_HEADER" IDXTYPEWIDTH)"
  if [ "$METIS_MAJOR" = "5" ]; then
    pass "METIS $METIS_MAJOR.$METIS_MINOR con IDXTYPEWIDTH=$IDXTYPEWIDTH"
  else
    fail "METIS major=$METIS_MAJOR; Code_Aster 15.5 exige major 5"
  fi
  if [ "$MODE" = "ilp64" ] && [ "$IDXTYPEWIDTH" != "64" ]; then
    fail "METIS ILP64 con IDXTYPEWIDTH=$IDXTYPEWIDTH; se esperaba 64"
  fi
else
  fail "no existe $METIS_HEADER"
fi

SCOTCH_HEADER="$FAKE_USR/include/scotch.h"
if [ -f "$SCOTCH_HEADER" ]; then
  SCOTCH_MAJOR="$(read_define "$SCOTCH_HEADER" SCOTCH_VERSION)"
  SCOTCH_MINOR="$(read_define "$SCOTCH_HEADER" SCOTCH_RELEASE)"
  SCOTCH_PATCH="$(read_define "$SCOTCH_HEADER" SCOTCH_PATCHLEVEL)"
  if [ "$SCOTCH_MAJOR" = "6" ]; then
    pass "SCOTCH $SCOTCH_MAJOR.$SCOTCH_MINOR.$SCOTCH_PATCH"
  else
    fail "SCOTCH major=$SCOTCH_MAJOR; Code_Aster 15.5 exige major 6"
  fi
else
  fail "no existe $SCOTCH_HEADER"
fi

MED_HEADER="$FAKE_USR/include/med.h"
if [ -f "$MED_HEADER" ]; then
  MED_MAJOR="$(read_define "$MED_HEADER" MED_NUM_MAJEUR)"
  MED_MINOR="$(read_define "$MED_HEADER" MED_NUM_MINEUR)"
  MED_RELEASE="$(read_define "$MED_HEADER" MED_NUM_RELEASE)"
  if [ "$MED_MAJOR" = "6" ]; then
    pass "MED $MED_MAJOR.$MED_MINOR.$MED_RELEASE"
  else
    fail "MED major=$MED_MAJOR; Code_Aster 15.5 exige MED 6.x"
  fi
else
  fail "no existe $MED_HEADER"
fi

section "4. NumPy y simbolos de MUMPS"
if [ -x "$PY311_BIN" ]; then
  NUMPY_INFO="$("$PY311_BIN" - <<'PY' 2>/dev/null || true
try:
    import numpy
    print(numpy.__version__)
    print(numpy.__file__)
except Exception as exc:
    print("ERROR")
    print(exc)
PY
)"
  NUMPY_VERSION="$(printf '%s\n' "$NUMPY_INFO" | sed -n '1p')"
  NUMPY_FILE="$(printf '%s\n' "$NUMPY_INFO" | sed -n '2p')"
  case "$NUMPY_VERSION" in
    1.26.*)
      pass "NumPy $NUMPY_VERSION ($NUMPY_FILE)"
      ;;
    ERROR|"")
      fail "NumPy no se puede importar con $PY311_BIN"
      printf '%s\n' "$NUMPY_INFO" | sed -n '2p' >&2
      ;;
    *)
      fail "NumPy $NUMPY_VERSION incompatible; Code_Aster 15.5 exige 1.26.x"
      ;;
  esac
else
  fail "no existe $PY311_BIN"
fi

if grep -qx 'dmumps_c' < <(nm -D "$FAKE_USR/lib/libdmumps.so" 2>/dev/null | awk '{print $3}'); then
  pass "simbolo dmumps_c en libdmumps.so"
else
  fail "no se encontro dmumps_c; MUMPS no esta instalado correctamente"
fi

for sym in mumps_metis_kway_64_ mumps_scotch_64_ mumps_pordf_; do
  if grep -qx "$sym" < <(nm -D "$FAKE_USR/lib/libmumps_common.so" 2>/dev/null | awk '{print $3}'); then
    pass "simbolo MUMPS $sym"
  elif [ "$MODE" = "ilp64" ]; then
    warn "no se encontro $sym en libmumps_common.so (verifica INTSIZE64)"
  else
    fail "falta $sym en libmumps_common.so; recompila MUMPS con ORDERINGSC"
  fi
done

section "5. Dependencias resueltas y alineacion ELF"
CHECK_LIBS=(
  "$FAKE_USR/lib/aster/libaster.so"
  "$FAKE_USR/lib/aster/libbibfor.so"
  "$FAKE_USR/lib/aster/libbibcxx.so"
  "$FAKE_USR/lib/aster/libbibc.so"
  "$FAKE_USR/lib/libmumps_common.so"
  "$FAKE_USR/lib/libdmumps.so"
  "$FAKE_USR/lib/libmetis.so"
  "$FAKE_USR/lib/libscotch.so"
  "$FAKE_USR/lib/libhdf5.so"
  "$FAKE_USR/lib/libmedC.so"
  "$FAKE_USR/lib/libopenblas.so"
)

for lib in "${CHECK_LIBS[@]}"; do
  [ -f "$lib" ] || continue
  missing="$(ldd "$lib" 2>/dev/null | awk '/not found/ {print $1}' | sort -u | tr '\n' ' ' || true)"
  if [ -n "$missing" ]; then
    fail "$(basename "$lib") con dependencias sin resolver: $missing"
  else
    pass "$(basename "$lib"): dependencias resueltas"
  fi
done

for lib in "${CHECK_LIBS[@]}"; do
  [ -f "$lib" ] || continue
  check_elf_16k "$lib"
  check_no_rpath "$lib"
done

section "6. Espacio libre"
FREE_KB="$(df -Pk "$HOME" | awk 'NR == 2 {print $4}')"
if [ -n "$FREE_KB" ]; then
  FREE_GB=$((FREE_KB / 1024 / 1024))
  MIN_FREE_GB="${MIN_FREE_GB:-5}"
  if [ "$FREE_GB" -lt "$MIN_FREE_GB" ]; then
    warn "solo quedan ${FREE_GB} GB libres en $HOME; se recomiendan ${MIN_FREE_GB} GB"
  else
    pass "espacio libre: ${FREE_GB} GB"
  fi
else
  warn "no se pudo determinar el espacio libre de $HOME"
fi

printf '\nResumen: %d fallos, %d avisos\n' "$FAILURES" "$WARNINGS"
if [ "$FAILURES" -gt 0 ]; then
  echo "PREFLIGHT: FALLO" >&2
  exit 1
fi
if [ "$STRICT" = "1" ] && [ "$WARNINGS" -gt 0 ]; then
  echo "PREFLIGHT: FALLO (STRICT=1 y hay avisos)" >&2
  exit 1
fi

echo "PREFLIGHT: OK"

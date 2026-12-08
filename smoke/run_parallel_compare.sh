#!/data/data/com.termux/files/usr/bin/bash
set -euo pipefail

# Compara una ejecucion de Code_Aster con 1 nucleo y con N nucleos.
#
# Por defecto ejecuta el smoke test (DEBUT/FIN). Con --test NOMBRE ejecuta un
# caso real de astest (por ejemplo ssll100b) en las dos configuraciones y
# comprueba que ambas terminan con DIAGNOSTIC JOB : OK.
#
# Uso:
#   ./smoke/run_parallel_compare.sh                  # smoke, nproc nucleos
#   ./smoke/run_parallel_compare.sh --jobs 4
#   ./smoke/run_parallel_compare.sh --test ssll100b \
#       --astest "$TMX_PREFIX/tmp/opencode/src-15.5.0/astest"
#   ./smoke/run_parallel_compare.sh --ilp64 --jobs 4
#   ./smoke/run_parallel_compare.sh --keep           # conserva los directorios
#
# En la cadena secuencial P ncpus controla OMP_NUM_THREADS. En las variantes
# MPI se ajusta ademas P mpi_nbcpu y run_aster relanza con mpiexec.

MODE="lp64"
JOBS="$(nproc)"
TEST_NAME=""
EXPORT_FILE=""
ASTEST_DIR="${ASTEST_DIR:-}"
KEEP=0
TIME_LIMIT="${TIME_LIMIT:-300}"
MEMORY_LIMIT="${MEMORY_LIMIT:-1024}"

usage() {
  sed -n '2,22p' "$0" | sed 's/^# \{0,1\}//'
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    --ilp64) MODE="ilp64" ;;
    --lp64) MODE="lp64" ;;
    --jobs|-j)
      [ "$#" -ge 2 ] || { echo "ERROR: --jobs requiere un valor" >&2; exit 2; }
      JOBS="$2"
      shift
      ;;
    --test)
      [ "$#" -ge 2 ] || { echo "ERROR: --test requiere un nombre" >&2; exit 2; }
      TEST_NAME="$2"
      shift
      ;;
    --export)
      [ "$#" -ge 2 ] || { echo "ERROR: --export requiere una ruta" >&2; exit 2; }
      EXPORT_FILE="$2"
      shift
      ;;
    --astest)
      [ "$#" -ge 2 ] || { echo "ERROR: --astest requiere un directorio" >&2; exit 2; }
      ASTEST_DIR="$2"
      shift
      ;;
    --keep) KEEP=1 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "ERROR: opcion desconocida: $1" >&2; usage >&2; exit 2 ;;
  esac
  shift
done

case "$JOBS" in
  ''|*[!0-9]*) echo "ERROR: --jobs debe ser un entero positivo" >&2; exit 2 ;;
esac
[ "$JOBS" -ge 1 ] || { echo "ERROR: --jobs debe ser >= 1" >&2; exit 2; }
NPROC="$(nproc)"
if [ "$JOBS" -gt "$NPROC" ]; then
  echo "AVISO: --jobs $JOBS supera nproc=$NPROC; se usara $JOBS igualmente." >&2
fi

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
RUN_ASTER="${RUN_ASTER:-$FAKE_USR/bin/$RUN_ASTER_NAME}"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WORK_BASE="${WORK_BASE:-$TMX_PREFIX/tmp/opencode}"
mkdir -p "$WORK_BASE"
WORK="$(mktemp -d "$WORK_BASE/aster-parallel.XXXXXX")"

cleanup() {
  if [ "$KEEP" = "1" ]; then
    echo "Directorios conservados en $WORK"
  else
    rm -rf "$WORK"
  fi
}
trap cleanup EXIT

fail() { echo "FALLO: $*" >&2; exit 1; }

[ -x "$RUN_ASTER" ] || fail "no existe el lanzador $RUN_ASTER"
[ -f "$FAKE_USR/lib/aster/libaster.so" ] || fail "falta $FAKE_USR/lib/aster/libaster.so"

# El clang/OpenMPI de Termux necesita las bibliotecas del prefijo en el entorno.
export LD_LIBRARY_PATH="$FAKE_USR/lib/aster:$FAKE_USR/lib:$BOOST_LIB_DIR:$TMX_PREFIX/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
export PYTHONPATH="$FAKE_USR/lib/aster:$FAKE_USR/lib/python3.11/site-packages:$TMX_PREFIX/lib/python3.11/site-packages${PYTHONPATH:+:$PYTHONPATH}"
export PATH="$FAKE_USR/bin:$TMX_PREFIX/bin${PATH:+:$PATH}"
export ASTER_FAKE_ROOT="$DESTDIR"

# Detectar una build MPI por las dependencias de libaster.so.
PARALLEL=0
if readelf -d "$FAKE_USR/lib/aster/libaster.so" 2>/dev/null \
   | grep -qiE 'libmpi|libmpich|libopen-pal'; then
  PARALLEL=1
fi

if [ "$PARALLEL" = "1" ]; then
  for cand in "${MPI_USR:-}" "$DESTDIR$APP_PREFIX" "$HOME/fake_root$APP_PREFIX" "$TMX_PREFIX"; do
    [ -n "$cand" ] || continue
    if [ -x "$cand/bin/mpiexec" ]; then
      export PATH="$cand/bin:$PATH"
      export MPI_USR="$cand"
      break
    fi
  done
  command -v mpiexec >/dev/null 2>&1 \
    || fail "build MPI detectada pero mpiexec no esta en PATH; define MPI_USR"
  MPI_NBCPU="$JOBS"
  echo "Build MPI detectada: mpiexec=$(command -v mpiexec)"
else
  MPI_NBCPU=1
  echo "Build secuencial/OpenMP detectada: P ncpus=$JOBS"
fi

rewrite_export() {
  local src="$1"
  local dst="$2"
  local ncpus="$3"
  local mpi_nbcpu="$4"

  awk -v ncpus="$ncpus" -v mpi_nbcpu="$mpi_nbcpu" '
    /^[[:space:]]*P[[:space:]]+ncpus([[:space:]]|$)/ {
      print "P ncpus " ncpus
      seen_ncpus = 1
      next
    }
    /^[[:space:]]*P[[:space:]]+mpi_nbcpu([[:space:]]|$)/ {
      print "P mpi_nbcpu " mpi_nbcpu
      seen_mpi = 1
      next
    }
    /^[[:space:]]*P[[:space:]]+mpi_nbnoeud([[:space:]]|$)/ {
      print "P mpi_nbnoeud 1"
      next
    }
    { print }
    END {
      if (!seen_ncpus) print "P ncpus " ncpus
      if (!seen_mpi) print "P mpi_nbcpu " mpi_nbcpu
    }
  ' "$src" > "$dst"
}

prepare_case() {
  local dest="$1"
  local ncpus="$2"
  local mpi_nbcpu="$3"
  local export_name=""

  mkdir -p "$dest"

  if [ -n "$EXPORT_FILE" ]; then
    [ -f "$EXPORT_FILE" ] || fail "no existe $EXPORT_FILE"
    local src_dir src_base
    src_dir="$(cd "$(dirname "$EXPORT_FILE")" && pwd)"
    src_base="$(basename "$EXPORT_FILE")"
    cp "$src_dir/$src_base" "$dest/"
    # Copiar los ficheros hermanos con el mismo prefijo (comm, mmed, ...).
    local base="${src_base%.export}"
    local f
    for f in "$src_dir/$base".*; do
      [ -f "$f" ] || continue
      [ "$(basename "$f")" = "$src_base" ] && continue
      cp "$f" "$dest/"
    done
    export_name="$src_base"
  elif [ -n "$TEST_NAME" ]; then
    [ -n "$ASTEST_DIR" ] || fail "--test requiere --astest DIRECTORIO"
    [ -d "$ASTEST_DIR" ] || fail "no existe ASTEST_DIR=$ASTEST_DIR"
    local f
    for f in "$ASTEST_DIR/$TEST_NAME".*; do
      [ -f "$f" ] || continue
      cp "$f" "$dest/"
    done
    [ -f "$dest/$TEST_NAME.export" ] \
      || fail "no se encontro $TEST_NAME.export en $ASTEST_DIR"
    export_name="$TEST_NAME.export"
  else
    cp "$SCRIPT_DIR/smoke.py" "$dest/"
    cat > "$dest/smoke.export" <<EOF
P time_limit $TIME_LIMIT
P memory_limit $MEMORY_LIMIT
P ncpus 1
P mpi_nbcpu 1
P mpi_nbnoeud 1

F comm smoke.py D 1
EOF
    export_name="smoke.export"
  fi

  rewrite_export "$dest/$export_name" "$dest/$export_name.tmp" "$ncpus" "$mpi_nbcpu"
  mv "$dest/$export_name.tmp" "$dest/$export_name"
  printf '%s\n' "$export_name"
}

run_case() {
  local dir="$1"
  local export_name="$2"
  local log="$dir/run.log"
  local rc=0
  local start end

  start="$(date +%s)"
  if ( cd "$dir" && "$RUN_ASTER" "$export_name" >"run.log" 2>&1 ); then
    rc=0
  else
    rc=$?
  fi
  end="$(date +%s)"

  echo "$((end - start))" > "$dir/elapsed.txt"
  echo "$rc" > "$dir/exit.txt"
}

check_case() {
  local label="$1"
  local dir="$2"
  local rc elapsed

  rc="$(cat "$dir/exit.txt")"
  elapsed="$(cat "$dir/elapsed.txt")"

  if [ "$rc" -ne 0 ]; then
    echo "--- ultimas lineas de $dir/run.log ---" >&2
    tail -n 30 "$dir/run.log" >&2 || true
    fail "$label termino con exit=$rc"
  fi

  if ! grep -q 'DIAGNOSTIC JOB : OK' "$dir/run.log"; then
    echo "--- ultimas lineas de $dir/run.log ---" >&2
    tail -n 30 "$dir/run.log" >&2 || true
    fail "$label no contiene 'DIAGNOSTIC JOB : OK'"
  fi

  if grep -qE '<ERREUR>|ERREUR FATALE|FATAL ERROR|DIAGNOSTIC JOB : KO' "$dir/run.log"; then
    echo "--- errores detectados en $dir/run.log ---" >&2
    grep -nE '<ERREUR>|ERREUR FATALE|FATAL ERROR|DIAGNOSTIC JOB : KO' "$dir/run.log" >&2 || true
    fail "$label contiene errores"
  fi

  echo "OK: $label exit=0, ${elapsed}s, DIAGNOSTIC JOB : OK"
}

DIR1="$WORK/run-1cpu"
DIRN="$WORK/run-${JOBS}cpu"

echo
echo "=== Preparando caso a 1 nucleo ==="
EXPORT1="$(prepare_case "$DIR1" 1 1)"
echo "Export: $DIR1/$EXPORT1"

echo
echo "=== Preparando caso a $JOBS nucleos ==="
EXPORTN="$(prepare_case "$DIRN" "$JOBS" "$MPI_NBCPU")"
echo "Export: $DIRN/$EXPORTN"

echo
echo "=== Ejecutando 1 nucleo ==="
run_case "$DIR1" "$EXPORT1"
check_case "1 nucleo" "$DIR1"

echo
echo "=== Ejecutando $JOBS nucleos ==="
run_case "$DIRN" "$EXPORTN"
check_case "$JOBS nucleos" "$DIRN"

T1="$(cat "$DIR1/elapsed.txt")"
TN="$(cat "$DIRN/elapsed.txt")"

echo
echo "=== RESUMEN ==="
printf '1 nucleo : %s s\n' "$T1"
printf '%s nucleos: %s s\n' "$JOBS" "$TN"
if [ "$T1" -gt 0 ] 2>/dev/null; then
  printf 'Speedup  : %.2fx\n' "$(awk -v a="$T1" -v b="$TN" 'BEGIN { if (b > 0) printf "%.2f", a / b; else print 0 }')"
fi
echo "Ambas configuraciones terminaron con DIAGNOSTIC JOB : OK."

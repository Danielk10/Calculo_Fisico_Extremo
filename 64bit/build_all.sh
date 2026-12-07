#!/data/data/com.termux/files/usr/bin/bash
# build_all.sh - compila la cadena Code_Aster 64-bit (ILP64) desde cero.
#
# Uso:
#   ./64bit/build_all.sh            # todos los pasos, 01 -> 09
#   ./64bit/build_all.sh 05         # desde el paso 05 en adelante
#   JOBS=4 ./64bit/build_all.sh     # paralelismo
#   KEEP_SRC=1 ./64bit/build_all.sh # conserva las fuentes
#   MIN_GB=12 ./64bit/build_all.sh  # exige mas espacio libre
#
# Cada paso es un script independiente y autosuficiente. Este orquestador solo
# los ejecuta en orden y guarda un log por paso en ~/aster-deps64/logs.
#
# No toca ~/fake_root (LP64). El prefijo nuevo es ~/fake_root64.

set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

export APP_PREFIX="${APP_PREFIX:-/data/data/com.diamon.aster/files/usr}"
export DESTDIR="${DESTDIR:-${DEST_DIR:-$HOME/fake_root64}}"
export FAKE_USR="${FAKE_USR:-$DESTDIR$APP_PREFIX}"
export DEPS64="${DEPS64:-$HOME/aster-deps64}"
export SRC64="${SRC64:-$DEPS64/src}"
export LOGDIR="${LOGDIR:-$DEPS64/logs}"
export JOBS="${JOBS:-4}"
export KEEP_SRC="${KEEP_SRC:-0}"
export MIN_GB="${MIN_GB:-10}"

log() { printf '\n=== %s ===\n' "$*"; }
warn() { printf 'ADVERTENCIA: %s\n' "$*" >&2; }
die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

canonical_path() {
  local p="$1"
  if command -v realpath >/dev/null 2>&1; then
    realpath -m "$p"
  else
    (cd "$(dirname "$p")" 2>/dev/null && printf '%s/%s\n' "$PWD" "$(basename "$p")") \
      || printf '%s\n' "$p"
  fi
}

# Nunca reutilizar ni escribir dentro de la build LP64.
dest_canon="$(canonical_path "$DESTDIR")"
lp64_canon="$(canonical_path "$HOME/fake_root")"
case "$dest_canon/" in
  "$lp64_canon/"*)
    die "DESTDIR=$DESTDIR apunta a fake_root (LP64). Usa $HOME/fake_root64."
    ;;
esac

if [ -L "$DESTDIR" ]; then
  target="$(canonical_path "$DESTDIR")"
  case "$target/" in
    "$lp64_canon/"*) die "DESTDIR=$DESTDIR es un enlace hacia fake_root." ;;
  esac
fi

STEPS=(
  01_openblas_ilp64.sh
  02_boost.sh
  03_numpy_ilp64.sh
  04_hdf5.sh
  05_metis_64.sh
  06_scotch_64.sh
  07_mumps_64.sh
  08_med.sh
  09_codeaster_64.sh
)

START="${1:-01}"
if [[ "$START" =~ ^[0-9]$ ]]; then
  START="0$START"
fi
case "$START" in
  0[1-9]) ;;
  *) die "Paso inicial invalido: $START (usa 01..09)." ;;
esac

for step in "${STEPS[@]}"; do
  [ -f "$HERE/$step" ] || die "Falta el script $HERE/$step"
done

log "Cadena Code_Aster 64-bit (ILP64)"
echo "Prefijo   : $DESTDIR"
echo "FAKE_USR  : $FAKE_USR"
echo "Deps      : $DEPS64"
echo "Jobs      : $JOBS"
echo "Paso      : $START -> 09"
echo "KEEP_SRC  : $KEEP_SRC"

# Espacio: la cadena completa (fuentes + objetos + instalacion) ronda 8-10 GB.
avail_kb="$(df -Pk "$HOME" | awk 'NR == 2 {print $4}')"
[ -n "$avail_kb" ] || die "No se pudo determinar el espacio libre en $HOME."
avail_gb=$((avail_kb / 1024 / 1024))
echo "Espacio   : ${avail_gb} GB libres (minimo ${MIN_GB} GB)"
if [ "$avail_kb" -lt $((MIN_GB * 1024 * 1024)) ]; then
  die "Espacio insuficiente: ${avail_gb} GB libres, se requieren ${MIN_GB} GB. Libera espacio o usa MIN_GB=N para forzar."
fi

mkdir -p "$DESTDIR" "$DEPS64" "$SRC64" "$LOGDIR"
LOGFILE="$LOGDIR/build_all-$(date +%Y%m%d-%H%M%S).log"
echo "Log       : $LOGFILE"

started=0
for step in "${STEPS[@]}"; do
  num="${step%%_*}"
  if [ "$started" -eq 0 ]; then
    if [[ "$num" < "$START" ]]; then
      echo "Saltando $step"
      continue
    fi
    started=1
  fi

  log "Paso $num: $step"
  step_log="$LOGDIR/${step%.sh}.log"
  set +e
  bash "$HERE/$step" 2>&1 | tee "$step_log" | tee -a "$LOGFILE"
  rc=${PIPESTATUS[0]}
  set -e
  if [ "$rc" -ne 0 ]; then
    die "Fallo $step (exit=$rc). Log: $step_log"
  fi
  echo "OK: $step"
done

log "Cadena 64-bit completada"
echo "Ejecuta: $FAKE_USR/bin/run_aster64 --version"
echo "Verifica: $HERE/verify_64bit.sh"

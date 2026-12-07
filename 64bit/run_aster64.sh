#!/data/data/com.termux/files/usr/bin/bash
# run_aster64.sh - lanzador de Code_Aster 64-bit (ILP64).
#
# Funciona tanto desde el repo (64bit/run_aster64.sh) como instalado en
# $FAKE_USR/bin/run_aster64. No sourcea profile.sh ni depende de la build LP64.
#
# Variables opcionales:
#   ASTER_FAKE_ROOT  raiz de la instalacion (la que contiene data/data/.../usr)
#   FAKE_USR         prefijo usr completo; tiene prioridad sobre ASTER_FAKE_ROOT
#   ASTER_PYTHON     interprete Python 3.11
#   ASTER_TMPDIR     directorio de temporales
#   OMP_NUM_THREADS / OPENBLAS_NUM_THREADS  (por defecto 1)
#   ASTER_MEMORY_LIMIT  se conserva si el usuario la define

set -euo pipefail

SELF="$0"
case "$SELF" in
  */*) ;;
  *) SELF="$(command -v "$SELF")" ;;
esac
if command -v readlink >/dev/null 2>&1; then
  SELF="$(readlink -f "$SELF" 2>/dev/null || printf '%s\n' "$SELF")"
fi
SCRIPT_DIR="$(CDPATH= cd -- "$(dirname "$SELF")" && pwd)"

TMX_PREFIX="${TMX_PREFIX:-/data/data/com.termux/files/usr}"
APP_PREFIX="${APP_PREFIX:-/data/data/com.diamon.aster/files/usr}"

if [ -n "${FAKE_USR:-}" ]; then
  # Si el usuario lo define, se respeta aunque la ruta no exista: el chequeo
  # posterior da un error claro con la ruta indicada.
  :
elif [ -n "${ASTER_FAKE_ROOT:-}" ]; then
  FAKE_USR="$ASTER_FAKE_ROOT$APP_PREFIX"
elif [ -d "$SCRIPT_DIR/../lib/aster" ] && [ -d "$SCRIPT_DIR/../share/aster" ]; then
  # Instalado en $FAKE_USR/bin/run_aster64.
  FAKE_USR="$(cd "$SCRIPT_DIR/.." && pwd)"
else
  # Ejecutado desde el repo: usar la cadena 64-bit por defecto.
  FAKE_USR="$HOME/fake_root64$APP_PREFIX"
fi

if [ ! -d "$FAKE_USR/lib/aster" ]; then
  echo "ERROR: no existe $FAKE_USR/lib/aster." >&2
  echo "Define ASTER_FAKE_ROOT o FAKE_USR apuntando a la instalacion 64-bit." >&2
  exit 1
fi
if [ ! -d "$FAKE_USR/lib/python3.11/site-packages/numpy" ]; then
  echo "ERROR: falta NumPy ILP64 en $FAKE_USR/lib/python3.11/site-packages." >&2
  echo "Ejecuta 64bit/03_numpy_ilp64.sh." >&2
  exit 1
fi

PY="${ASTER_PYTHON:-}"
if [ -z "$PY" ]; then
  for candidate in "$TMX_PREFIX/bin/python3.11" python3.11; do
    if command -v "$candidate" >/dev/null 2>&1 \
       && "$candidate" -c 'import sys; raise SystemExit(sys.version_info[:2] != (3, 11))' 2>/dev/null; then
      PY="$candidate"
      break
    fi
  done
fi
if [ -z "$PY" ]; then
  echo "ERROR: se requiere Python 3.11 (define ASTER_PYTHON)." >&2
  exit 1
fi

export RUNASTER_ROOT="$FAKE_USR"
export ASTER_LIBDIR="$FAKE_USR/lib/aster"
export ASTER_DATADIR="$FAKE_USR/share/aster"
export ASTER_LOCALEDIR="$FAKE_USR/share/locale/aster"
export ASTER_ELEMENTSDIR="$FAKE_USR/lib/aster"
export ASTER_PROFILE_LOADED=1

export LD_LIBRARY_PATH="$FAKE_USR/lib/aster:$FAKE_USR/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
export PYTHONPATH="$FAKE_USR/lib/python3.11/site-packages:$FAKE_USR/lib/aster${PYTHONPATH:+:$PYTHONPATH}"
export PYTHONNOUSERSITE=1
export PYTHONDONTWRITEBYTECODE=1
export PATH="$FAKE_USR/bin:$TMX_PREFIX/bin${PATH:+:$PATH}"

if [ -z "${ASTER_TMPDIR:-}" ]; then
  ASTER_TMPDIR="${TMPDIR:-$HOME/tmp}"
  mkdir -p "$ASTER_TMPDIR" 2>/dev/null || true
fi
export ASTER_TMPDIR

: "${OMP_NUM_THREADS:=1}"
: "${OPENBLAS_NUM_THREADS:=1}"
export OMP_NUM_THREADS OPENBLAS_NUM_THREADS

exec "$PY" -m run_aster.run_aster_main "$@"

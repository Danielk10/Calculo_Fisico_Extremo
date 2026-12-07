#!/system/bin/sh
# Lanzador portatil de Code_Aster para Android.
#
# Usa exclusivamente fake_root + esta carpeta libs/. No depende de Termux,
# no sourcea share/aster/profile.sh (que fija PYTHONHOME y PATH a Termux) y
# no modifica ningun binario.
#
# Variables opcionales:
#   ASTER_FAKE_ROOT  ruta de fake_root. Por defecto ../fake_root junto a libs/.
#   ASTER_TMPDIR     directorio escribible para temporales. Por defecto TMPDIR
#                    o ../tmp junto a libs/.
#   OMP_NUM_THREADS  hilos OpenMP. Por defecto 1.
#   OPENBLAS_NUM_THREADS  hilos de OpenBLAS. Por defecto 1.

set -eu

SELF="$0"
case "$SELF" in
    */*) ;;
    *) SELF=$(command -v "$SELF") ;;
esac
if command -v readlink >/dev/null 2>&1; then
    SELF=$(readlink -f "$SELF" 2>/dev/null || printf '%s\n' "$SELF")
fi
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname "$SELF")" && pwd)
LIBS_DIR="$SCRIPT_DIR"

if [ -z "${ASTER_FAKE_ROOT:-}" ]; then
    if [ -d "$LIBS_DIR/../fake_root/data/data/com.diamon.aster/files/usr" ]; then
        ASTER_FAKE_ROOT="$LIBS_DIR/../fake_root"
    else
        echo "ERROR: define ASTER_FAKE_ROOT apuntando a la carpeta fake_root." >&2
        exit 1
    fi
fi

FAKE_USR="$ASTER_FAKE_ROOT/data/data/com.diamon.aster/files/usr"
PY="$LIBS_DIR/python/bin/python3.11"

if [ ! -x "$PY" ]; then
    echo "ERROR: falta el interprete $PY" >&2
    exit 1
fi
if [ ! -d "$FAKE_USR/lib/aster" ]; then
    echo "ERROR: no existe $FAKE_USR/lib/aster" >&2
    exit 1
fi

export RUNASTER_ROOT="$FAKE_USR"
export ASTER_LIBDIR="$FAKE_USR/lib/aster"
export ASTER_DATADIR="$FAKE_USR/share/aster"
export ASTER_LOCALEDIR="$FAKE_USR/share/locale/aster"
export ASTER_ELEMENTSDIR="$FAKE_USR/lib/aster"

# Evita que profile.sh vuelva a imponer las rutas de Termux si algun
# subproceso lo sourcea.
export ASTER_PROFILE_LOADED=1

export LD_LIBRARY_PATH="$FAKE_USR/lib/aster:$FAKE_USR/lib:$LIBS_DIR${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
export PYTHONHOME="$LIBS_DIR/python"
export PYTHONPATH="$FAKE_USR/lib/aster${PYTHONPATH:+:$PYTHONPATH}"
export PYTHONNOUSERSITE=1
export PYTHONDONTWRITEBYTECODE=1
export PATH="$LIBS_DIR/python/bin:$FAKE_USR/bin:/system/bin:/system/xbin${PATH:+:$PATH}"

if [ -z "${ASTER_TMPDIR:-}" ]; then
    ASTER_TMPDIR="${TMPDIR:-$LIBS_DIR/../tmp}"
    mkdir -p "$ASTER_TMPDIR" 2>/dev/null || true
fi
export ASTER_TMPDIR
: "${OMP_NUM_THREADS:=1}"
: "${OPENBLAS_NUM_THREADS:=1}"
export OMP_NUM_THREADS OPENBLAS_NUM_THREADS

exec "$PY" -m run_aster.run_aster_main "$@"

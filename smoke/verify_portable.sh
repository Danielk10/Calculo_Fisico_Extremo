#!/data/data/com.termux/files/usr/bin/bash
# Verifica que Code_Aster arranca usando solo fake_root + libs/.
# El runtime de Code_Aster se ejecuta con env -i y PATH del sistema Android;
# este script solo prepara el caso y revisa el log desde Termux.

set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
FAKE_ROOT="${ASTER_FAKE_ROOT:-$HOME/fake_root}"
FAKE_USR="$FAKE_ROOT/data/data/com.diamon.aster/files/usr"
LAUNCHER="$HERE/libs/run_aster_portable.sh"
SMOKE_EXPORT="${SMOKE_EXPORT:-smoke.export}"

for path in "$FAKE_USR/lib/aster" "$LAUNCHER" "$HERE/smoke/$SMOKE_EXPORT"; do
    if [ ! -e "$path" ]; then
        echo "ERROR: falta $path" >&2
        exit 1
    fi
done

TMP_BASE="${TMPDIR:-/data/data/com.termux/files/usr/tmp}"
WORK="$(mktemp -d "$TMP_BASE/aster-portable.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
cp "$HERE/smoke/smoke.py" "$HERE/smoke/$SMOKE_EXPORT" "$WORK/"
cd "$WORK"

set +e
env -i HOME="$HOME" TMPDIR="$WORK" PATH="/system/bin:/system/xbin" \
    ASTER_FAKE_ROOT="$FAKE_ROOT" ASTER_TMPDIR="$WORK" \
    OMP_NUM_THREADS="${OMP_NUM_THREADS:-1}" \
    OPENBLAS_NUM_THREADS="${OPENBLAS_NUM_THREADS:-1}" \
    "$LAUNCHER" "$SMOKE_EXPORT" > run.log 2>&1
rc=$?
set -e

echo "exit=$rc"
grep -E 'DIAGNOSTIC JOB|EXECUTION_CODE_ASTER_EXIT|not found|error while loading' run.log | tail -20 || true
if [ "$rc" -ne 0 ] || ! grep -q 'DIAGNOSTIC JOB : OK' run.log; then
    echo '=== ultimas lineas ===' >&2
    tail -n 40 run.log >&2
    echo '=== FALLO: el runtime no quedo aislado de Termux ===' >&2
    exit 1
fi
echo '=== RUNTIME PORTATIL VERIFICADO (fake_root + libs) ==='

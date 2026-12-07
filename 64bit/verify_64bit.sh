#!/data/data/com.termux/files/usr/bin/bash
# verify_64bit.sh - verifica la cadena Code_Aster 64-bit (ILP64) de punta a punta.
#
# Comprueba, compilando programas pequenos contra la instalacion:
#   - OpenBLAS ILP64        (sizeof(blasint)=8, USE_64BITINT=1)
#   - MUMPS_INT             (sizeof=8, dmumps_struc%n=64 bits)
#   - SCOTCH_Num            (sizeof=8)
#   - NumPy ILP64           (importa desde fake_root64 y enlaza libopenblas64)
#   - Code_Aster            (MUMPS 64, OpenMP libgomp, sin libomp)
#   - smoke test            (DEBUT/FIN real)
#
# Uso:
#   ./64bit/verify_64bit.sh
#   SMOKE_SKIP=1 ./64bit/verify_64bit.sh
#   ASTER_FAKE_ROOT=/ruta/fake_root64 ./64bit/verify_64bit.sh
#
# No modifica binarios ni la build LP64.

set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

APP_PREFIX="${APP_PREFIX:-/data/data/com.diamon.aster/files/usr}"
TMX_PREFIX="${TMX_PREFIX:-/data/data/com.termux/files/usr}"
if [ -n "${FAKE_USR:-}" ]; then
  :
elif [ -n "${ASTER_FAKE_ROOT:-}" ]; then
  FAKE_USR="$ASTER_FAKE_ROOT$APP_PREFIX"
else
  FAKE_USR="$HOME/fake_root64$APP_PREFIX"
fi
PY="${ASTER_PYTHON:-$TMX_PREFIX/bin/python3.11}"
CC="${CC:-$TMX_PREFIX/bin/clang}"
FC="${FC:-$TMX_PREFIX/bin/gfortran}"
LAUNCHER="${ASTER_LAUNCHER:-$FAKE_USR/bin/run_aster64}"
[ -x "$LAUNCHER" ] || LAUNCHER="$HERE/run_aster64.sh"

fail() { printf 'FALLO: %s\n' "$*" >&2; exit 1; }
ok() { printf 'OK: %s\n' "$*"; }
section() { printf '\n=== %s ===\n' "$*"; }

for path in "$FAKE_USR/lib/aster" "$FAKE_USR/lib" "$FAKE_USR/include"; do
  [ -d "$path" ] || fail "falta $path. Ejecuta los pasos 01-09 en orden."
done
[ -x "$CC" ] || fail "falta clang en $CC"
[ -x "$FC" ] || fail "falta gfortran en $FC"
[ -x "$PY" ] || fail "falta Python 3.11 en $PY"
[ -f "$LAUNCHER" ] || fail "falta el lanzador $LAUNCHER"

WORK="$(mktemp -d "${TMPDIR:-$TMX_PREFIX/tmp}/aster64-verify.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

export LD_LIBRARY_PATH="$FAKE_USR/lib:$FAKE_USR/lib/aster:$TMX_PREFIX/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
CFLAGS_CHECK="-O1 -I$FAKE_USR/include -I$TMX_PREFIX/include"
LDFLAGS_CHECK="-L$FAKE_USR/lib -L$TMX_PREFIX/lib"

check_16k() {
  local file="$1" align count=0
  [ -f "$file" ] || fail "falta $file"
  while read -r align; do
    [ -n "$align" ] || continue
    count=$((count + 1))
    ((align >= 16384)) || fail "$file tiene LOAD con alineacion $align (< 16384)"
  done < <(readelf -lW "$file" | awk '$1 == "LOAD" {print $NF}')
  [ "$count" -gt 0 ] || fail "no hay segmentos LOAD en $file"
  ok "16 KB: $(basename "$file")"
}

section "OpenBLAS ILP64"
cat > "$WORK/check_blas.c" <<'EOF'
#include <stdio.h>
#include <string.h>
#include "cblas.h"
int main(void) {
    const char *cfg = openblas_get_config();
    printf("sizeof(blasint)=%zu\n", sizeof(blasint));
    printf("openblas_get_config=%s\n", cfg);
    return (sizeof(blasint) == 8 && strstr(cfg, "USE_64BITINT=1") != NULL) ? 0 : 1;
}
EOF
"$CC" $CFLAGS_CHECK "$WORK/check_blas.c" -o "$WORK/check_blas" \
  $LDFLAGS_CHECK -lopenblas -lm
"$WORK/check_blas" || fail "OpenBLAS no es ILP64 (blasint != 8 o USE_64BITINT != 1)"
grep -q '^#define OPENBLAS_USE64BITINT 1$' "$FAKE_USR/include/openblas_config.h" \
  || fail "openblas_config.h no define OPENBLAS_USE64BITINT"
check_16k "$FAKE_USR/lib/libopenblas64.so"
readelf -d "$FAKE_USR/lib/libopenblas64.so" | grep -q 'SONAME.*libopenblas64' \
  || fail "libopenblas64.so no tiene SONAME libopenblas64"

section "MUMPS 64-bit"
cat > "$WORK/check_mumps.c" <<'EOF'
#include <stdio.h>
#include "mumps_c_types.h"
int main(void) {
    printf("sizeof(MUMPS_INT)=%zu\n", sizeof(MUMPS_INT));
    printf("sizeof(MUMPS_INT8)=%zu\n", sizeof(MUMPS_INT8));
    return (sizeof(MUMPS_INT) == 8 && sizeof(MUMPS_INT8) == 8) ? 0 : 1;
}
EOF
"$CC" $CFLAGS_CHECK -DINTSIZE64 "$WORK/check_mumps.c" -o "$WORK/check_mumps"
"$WORK/check_mumps" || fail "MUMPS_INT no es de 64 bits"
grep -q 'MUMPS_INT' "$FAKE_USR/include/mumps_c_types.h" \
  || fail "falta mumps_c_types.h"

cat > "$WORK/check_mumps_fint.f90" <<'EOF'
program check_mumps_fint
    implicit none
    include "dmumps_struc.h"
    type(dmumps_struc) :: d
    if (storage_size(d%n) /= 64) stop 1
    if (storage_size(d%nnz) /= 64) stop 2
    print '(a,i0)', "storage_size(d%n)=", storage_size(d%n)
    print '(a,i0)', "storage_size(d%nnz)=", storage_size(d%nnz)
end program check_mumps_fint
EOF
"$FC" -fdefault-integer-8 -I"$FAKE_USR/include" \
  "$WORK/check_mumps_fint.f90" -o "$WORK/check_mumps_fint"
"$WORK/check_mumps_fint" || fail "dmumps_struc no usa enteros de 64 bits"
check_16k "$FAKE_USR/lib/libdmumps.so"
check_16k "$FAKE_USR/lib/libmumps_common.so"
readelf -d "$FAKE_USR/lib/libmumps_common.so" | grep -q 'libopenblas64' \
  || fail "libmumps_common.so no enlaza libopenblas64"

section "SCOTCH 64-bit"
cat > "$WORK/check_scotch.c" <<'EOF'
#include <stdio.h>
#include "scotch.h"
int main(void) {
    printf("sizeof(SCOTCH_Num)=%zu\n", sizeof(SCOTCH_Num));
    printf("sizeof(SCOTCH_Idx)=%zu\n", sizeof(SCOTCH_Idx));
    return (sizeof(SCOTCH_Num) == 8 && sizeof(SCOTCH_Idx) == 8) ? 0 : 1;
}
EOF
"$CC" $CFLAGS_CHECK "$WORK/check_scotch.c" -o "$WORK/check_scotch" \
  $LDFLAGS_CHECK -lscotch -lscotcherr -lz -lm -lpthread
"$WORK/check_scotch" || fail "SCOTCH_Num no es de 64 bits"
check_16k "$FAKE_USR/lib/libscotch.so"

section "METIS 64-bit"
IDXW="$(grep -oE '^#define[[:space:]]+IDXTYPEWIDTH[[:space:]]+[0-9]+' \
  "$FAKE_USR/include/metis.h" | awk '{print $3}' | tail -1 || true)"
[ "$IDXW" = "64" ] || fail "metis.h no tiene IDXTYPEWIDTH=64 (valor: ${IDXW:-?})"
grep -q 'NOT THE ORIGINAL INCLUDE FILE' "$FAKE_USR/include/metis.h" \
  && fail "metis.h es el de compatibilidad de SCOTCH"
ok "metis.h IDXTYPEWIDTH=64"
check_16k "$FAKE_USR/lib/libmetis.so"

section "NumPy ILP64"
PYOUT="$(
  PYTHONPATH="$FAKE_USR/lib/python3.11/site-packages" PYTHONNOUSERSITE=1 \
  "$PY" - <<'PY'
import contextlib
import io
import numpy as np

buf = io.StringIO()
with contextlib.redirect_stdout(buf):
    np.show_config()
cfg = buf.getvalue()

a = np.arange(9.0).reshape(3, 3)
if not np.allclose(a @ np.eye(3), a):
    raise SystemExit("np.dot fallo")

print("NUMPY_FILE=" + np.__file__)
print("NUMPY_VERSION=" + np.__version__)
print("NUMPY_ILP64=" + str("USE_64BITINT=1" in cfg or "openblas64" in cfg).lower())
PY
)" || fail "NumPy ILP64 no importa"
printf '%s\n' "$PYOUT"
case "$PYOUT" in
  *"NUMPY_FILE=$FAKE_USR/lib/python3.11/site-packages"*) ;;
  *) fail "NumPy no se importo desde fake_root64" ;;
esac
case "$PYOUT" in
  *"NUMPY_ILP64=true"*) ;;
  *) fail "NumPy no reporta USE_64BITINT/openblas64" ;;
esac
MULTI="$(find "$FAKE_USR/lib/python3.11/site-packages/numpy" \
  -name '_multiarray_umath*.so' | head -n 1)"
[ -n "$MULTI" ] || fail "no se encontro _multiarray_umath*.so"
readelf -d "$MULTI" | grep -q 'libopenblas64' \
  || fail "NumPy no enlaza libopenblas64"

section "Code_Aster 64-bit"
for lib in libaster.so libbibfor.so libbibc.so libbibcxx.so; do
  [ -f "$FAKE_USR/lib/aster/$lib" ] || fail "falta $FAKE_USR/lib/aster/$lib"
done
nm -D "$FAKE_USR/lib/aster/libbibfor.so" | grep -q ' T GOMP_parallel$' \
  || fail "libbibfor.so no contiene GOMP_parallel (OpenMP Fortran)"
if readelf -d "$FAKE_USR/lib/aster/libaster.so" | grep -qi 'libomp'; then
  fail "libaster.so depende de libomp; se esperaba solo libgomp"
fi
if readelf -d "$FAKE_USR/lib/aster/libaster.so" | grep -qi 'libdmumps'; then
  ok "libaster.so enlaza libdmumps"
else
  fail "libaster.so no enlaza libdmumps"
fi
check_16k "$FAKE_USR/lib/aster/libbibfor.so"
check_16k "$FAKE_USR/lib/aster/libaster.so"

"$LAUNCHER" --version > "$WORK/version.log" 2>&1 \
  || fail "run_aster64 --version fallo"
grep -q 'code_aster' "$WORK/version.log" \
  || fail "run_aster64 --version no reporta code_aster"
sed -n '1,5p' "$WORK/version.log"

if [ "${SMOKE_SKIP:-0}" = "1" ]; then
  section "Smoke test (omitido: SMOKE_SKIP=1)"
else
  section "Smoke test DEBUT/FIN"
  cat > "$WORK/smoke.py" <<'EOF'
from code_aster.Commands import DEBUT, FIN

DEBUT()
FIN()
EOF
  cat > "$WORK/smoke.export" <<'EOF'
P time_limit 300
P memory_limit 1024
P ncpus 1
P mpi_nbcpu 1
P mpi_nbnoeud 1

F comm smoke.py D 1
EOF
  (
    cd "$WORK"
    ASTER_TMPDIR="$WORK" OMP_NUM_THREADS=1 OPENBLAS_NUM_THREADS=1 \
      "$LAUNCHER" smoke.export > run.log 2>&1
  ) || true
  if ! grep -q 'DIAGNOSTIC JOB : OK' "$WORK/run.log"; then
    echo '--- ultimas lineas del smoke ---' >&2
    tail -n 60 "$WORK/run.log" >&2 || true
    fail "el smoke test no termino con DIAGNOSTIC JOB : OK"
  fi
  ok "smoke test DEBUT/FIN"
fi

section "Resumen"
echo "Code_Aster 64-bit verificado en $FAKE_USR"
echo "Lanzador: $LAUNCHER"
echo "Todos los chequeos pasaron."

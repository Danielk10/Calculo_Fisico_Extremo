#!/data/data/com.termux/files/usr/bin/bash
set -euo pipefail

# Verificacion final de la instalacion secuencial de Code_Aster 15.5.0.
# Uso: ./verify_install.sh

APP_PREFIX="${APP_PREFIX:-/data/data/com.diamon.aster/files/usr}"
DESTDIR="${DESTDIR:-$HOME/fake_root}"
FAKE_USR="${FAKE_USR:-$DESTDIR$APP_PREFIX}"
BOOST_LIB_DIR="${BOOST_LIB_DIR:-$HOME/aster-deps/boost/lib}"
TMX_PREFIX="${TMX_PREFIX:-/data/data/com.termux/files/usr}"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

export LD_LIBRARY_PATH="$FAKE_USR/lib/aster:$FAKE_USR/lib:$BOOST_LIB_DIR:$TMX_PREFIX/lib"
export PYTHONPATH="$FAKE_USR/lib/aster:$FAKE_USR/lib/python3.11/site-packages:$TMX_PREFIX/lib/python3.11/site-packages"
export PATH="$FAKE_USR/bin:$TMX_PREFIX/bin:$PATH"

fail() { echo "FALLO: $*" >&2; exit 1; }
ok()   { echo "OK: $*"; }

echo "=== 1. Binarios y librerias ==="
for f in "$FAKE_USR/bin/run_aster" \
         "$FAKE_USR/lib/aster/libaster.so" \
         "$FAKE_USR/lib/aster/libbibfor.so" \
         "$FAKE_USR/lib/aster/libbibcxx.so" \
         "$FAKE_USR/lib/aster/libbibc.so"; do
  [ -f "$f" ] || fail "falta $f"
  ok "$f"
done

echo "=== 2. Shebang de run_aster ==="
[ "$(head -1 "$FAKE_USR/bin/run_aster")" = '#!/data/data/com.termux/files/usr/bin/bash' ] \
  || fail "shebang incorrecto en run_aster"
ok "shebang Termux"

echo "=== 3. Simbolos MUMPS ==="
for sym in mumps_metis_kway_64_ mumps_scotch_64_ mumps_pordf_ mumps_pordf_wnd_; do
  nm -D "$FAKE_USR/lib/libmumps_common.so" | grep " T $sym$" >/dev/null \
    || fail "falta $sym en libmumps_common.so"
  ok "$sym"
done

echo "=== 4. Dependencias resueltas ==="
for lib in "$FAKE_USR/lib/aster/libaster.so" \
           "$FAKE_USR/lib/aster/libbibfor.so" \
           "$FAKE_USR/lib/libmumps_common.so"; do
  missing="$(ldd "$lib" 2>/dev/null | grep 'not found' || true)"
  [ -z "$missing" ] || fail "$lib tiene dependencias sin resolver: $missing"
  ok "$(basename "$lib") sin dependencias rotas"
done

echo "=== 5. Alineacion 16 KB ==="
for lib in "$FAKE_USR/lib/aster/libaster.so" \
           "$FAKE_USR/lib/aster/libbibfor.so" \
           "$FAKE_USR/lib/aster/libbibcxx.so" \
           "$FAKE_USR/lib/aster/libbibc.so"; do
  while read -r align; do
    [ -n "$align" ] || continue
    (( align >= 16384 )) || fail "$lib con LOAD align $align < 16384"
  done < <(readelf -lW "$lib" | awk '$1 == "LOAD" {print $NF}')
  ok "$(basename "$lib") alineado a 16 KB"
done

echo "=== 6. Version de Code_Aster ==="
"$FAKE_USR/bin/run_aster" --version

echo "=== 7. Smoke test ==="
WORK="$(mktemp -d "$TMX_PREFIX/tmp/aster-smoke.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
cp "$SCRIPT_DIR/smoke.py" "$WORK/"
cp "$SCRIPT_DIR/smoke.export" "$WORK/"
cd "$WORK"
"$FAKE_USR/bin/run_aster" smoke.export
ok "smoke test completado"

echo
echo "=== INSTALACION VERIFICADA ==="

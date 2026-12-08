#!/data/data/com.termux/files/usr/bin/bash
# 06 - SCOTCH 6.0.4 secuencial con SCOTCH_Num de 64 bits.
#
# Se compila desde cero con -DINTSIZE64 -DIDXSIZE64 y se instala en fake_root64.
# No se reutiliza libscotch.so de fake_root ni de Termux.

set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# --- Configuracion 64-bit (inline: este script es autosuficiente) ---
export APP_PREFIX="${APP_PREFIX:-/data/data/com.diamon.aster/files/usr}"
export DESTDIR="${DESTDIR:-${DEST_DIR:-$HOME/fake_root64}}"
export FAKE_USR="${FAKE_USR:-$DESTDIR$APP_PREFIX}"
export TMX_PREFIX="${TMX_PREFIX:-/data/data/com.termux/files/usr}"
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
    "$FAKE_USR/include_seq" \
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
check_disk_space 2 || true

SCOTCH_VERSION="6.0.4"
SCOTCH_COMMIT="357ab97e9827"
SRC="$SRC64/scotch-${SCOTCH_VERSION}"
BUILD_LIB="$SRC/lib"

need_cmd hg make clang bison flex llvm-ar llvm-ranlib readelf

log "SCOTCH ${SCOTCH_VERSION} (commit ${SCOTCH_COMMIT}) -> $FAKE_USR"
rm -rf "$SRC"
hg clone -u "$SCOTCH_COMMIT" http://hg.code.sf.net/p/prereq/scotch "$SRC"

ACTUAL_COMMIT="$(hg -R "$SRC" id -i | sed 's/+$//')"
[ "$ACTUAL_COMMIT" = "$SCOTCH_COMMIT" ] \
  || die "Commit inesperado de SCOTCH: $ACTUAL_COMMIT (esperado $SCOTCH_COMMIT)."

cd "$SRC/src" || die "No se pudo entrar en $SRC/src"

# SCOTCH 6.0.4 define SCOTCH_randomProc en library_random.c pero olvida
# declararlo en scotch.h. Clang 21 rechaza la declaracion implicita.
sed -i '/void[[:space:]]*SCOTCH_randomSeed/a void                        SCOTCH_randomProc  (int);' libscotch/scotch.h
grep -q 'SCOTCH_randomProc' libscotch/scotch.h \
  || die "No se pudo parchear scotch.h con SCOTCH_randomProc."

log "Configurando SCOTCH secuencial en 64 bits"
cat > Makefile.inc <<EOF
EXE =
LIB = .a
OBJ = .o

MAKE = make
AR = $TMX_PREFIX/bin/llvm-ar
ARFLAGS = -ruv
CAT = cat
CCS = $TMX_PREFIX/bin/clang
CCP = $TMX_PREFIX/bin/clang
CCD = $TMX_PREFIX/bin/clang
CFLAGS = -fPIC -O2 -ffile-prefix-map=$DESTDIR= -DINTSIZE64 -DIDXSIZE64 -DCOMMON_FILE_COMPRESS_GZ -DCOMMON_RANDOM_FIXED_SEED -DSCOTCH_RENAME -DSCOTCH_PTHREAD -Drestrict=__restrict -DCOMMON_PTHREAD -I$FAKE_USR/include -I$TMX_PREFIX/include
CLIBFLAGS =
LDFLAGS = -lz -lm -lpthread

CP = cp
LEX = flex -Pscotchyy -olex.yy.c
LN = ln
MKDIR = mkdir -p
MV = mv
RANLIB = $TMX_PREFIX/bin/llvm-ranlib
YACC = bison -pscotchyy -y -b y
EOF

log "Compilando SCOTCH y ESMUMPS"
make scotch esmumps -j"$JOBS"

log "Transformando bibliotecas estaticas en compartidas"
cd "$BUILD_LIB" || die "No se pudo entrar en $BUILD_LIB"

convert_to_so() {
  local libname="$1"
  local deps="$2"

  if [ ! -f "${libname}.a" ]; then
    die "No se genero ${libname}.a."
  fi

  echo " -> ${libname}.so"
  rm -rf "tmp_${libname}"
  mkdir -p "tmp_${libname}"
  (cd "tmp_${libname}" && llvm-ar x "../${libname}.a")
  "$TMX_PREFIX/bin/clang" $SHARED_LDFLAGS \
    -o "${libname}.so" tmp_${libname}/*.o $deps
  rm -rf "tmp_${libname}"
}

export SHARED_LDFLAGS="-Wl,-z,max-page-size=16384 -Wl,-z,common-page-size=16384 -shared -L$FAKE_USR/lib -L$TMX_PREFIX/lib -landroid-shmem -landroid-posix-semaphore -lpthread -lz -lm"

convert_to_so libscotcherr ""
convert_to_so libscotcherrexit ""
convert_to_so libscotch "-L. -lscotcherr"
convert_to_so libesmumps "-L. -lscotch -lscotcherr"

log "Instalando SCOTCH en fake_root64"
cd "$SRC/src" || die "No se pudo volver a $SRC/src"

for h in ../include/*.h; do
  base="$(basename "$h")"
  if [ "$base" = "metis.h" ]; then
    echo "Saltando metis.h de compatibilidad de SCOTCH."
    continue
  fi
  cp -f "$h" "$FAKE_USR/include/"
done

mkdir -p "$FAKE_USR/include/scotch-metis-compat"
if [ -f "../include/metis.h" ]; then
  cp -f "../include/metis.h" "$FAKE_USR/include/scotch-metis-compat/metis.h"
fi

cp -f ../lib/*.so "$FAKE_USR/lib/"

need_file "$FAKE_USR/include/scotch.h"
need_file "$FAKE_USR/lib/libscotch.so"
need_file "$FAKE_USR/lib/libesmumps.so"

if grep -q "NOT THE ORIGINAL INCLUDE FILE" "$FAKE_USR/include/metis.h" 2>/dev/null; then
  die "metis.h real fue sobrescrito por el de compatibilidad de SCOTCH."
fi

check_elf_16k "$FAKE_USR/lib/libscotch.so"
readelf -d "$FAKE_USR/lib/libscotch.so" | grep NEEDED || true

log "Verificando SCOTCH_Num en 64 bits"
cat > "$DEPS64/check_scotch_num.c" <<'EOC'
#include <stdio.h>
#include "scotch.h"
int main(void) {
    printf("sizeof(SCOTCH_Num)=%zu bytes (%zu bits)\n", sizeof(SCOTCH_Num), sizeof(SCOTCH_Num) * 8);
    printf("sizeof(SCOTCH_Idx)=%zu bytes (%zu bits)\n", sizeof(SCOTCH_Idx), sizeof(SCOTCH_Idx) * 8);
    return (sizeof(SCOTCH_Num) == 8) ? 0 : 1;
}
EOC

"$TMX_PREFIX/bin/clang" -I"$FAKE_USR/include" -I"$TMX_PREFIX/include" \
  "$DEPS64/check_scotch_num.c" -o "$DEPS64/check_scotch_num" \
  -L"$FAKE_USR/lib" -lscotch -lscotcherr -lz -lm -lpthread

export LD_LIBRARY_PATH="$FAKE_USR/lib:$TMX_PREFIX/lib:${LD_LIBRARY_PATH:-}"

if "$DEPS64/check_scotch_num"; then
  echo "OK: SCOTCH_Num confirmado en 64 bits."
else
  die "SCOTCH_Num no quedo en 64 bits."
fi

rm -f "$DEPS64/check_scotch_num" "$DEPS64/check_scotch_num.c"

cleanup_source "$SRC"

log "SCOTCH ${SCOTCH_VERSION} 64-bit instalado y verificado en $FAKE_USR"
echo "Siguiente paso: ./64bit/07_mumps_64.sh"

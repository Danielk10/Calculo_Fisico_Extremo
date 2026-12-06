#!/data/data/com.termux/files/usr/bin/bash
set -euo pipefail

# ---------- Configuracion autocontenida ----------
# Este script se puede ejecutar solo; no depende de otros scripts.
# Respeta el orden de la cadena secuencial:
#   OpenBLAS -> Boost -> NumPy -> HDF5 -> METIS -> SCOTCH -> MUMPS -> MED -> Code_Aster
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

# SCOTCH 6.0.4 secuencial, fijado al tag/commit verificado.
SCOTCH_VERSION="6.0.4"
SCOTCH_COMMIT="357ab97e9827"
SRC="$HOME/scotch-${SCOTCH_VERSION}"
BUILD_LIB="$SRC/lib"

need_cmd hg make clang bison flex llvm-ar llvm-ranlib readelf

mkdir -p "$FAKE_USR/include" "$FAKE_USR/lib" "$FAKE_USR/bin"

log "Descargando SCOTCH ${SCOTCH_VERSION} (commit ${SCOTCH_COMMIT})"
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

log "Instalando SCOTCH en fake_root"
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
cat > "$HOME/check_scotch_num.c" <<'EOC'
#include <stdio.h>
#include "scotch.h"
int main(void) {
    printf("sizeof(SCOTCH_Num)=%zu bytes (%zu bits)\n", sizeof(SCOTCH_Num), sizeof(SCOTCH_Num) * 8);
    printf("sizeof(SCOTCH_Idx)=%zu bytes (%zu bits)\n", sizeof(SCOTCH_Idx), sizeof(SCOTCH_Idx) * 8);
    return (sizeof(SCOTCH_Num) == 8) ? 0 : 1;
}
EOC

"$TMX_PREFIX/bin/clang" -I"$FAKE_USR/include" -I"$TMX_PREFIX/include" \
  "$HOME/check_scotch_num.c" -o "$HOME/check_scotch_num" \
  -L"$FAKE_USR/lib" -lscotch -lscotcherr -lz -lm -lpthread

export LD_LIBRARY_PATH="$FAKE_USR/lib:$TMX_PREFIX/lib:${LD_LIBRARY_PATH:-}"

if "$HOME/check_scotch_num"; then
  echo "OK: SCOTCH_Num confirmado en 64 bits."
else
  die "SCOTCH_Num no quedo en 64 bits."
fi

rm -f "$HOME/check_scotch_num" "$HOME/check_scotch_num.c"

log "SCOTCH ${SCOTCH_VERSION} instalado y verificado"

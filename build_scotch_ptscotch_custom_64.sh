#!/data/data/com.termux/files/usr/bin/bash
set -euo pipefail

# ---------- Configuracion autocontenida ----------
# Herramienta opcional de la cadena LP64 (MPI/paralela). No forma parte de los
# 9 pasos secuenciales y nunca debe escribir en fake_root64.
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

case "$DESTDIR" in
  *fake_root64*)
    die "DESTDIR=$DESTDIR es la cadena ILP64. Este script es para fake_root (LP64)."
    ;;
esac

cd "$HOME" || exit 1

mkdir -p "$FAKE_USR/include" "$FAKE_USR/lib" "$FAKE_USR/bin"

# No se ejecuta "pkg update": puede degradar GCC 16.
need_cmd hg make clang pkg-config readelf flex bison
need_file "$TMX_PREFIX/lib/libandroid-shmem.so"
need_file "$TMX_PREFIX/lib/libandroid-posix-semaphore.so"
need_file "$FAKE_USR/bin/mpicc"
need_file "$FAKE_USR/lib/libmetis.so"
need_file "$FAKE_USR/include/metis.h"

export PATH="$FAKE_USR/bin:$TMX_PREFIX/bin:$PATH"
export LD_LIBRARY_PATH="$FAKE_USR/lib:$TMX_PREFIX/lib:${LD_LIBRARY_PATH:-}"

# Variables OPAL para los wrappers de Open MPI en fake_root.
export OPAL_DESTDIR="$DESTDIR"
export OPAL_PREFIX="$APP_PREFIX"
export OPAL_INCLUDEDIR="$FAKE_USR/include"

export CC="$FAKE_USR/bin/mpicc"
export CXX="$FAKE_USR/bin/mpic++"
export AR="${AR:-llvm-ar}"
export RANLIB="${RANLIB:-llvm-ranlib}"

log "Verificando que METIS real este instalado (no debe sobrescribirse)"
if grep -q "NOT THE ORIGINAL INCLUDE FILE" "$FAKE_USR/include/metis.h" 2>/dev/null; then
  die "metis.h es el de compatibilidad de Scotch, no el METIS real de 64 bits."
fi
grep -E "^#define[[:space:]]+IDXTYPEWIDTH[[:space:]]+64" "$FAKE_USR/include/metis.h" >/dev/null \
  || die "metis.h no tiene IDXTYPEWIDTH=64."

export CPPFLAGS="-I$FAKE_USR/include -I$TMX_PREFIX/include"

# -DINTSIZE64 controla SCOTCH_Num (el tipo que ven MUMPS/ParMETIS).
# -DIDXSIZE64 deja SCOTCH_Idx tambien en 64 bits, coherente con METIS/ParMETIS.
export COMMON_CFLAGS="-fPIC -O2 -ffile-prefix-map=$DESTDIR= -DINTSIZE64 -DIDXSIZE64 -DCOMMON_FILE_COMPRESS_GZ -DCOMMON_RANDOM_FIXED_SEED -DSCOTCH_RENAME -DSCOTCH_PTHREAD -Drestrict=__restrict -DCOMMON_PTHREAD $CPPFLAGS"
export CFLAGS="$COMMON_CFLAGS -Wno-error=implicit-function-declaration"

export SHARED_LDFLAGS="-fuse-ld=lld -Wl,-z,max-page-size=16384 -Wl,-z,common-page-size=16384 -shared -L$FAKE_USR/lib -L$TMX_PREFIX/lib -landroid-shmem -landroid-posix-semaphore -lpthread -lz -lm"

VER="${SCOTCH_VERSION:-6.0.4}"
SCOTCH_REV="${SCOTCH_REV:-357ab97e9827}"
SRC="$HOME/scotch-${VER}"

log "Descargando Scotch/PT-Scotch $VER (revision $SCOTCH_REV)"
rm -rf "$SRC"
hg clone -u "$SCOTCH_REV" http://hg.code.sf.net/p/prereq/scotch "$SRC"

cd "$SRC" || exit 1
ACTUAL_REV="$(hg id -i | sed 's/+$//')"
case "$ACTUAL_REV" in
  "$SCOTCH_REV"*) ;;
  *) die "Scotch quedo en $ACTUAL_REV, se esperaba $SCOTCH_REV." ;;
esac
log "Revision de Scotch verificada: $ACTUAL_REV"

cd "$SRC/src" || exit 1

log "Parche Bionic: deshabilitar backtrace/execinfo si common.c lo usa"
if [ -f "libscotch/common.c" ] && grep -q "execinfo.h" libscotch/common.c; then
  sed -i 's/#include <execinfo.h>/\/* execinfo.h deshabilitado para Bionic *\//' libscotch/common.c
  sed -i 's/backtrace(/\/\/backtrace(/g' libscotch/common.c
fi

log "Configurando Makefile.inc para generar archivos .a"
cat <<EOF > Makefile.inc
EXE =
LIB = .a
OBJ = .o

MAKE = make
AR = $AR
ARFLAGS = -ruv
CAT = cat
CCS = $CC
CCP = $CC
CCD = $CC
CFLAGS = $CFLAGS
CLIBFLAGS =
LDFLAGS = -lz -lm -lpthread

CP = cp
LEX = flex -Pscotchyy -olex.yy.c
LN = ln
MKDIR = mkdir -p
MV = mv
RANLIB = $RANLIB
YACC = bison -pscotchyy -y -b y
EOF

log "Compilando Scotch secuencial y ESMUMPS"
make scotch esmumps -j"$JOBS"

log "Compilando PT-Scotch paralelo y PT-ESMUMPS"
make ptscotch ptesmumps -j"$JOBS"

log "Reempaquetando archivos .a en .so dinamicos"
cd ../lib || exit 1

convert_to_so() {
    local libname="$1"
    local deps="$2"
    if [ ! -f "${libname}.a" ]; then
      die "No se encontro ${libname}.a. Algo fallo en make."
    fi
    echo " -> Creando ${libname}.so"
    mkdir -p "tmp_${libname}"
    (cd "tmp_${libname}" && "$AR" x "../${libname}.a")
    $CC $SHARED_LDFLAGS -o "${libname}.so" tmp_${libname}/*.o $deps
    rm -rf "tmp_${libname}"
}

convert_to_so libscotcherr ""
convert_to_so libscotcherrexit ""
convert_to_so libscotch "-L. -lscotcherr"
convert_to_so libesmumps "-L. -lscotch -lscotcherr"

convert_to_so libptscotcherr ""
convert_to_so libptscotcherrexit ""
convert_to_so libptscotch "-L. -lscotch -lptscotcherr"
convert_to_so libptesmumps "-L. -lptscotch -lptscotcherr -lesmumps -lscotch -lscotcherr"

log "Instalando librerias y headers en fake_root"
cd ../src || exit 1

# Excluir el metis.h de compatibilidad de Scotch para no sobrescribir el real.
for h in ../include/*.h; do
  base="$(basename "$h")"
  if [ "$base" = "metis.h" ]; then
    echo "SALTANDO metis.h de compatibilidad de Scotch (no sobrescribe el METIS real)"
    continue
  fi
  cp -f "$h" "$FAKE_USR/include/"
done

mkdir -p "$FAKE_USR/include/scotch-metis-compat"
if [ -f "../include/metis.h" ]; then
  cp -f "../include/metis.h" "$FAKE_USR/include/scotch-metis-compat/metis.h"
fi

cp -r ../lib/*.so "$FAKE_USR/lib/"

log "Bibliotecas Scotch/PT-Scotch instaladas"
ls -lh "$FAKE_USR/lib/"*scotch* "$FAKE_USR/lib/"*esmumps* || true

log "Verificando que metis.h REAL siga intacto"
if [ -f "$FAKE_USR/include/metis.h" ]; then
  if grep -q "NOT THE ORIGINAL INCLUDE FILE" "$FAKE_USR/include/metis.h"; then
    die "metis.h fue sobrescrito por el de compatibilidad de Scotch."
  fi
  grep -E "^#define[[:space:]]+IDXTYPEWIDTH" "$FAKE_USR/include/metis.h" || warn "metis.h no tiene IDXTYPEWIDTH definido."
  log "metis.h real permanece intacto."
fi

log "Dependencias de libptscotch.so"
if [ -f "$FAKE_USR/lib/libptscotch.so" ]; then
    readelf -d "$FAKE_USR/lib/libptscotch.so" | grep NEEDED || true
fi

log "Alineacion 16KB"
if [ -f "$FAKE_USR/lib/libptscotch.so" ]; then
    readelf -l "$FAKE_USR/lib/libptscotch.so" | grep LOAD || true
fi

log "Verificacion final: Scotch/PT-Scotch en enteros de 64 bits"
grep -E "^#define[[:space:]]+(SCOTCH_Num|SCOTCH_Idx)" "$FAKE_USR/include/scotch.h" || true

cat > "$HOME/check_scotch_num.c" <<'EOC'
#include <stdio.h>
#include "scotch.h"
int main(void) {
    printf("sizeof(SCOTCH_Num)=%zu bytes (%zu bits)\n", sizeof(SCOTCH_Num), sizeof(SCOTCH_Num)*8);
    printf("sizeof(SCOTCH_Idx)=%zu bytes (%zu bits)\n", sizeof(SCOTCH_Idx), sizeof(SCOTCH_Idx)*8);
    return (sizeof(SCOTCH_Num) == 8) ? 0 : 1;
}
EOC

"$CC" -I"$FAKE_USR/include" -I"$TMX_PREFIX/include" "$HOME/check_scotch_num.c" \
  -o "$HOME/check_scotch_num" -L"$FAKE_USR/lib" -lscotch -lscotcherr -lz -lm -lpthread

if "$HOME/check_scotch_num"; then
  log "SCOTCH_Num confirmado en 64 bits"
else
  die "SCOTCH_Num NO quedo en 64 bits. Revisa CFLAGS (-DINTSIZE64)."
fi

rm -f "$HOME/check_scotch_num" "$HOME/check_scotch_num.c"

log "Scotch y PT-Scotch compilados y verificados en 64 bits"

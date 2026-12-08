#!/data/data/com.termux/files/usr/bin/bash
set -euo pipefail

# ---------- Configuracion autocontenida ----------
# Este script se puede ejecutar solo; no depende de otros scripts.
# Respeta el orden de la cadena secuencial:
#   OpenBLAS -> Boost -> NumPy -> HDF5 -> METIS -> SCOTCH -> MUMPS -> MED -> Code_Aster
# Si el build se interrumpe, se puede reanudar sin perder lo compilado con:
#   RESUME=1 JOBS=$(nproc) ./build_mumps_custom_sequential.sh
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

# MUMPS secuencial (libseq), rama for_aster fijada al commit verificado.
#
# La rama for_aster de MUMPS 5.2.1 declara la interfaz Fortran con
# INTEGER(4) explicito (dmumps_struc.h). Por eso se compila con enteros de
# 32 bits y Code_Aster debe usar ASTER_MUMPS_INT_SIZE=4. El campo NNZ y
# MUMPS_INT8 siguen siendo de 64 bits para indices grandes.
MUMPS_COMMIT="768dcb88317b"
SRC="$HOME/mumps-aster"

need_cmd hg make clang gfortran llvm-ar llvm-ranlib readelf

mkdir -p "$FAKE_USR/include" "$FAKE_USR/include_seq" "$FAKE_USR/lib" "$FAKE_USR/bin"

log "Verificando dependencias numericas"
need_file "$FAKE_USR/include/metis.h"
need_file "$FAKE_USR/lib/libmetis.so"
need_file "$FAKE_USR/lib/libscotch.so"
need_file "$FAKE_USR/lib/libesmumps.so"
need_file "$FAKE_USR/lib/libopenblas.so"

if grep -q "NOT THE ORIGINAL INCLUDE FILE" "$FAKE_USR/include/metis.h" 2>/dev/null; then
  die "metis.h es el de compatibilidad de SCOTCH, no el real."
fi

IDXW="$(grep -oE '^#define[[:space:]]+IDXTYPEWIDTH[[:space:]]+[0-9]+' "$FAKE_USR/include/metis.h" | awk '{print $3}' | tail -1 || true)"
[ "$IDXW" = "64" ] || die "METIS no esta en IDXTYPEWIDTH=64 (valor: ${IDXW:-desconocido})."

if [ "${RESUME:-0}" = "1" ] && [ -d "$SRC/.hg" ]; then
  ACTUAL_COMMIT="$(hg -R "$SRC" id -i 2>/dev/null | sed 's/+$//' || true)"
  if [ "$ACTUAL_COMMIT" = "$MUMPS_COMMIT" ]; then
    log "RESUME=1: reutilizando fuente MUMPS existente en $SRC"
  else
    log "RESUME=1 pero el commit no coincide; se vuelve a clonar"
    rm -rf "$SRC"
    hg clone -b for_aster -u "$MUMPS_COMMIT" \
      http://hg.code.sf.net/p/prereq/mumps "$SRC"
  fi
else
  log "Descargando MUMPS (rama for_aster, commit ${MUMPS_COMMIT})"
  rm -rf "$SRC"
  hg clone -b for_aster -u "$MUMPS_COMMIT" \
    http://hg.code.sf.net/p/prereq/mumps "$SRC"
fi

ACTUAL_COMMIT="$(hg -R "$SRC" id -i | sed 's/+$//')"
[ "$ACTUAL_COMMIT" = "$MUMPS_COMMIT" ] \
  || die "Commit inesperado de MUMPS: $ACTUAL_COMMIT (esperado $MUMPS_COMMIT)."

cd "$SRC" || die "No se pudo entrar en $SRC"

MUMPS_VERSION_RAW="$(tr -d '\r' < "$SRC/VERSION" 2>/dev/null | head -n 1 || true)"
[ -n "$MUMPS_VERSION_RAW" ] || die "No se pudo leer $SRC/VERSION."
MUMPS_VERSION_CLEAN="$(printf '%s\n' "$MUMPS_VERSION_RAW" | sed -E 's/^MUMPS[[:space:]]+//; s/[[:space:]]+$//')"
echo "Version MUMPS: $MUMPS_VERSION_CLEAN"

export CC="$TMX_PREFIX/bin/clang"
export FC="$TMX_PREFIX/bin/gfortran"
export FL="$TMX_PREFIX/bin/gfortran"
export AR="llvm-ar"
export ARFLAGS="vr"
export RANLIB="llvm-ranlib"

# libseq primero: evita que gfortran tome el mpif.h de OpenMPI de Termux,
# que referencia cabeceras mpif-config.h no instaladas.
export CPPFLAGS="-I$SRC/libseq -I$FAKE_USR/include -I$TMX_PREFIX/include"
export OPTC="-fPIC -O2 -ffile-prefix-map=$DESTDIR= -Wno-error=implicit-function-declaration -Wno-format -Wno-absolute-value $CPPFLAGS"
# -fallow-argument-mismatch sigue siendo necesario con gfortran 16 para libseq.
# No se usa -fdefault-integer-8: la interfaz Fortran de for_aster es INTEGER(4).
export OPTF="-fPIC -O2 -ffile-prefix-map=$DESTDIR= -cpp -fallow-argument-mismatch -w $CPPFLAGS"
export SHARED_LDFLAGS="-Wl,-z,max-page-size=16384 -Wl,-z,common-page-size=16384 -shared -L$FAKE_USR/lib -L$TMX_PREFIX/lib -lpthread -lm"

log "Configurando Makefile.inc secuencial"
rm -f Makefile.inc
{
  echo 'LPORDDIR    = $(topdir)/PORD'
  echo 'IPORD       = -I$(LPORDDIR)/include'
  echo 'LPORD       = -L$(LPORDDIR)/lib -lpord'
  echo "IMETIS      = -I$FAKE_USR/include"
  echo "LMETIS      = -L$FAKE_USR/lib -lmetis"
  echo "ISCOTCH     = -I$FAKE_USR/include"
  echo "LSCOTCH     = -L$FAKE_USR/lib -lesmumps -lscotch -lscotcherr"
  echo "ORDERINGSF  = -Dmetis -Dpord -Dscotch"
  # Los archivos .c de MUMPS usan ORDERINGSC, no ORDERINGSF. Sin esta linea
  # los wrappers de METIS/SCOTCH/PORD se compilan vacios y libmumps_common.so
  # queda con simbolos indefinidos (mumps_metis_kway_64_, mumps_scotch_64_, ...).
  echo "ORDERINGSC  = -Dmetis -Dpord -Dscotch"
  # Las reglas de compilacion usan IORDERINGSF/IORDERINGSC para los -I de
  # METIS, PORD y SCOTCH. Sin IORDERINGSC, mumps_pord.c no encuentra space.h.
  echo 'IORDERINGSF = $(ISCOTCH)'
  echo 'IORDERINGSC = $(IMETIS) $(IPORD) $(ISCOTCH)'
  echo "CDEFS       = -DAdd_"
  echo "CC          = $CC"
  echo "OPTC        = $OPTC"
  echo "FC          = $FC"
  echo "FL          = $FL"
  echo "OPTF        = $OPTF"
  echo "OPTL        = -O2"
  echo "INCPAR      ="
  echo "LIBPAR      ="
  echo 'INCSEQ      = -I$(topdir)/libseq'
  echo 'LIBSEQ      = -L$(topdir)/libseq -lmpiseq'
  echo "LIBSEQNEEDED = libseqneeded"
  echo "LIBBLAS     = -L$FAKE_USR/lib -lopenblas"
  echo "LIBOTHERS   = -lpthread"
  echo "AR          = $AR $ARFLAGS "
  echo "RANLIB      = $RANLIB"
  echo "OUTC        = -o "
  echo "OUTF        = -o "
  echo "RM          = rm -f"
  echo "LIBEXT      = .a"
} >> Makefile.inc

cat Makefile.inc

if [ "${RESUME:-0}" = "1" ]; then
  log "RESUME=1: se conservan los objetos ya compilados"
else
  log "Limpiando restos de compilaciones anteriores"
  make clean 2>/dev/null || true
  find "$SRC" -name "*.mod" -delete 2>/dev/null || true
  find "$SRC" -name "*.o" -delete 2>/dev/null || true
  find "$SRC" -name "*.a" -delete 2>/dev/null || true
fi

log "Compilando PORD"
cd PORD/lib || die "No se pudo entrar en PORD/lib."
for file in *.c; do
  echo "Compilando $file..."
  "$CC" -I../include $OPTC -c "$file" -o "${file%.c}.o"
done

"$AR" "$ARFLAGS" libpord.a *.o
"$RANLIB" libpord.a
cd ../../

mkdir -p lib
cp PORD/lib/libpord.a lib/libpord.a

log "Compilando MUMPS (d, z, s, c)"
make d -j"$JOBS"
make z -j"$JOBS"
make s -j"$JOBS"
make c -j"$JOBS"

need_file "$SRC/libseq/libmpiseq.a"

log "Transformando bibliotecas estaticas en compartidas"
cd lib || die "No se pudo entrar en $SRC/lib."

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
  "$FC" $SHARED_LDFLAGS -o "${libname}.so" tmp_${libname}/*.o $deps
  rm -rf "tmp_${libname}"
}

convert_to_so libpord ""
convert_to_so libmumps_common "-L. -lpord -L$FAKE_USR/lib -lesmumps -lscotch -lscotcherr -lmetis -lopenblas -L../libseq -lmpiseq"

for sym in mumps_metis_kway_64_ mumps_scotch_64_ mumps_pordf_; do
  nm -D libmumps_common.so | grep " T $sym" >/dev/null \
    || die "Falta $sym en libmumps_common.so. Revisa ORDERINGSC/IORDERINGSC en Makefile.inc."
done
echo "OK: wrappers METIS/SCOTCH/PORD definidos en libmumps_common.so."
convert_to_so libsmumps "-L. -lmumps_common"
convert_to_so libdmumps "-L. -lmumps_common"
convert_to_so libcmumps "-L. -lmumps_common"
convert_to_so libzmumps "-L. -lmumps_common"

log "Instalando MUMPS en fake_root"
cd .. || die "No se pudo volver a $SRC."

cp -f include/*.h "$FAKE_USR/include/"
cp -f libseq/*.h "$FAKE_USR/include_seq/" 2>/dev/null || true
cp -f lib/*.so "$FAKE_USR/lib/"
cp -f libseq/libmpiseq.a "$FAKE_USR/lib/"

printf '%s\n' "$MUMPS_VERSION_CLEAN" > "$FAKE_USR/include/MUMPS_VERSION_INFO"

for f in \
  "$FAKE_USR/include/dmumps_c.h" \
  "$FAKE_USR/include/mumps_c_types.h" \
  "$FAKE_USR/include_seq/mpif.h" \
  "$FAKE_USR/lib/libdmumps.so" \
  "$FAKE_USR/lib/libzmumps.so" \
  "$FAKE_USR/lib/libsmumps.so" \
  "$FAKE_USR/lib/libcmumps.so" \
  "$FAKE_USR/lib/libmumps_common.so" \
  "$FAKE_USR/lib/libpord.so" \
  "$FAKE_USR/lib/libmpiseq.a" \
  "$FAKE_USR/include/MUMPS_VERSION_INFO"; do
  need_file "$f"
done

check_elf_16k "$FAKE_USR/lib/libdmumps.so"
readelf -d "$FAKE_USR/lib/libdmumps.so" | grep NEEDED || true

log "Verificando MUMPS_INT en 32 bits (interfaz for_aster)"
cat > "$HOME/check_mumps_int.c" <<'EOC'
#include <stdio.h>
#include "mumps_c_types.h"
int main(void) {
#ifdef INTSIZE64
    printf("INTSIZE64 esta definido (no esperado).\n");
#else
    printf("INTSIZE64 NO esta definido (correcto).\n");
#endif
    printf("sizeof(MUMPS_INT)=%zu bytes (%zu bits)\n", sizeof(MUMPS_INT), sizeof(MUMPS_INT) * 8);
    printf("sizeof(MUMPS_INT8)=%zu bytes (%zu bits)\n", sizeof(MUMPS_INT8), sizeof(MUMPS_INT8) * 8);
    return (sizeof(MUMPS_INT) == 4 && sizeof(MUMPS_INT8) == 8) ? 0 : 1;
}
EOC

"$CC" -I"$FAKE_USR/include" "$HOME/check_mumps_int.c" -o "$HOME/check_mumps_int"

if "$HOME/check_mumps_int"; then
  echo "OK: MUMPS_INT=32 bits y MUMPS_INT8=64 bits."
else
  die "La interfaz de MUMPS no quedo en 32/64 bits como se esperaba."
fi

log "Verificando el tamano de N en la estructura Fortran"
cat > "$HOME/check_mumps_fint.f90" <<'EOF'
program check_mumps_fint
    implicit none
    include "dmumps_struc.h"
    type(dmumps_struc) :: d
    if (storage_size(d%n) /= 32) stop 1
    if (storage_size(d%nnz) /= 64) stop 2
end program check_mumps_fint
EOF

"$FC" -I"$FAKE_USR/include" -c "$HOME/check_mumps_fint.f90" \
  -o "$HOME/check_mumps_fint.o" \
  || die "No se pudo comprobar dmumps_struc.h con gfortran."
echo "OK: dmumps_struc%n = 32 bits y %nnz = 64 bits."

rm -f "$HOME/check_mumps_int" "$HOME/check_mumps_int.c" \
      "$HOME/check_mumps_fint.f90" "$HOME/check_mumps_fint.o"

log "MUMPS ${MUMPS_VERSION_CLEAN} secuencial instalado y verificado"

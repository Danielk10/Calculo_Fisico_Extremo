#!/data/data/com.termux/files/usr/bin/bash
# 07 - MUMPS 5.2.1 (rama mainline "default") con MUMPS_INT de 64 bits.
#
# A diferencia de la cadena LP64, NO se usa la rama for_aster: esa rama fija
# INTEGER(4) en dmumps_struc.h. La rama default usa INTEGER por defecto y se
# compila con:
#   -DINTSIZE64          (MUMPS_INT = int64_t en C)
#   -fdefault-integer-8  (INTEGER de 8 bytes en Fortran)
#
# BLAS/LAPACK (OpenBLAS ILP64), METIS y SCOTCH deben ser de 64 bits.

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
check_disk_space 3 || true

MUMPS_COMMIT="d9ab33abcb0c"
SRC="$SRC64/mumps-5.2.1"

need_cmd hg make clang gfortran llvm-ar llvm-ranlib readelf
need_file "$FAKE_USR/include/metis.h"
need_file "$FAKE_USR/lib/libmetis.so"
need_file "$FAKE_USR/lib/libscotch.so"
need_file "$FAKE_USR/lib/libesmumps.so"
need_file "$FAKE_USR/lib/libopenblas64.so"
need_file "$FAKE_USR/lib/libopenblas.so"
need_file "$FAKE_USR/include/openblas_config.h"

grep -q '^#define OPENBLAS_USE64BITINT 1$' "$FAKE_USR/include/openblas_config.h" \
  || die "OpenBLAS no es ILP64; ejecuta primero 01_openblas_ilp64.sh."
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
    hg clone -b default -u "$MUMPS_COMMIT" \
      http://hg.code.sf.net/p/prereq/mumps "$SRC"
  fi
else
  log "Descargando MUMPS (rama default, commit ${MUMPS_COMMIT})"
  rm -rf "$SRC"
  hg clone -b default -u "$MUMPS_COMMIT" \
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

# libseq primero: evita que gfortran tome el mpif.h de OpenMPI de Termux.
export CPPFLAGS="-I$SRC/libseq -I$FAKE_USR/include -I$TMX_PREFIX/include"
export OPTC="-fPIC -O2 -ffile-prefix-map=$DESTDIR= -DINTSIZE64 -Wno-error=implicit-function-declaration -Wno-format -Wno-absolute-value $CPPFLAGS"
export OPTF="-fPIC -O2 -ffile-prefix-map=$DESTDIR= -cpp -DINTSIZE64 -fdefault-integer-8 -fallow-argument-mismatch -w $CPPFLAGS"
export SHARED_LDFLAGS="-Wl,-z,max-page-size=16384 -Wl,-z,common-page-size=16384 -shared -L$FAKE_USR/lib -L$TMX_PREFIX/lib -lpthread -lm"

log "Configurando Makefile.inc secuencial con enteros de 64 bits"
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
  echo "ORDERINGSC  = -Dmetis -Dpord -Dscotch"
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

log "Compilando PORD con -DINTSIZE64"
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

log "Compilando MUMPS (d, z, s, c) con MUMPS_INT de 64 bits"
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

log "Instalando MUMPS en fake_root64"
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
if ! readelf -d "$FAKE_USR/lib/libmumps_common.so" | grep -q 'libopenblas64'; then
  die "libmumps_common.so no enlaza libopenblas64 (BLAS no ILP64)."
fi

log "Verificando MUMPS_INT en 64 bits"
cat > "$DEPS64/check_mumps_int.c" <<'EOC'
#include <stdio.h>
#include "mumps_c_types.h"
int main(void) {
#ifdef INTSIZE64
    printf("INTSIZE64 esta definido (correcto).\n");
#else
    printf("INTSIZE64 NO esta definido (incorrecto).\n");
#endif
    printf("sizeof(MUMPS_INT)=%zu bytes (%zu bits)\n", sizeof(MUMPS_INT), sizeof(MUMPS_INT) * 8);
    printf("sizeof(MUMPS_INT8)=%zu bytes (%zu bits)\n", sizeof(MUMPS_INT8), sizeof(MUMPS_INT8) * 8);
    return (sizeof(MUMPS_INT) == 8 && sizeof(MUMPS_INT8) == 8) ? 0 : 1;
}
EOC

"$CC" -DINTSIZE64 -I"$FAKE_USR/include" "$DEPS64/check_mumps_int.c" \
  -o "$DEPS64/check_mumps_int"

if "$DEPS64/check_mumps_int"; then
  echo "OK: MUMPS_INT=64 bits y MUMPS_INT8=64 bits."
else
  die "La interfaz C de MUMPS no quedo en 64 bits."
fi

log "Verificando el tamano de N en la estructura Fortran"
cat > "$DEPS64/check_mumps_fint.f90" <<'EOF'
program check_mumps_fint
    implicit none
    include "dmumps_struc.h"
    type(dmumps_struc) :: d
    if (storage_size(d%n) /= 64) stop 1
    if (storage_size(d%nnz) /= 64) stop 2
end program check_mumps_fint
EOF

"$FC" -fdefault-integer-8 -I"$FAKE_USR/include" -c "$DEPS64/check_mumps_fint.f90" \
  -o "$DEPS64/check_mumps_fint.o" \
  || die "No se pudo comprobar dmumps_struc.h con gfortran."
echo "OK: dmumps_struc%n = 64 bits y %nnz = 64 bits."

rm -f "$DEPS64/check_mumps_int" "$DEPS64/check_mumps_int.c" \
      "$DEPS64/check_mumps_fint.f90" "$DEPS64/check_mumps_fint.o"

if [ "${RESUME:-0}" = "1" ]; then
  log "RESUME=1: se conserva la fuente MUMPS en $SRC"
else
  cleanup_source "$SRC"
fi

log "MUMPS ${MUMPS_VERSION_CLEAN} 64-bit instalado y verificado en $FAKE_USR"
echo "Siguiente paso: ./64bit/08_med.sh"

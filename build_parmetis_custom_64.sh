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
need_cmd wget tar make cmake clang pkg-config readelf
need_file "$TMX_PREFIX/lib/libandroid-shmem.so"
need_file "$TMX_PREFIX/lib/libandroid-posix-semaphore.so"
need_file "$FAKE_USR/bin/mpicc"
need_file "$FAKE_USR/lib/libmetis.so"
need_file "$FAKE_USR/include/metis.h"

export PATH="$FAKE_USR/bin:$TMX_PREFIX/bin:$PATH"
export LD_LIBRARY_PATH="$FAKE_USR/lib:$TMX_PREFIX/lib:${LD_LIBRARY_PATH:-}"

# Variables de entorno criticas para que mpicc encuentre su configuracion.
export OPAL_DESTDIR="$DESTDIR"
export OPAL_PREFIX="$APP_PREFIX"

export CC="$FAKE_USR/bin/mpicc"
export CXX="$FAKE_USR/bin/mpic++"
export AR="${AR:-llvm-ar}"
export RANLIB="${RANLIB:-llvm-ranlib}"
export LD="${LD:-ld.lld}"

IDXW=$(grep -oE '^#define[[:space:]]+IDXTYPEWIDTH[[:space:]]+[0-9]+' "$FAKE_USR/include/metis.h" | awk '{print $3}' | tail -1)
if [ "$IDXW" != "64" ]; then
  die "metis.h instalado no esta en IDXTYPEWIDTH=64 (valor actual: ${IDXW:-desconocido})."
fi
log "METIS externo ya instalado con IDXTYPEWIDTH=64"

export CPPFLAGS="-I$FAKE_USR/include -I$TMX_PREFIX/include"
export CFLAGS="-fPIC -fPIE -O2 -Wno-error=implicit-function-declaration -ffile-prefix-map=$DESTDIR= $CPPFLAGS"
export CXXFLAGS="-fPIC -fPIE -O2 -Wno-error=implicit-function-declaration -ffile-prefix-map=$DESTDIR= $CPPFLAGS"

export SHARED_LDFLAGS="-fuse-ld=lld -Wl,-z,max-page-size=16384 -Wl,-z,common-page-size=16384 -L$FAKE_USR/lib -L$TMX_PREFIX/lib -landroid-shmem -landroid-posix-semaphore -lpthread"

VER="${PARMETIS_VERSION:-4.0.3}"
TAR="$HOME/parmetis-${VER}.tar.gz"
SRC="$HOME/parmetis-${VER}"
BUILD="$SRC/build"

rm -rf "$SRC"
rm -f "$TAR"

log "Descargando ParMETIS $VER"
wget -O "$TAR" "https://distfiles.macports.org/parmetis/parmetis-${VER}.tar.gz"
tar -xzf "$TAR" -C "$HOME"
rm -f "$TAR"

cd "$SRC" || exit 1

log "Parcheando CMakeLists para aislar METIS y GKlib"
find . -name CMakeLists.txt -exec sed -i 's/cmake_minimum_required(VERSION 2.8)/cmake_minimum_required(VERSION 3.10)/g' {} +

sed -i '/GKlibSystem.cmake/d' CMakeLists.txt
sed -i '/create_symlink/d' CMakeLists.txt
sed -i -E '/add_subdirectory\([^)]*[Ll]ib[Mm]etis[^)]*\)/d' CMakeLists.txt
sed -i -E '/add_subdirectory\([^)]*[Pp]rograms[^)]*\)/d' CMakeLists.txt
sed -i -E '/include_directories\([^)]*GKLIB_PATH[^)]*\)/d' CMakeLists.txt
sed -i -E '/include_directories\([^)]*METIS_PATH[^)]*\)/d' CMakeLists.txt
sed -i -E '/link_directories\([^)]*GKLIB_PATH[^)]*\)/d' CMakeLists.txt
sed -i -E '/link_directories\([^)]*METIS_PATH[^)]*\)/d' CMakeLists.txt

cat >> CMakeLists.txt <<EOF

include_directories("$FAKE_USR/include")
link_directories("$FAKE_USR/lib")
EOF

log "Parches en libparmetis/CMakeLists.txt"
sed -i 's|add_library(parmetis|add_library(parmetis SHARED|g' libparmetis/CMakeLists.txt
sed -i 's|target_link_libraries(parmetis metis)|target_link_libraries(parmetis metis m)|g' libparmetis/CMakeLists.txt

if ! grep -q "install(TARGETS parmetis" libparmetis/CMakeLists.txt; then
cat <<'EOF' >> libparmetis/CMakeLists.txt

install(TARGETS parmetis
  LIBRARY DESTINATION lib
  ARCHIVE DESTINATION lib
  RUNTIME DESTINATION bin)
EOF
fi

mkdir -p "$BUILD"
cd "$BUILD" || exit 1

log "Configurando ParMETIS"
cmake .. \
  -DCMAKE_INSTALL_PREFIX="$APP_PREFIX" \
  -DCMAKE_INSTALL_LIBDIR=lib \
  -DSHARED=1 \
  -DCMAKE_C_COMPILER="$CC" \
  -DCMAKE_CXX_COMPILER="$CXX" \
  -DCMAKE_C_FLAGS="$CFLAGS" \
  -DCMAKE_CXX_FLAGS="$CXXFLAGS" \
  -DCMAKE_SHARED_LINKER_FLAGS="$SHARED_LDFLAGS"

log "Compilando ParMETIS"
cmake --build . -j"$JOBS"

log "Instalando ParMETIS en fake_root"
DESTDIR="$DESTDIR" cmake --install .

log "Copiando parmetis.h si el install no lo copio"
find "$SRC" -maxdepth 2 -name "parmetis.h" -exec cp -f {} "$FAKE_USR/include/" \;

log "Bibliotecas instaladas"
find "$FAKE_USR/lib" -maxdepth 1 \( -name 'libparmetis.so*' -o -name 'libparmetis.a' \) | sort || true

log "Dependencias de libparmetis.so"
if [ -f "$FAKE_USR/lib/libparmetis.so" ]; then
  readelf -d "$FAKE_USR/lib/libparmetis.so" | grep NEEDED || true
fi

log "Alineacion 16KB"
if [ -f "$FAKE_USR/lib/libparmetis.so" ]; then
  readelf -l "$FAKE_USR/lib/libparmetis.so" | grep LOAD || true
fi

log "Verificacion final: ParMETIS en enteros de 64 bits"
grep -E "^#define[[:space:]]+(IDXTYPEWIDTH|REALTYPEWIDTH)" "$FAKE_USR/include/metis.h" || {
  die "metis.h instalado no tiene las macros esperadas."
}

cat > "$HOME/check_parmetis_idx.c" <<'EOC'
#include <stdio.h>
#include <mpi.h>
#include "metis.h"
#include "parmetis.h"
int main(void) {
    printf("IDXTYPEWIDTH=%d\n", IDXTYPEWIDTH);
    printf("REALTYPEWIDTH=%d\n", REALTYPEWIDTH);
    printf("sizeof(idx_t)=%zu bytes (%zu bits)\n", sizeof(idx_t), sizeof(idx_t)*8);
    printf("sizeof(real_t)=%zu bytes (%zu bits)\n", sizeof(real_t), sizeof(real_t)*8);
    printf("PARMETIS_MAJOR_VERSION=%d\n", PARMETIS_MAJOR_VERSION);
    return (sizeof(idx_t) == 8) ? 0 : 1;
}
EOC

"$CC" -I"$FAKE_USR/include" -I"$TMX_PREFIX/include" "$HOME/check_parmetis_idx.c" \
  -o "$HOME/check_parmetis_idx" -L"$FAKE_USR/lib" -lparmetis -lmetis
"$HOME/check_parmetis_idx" || die "idx_t en ParMETIS NO quedo en 64 bits."
rm -f "$HOME/check_parmetis_idx" "$HOME/check_parmetis_idx.c"

log "Simbolos clave en libparmetis.so"
if [ -f "$FAKE_USR/lib/libparmetis.so" ]; then
  nm -D "$FAKE_USR/lib/libparmetis.so" 2>/dev/null | grep -i "ParMETIS_V3_PartKway" || true
fi

log "ParMETIS $VER compilado y verificado en 64 bits, enlazado contra METIS externo"

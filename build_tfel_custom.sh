#!/data/data/com.termux/files/usr/bin/bash
set -euo pipefail

# ---------- Configuracion autocontenida ----------
# Herramienta opcional de la cadena LP64. Compila TFEL/MFront con C++17,
# MFront, Cyrano y AsterInterface (la interfaz que usa Code_Aster).
# No forma parte de los 9 pasos secuenciales y nunca debe escribir en
# fake_root64.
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

mkdir -p "$FAKE_USR/include" "$FAKE_USR/lib" "$FAKE_USR/bin" "$FAKE_USR/share"

# No se ejecuta "pkg update": puede degradar GCC 16.
need_cmd git cmake clang gfortran pkg-config readelf
need_file "$TMX_PREFIX/lib/libandroid-shmem.so"
need_file "$TMX_PREFIX/lib/libandroid-posix-semaphore.so"
need_file "$TMX_PREFIX/lib/libandroid-execinfo.so"

log "Usando Python 3.11 pre-instalado"
PY311_BIN="${PY311_BIN:-$TMX_PREFIX/bin/python3.11}"
[ -x "$PY311_BIN" ] || die "No se encontro python3.11 en $PY311_BIN"
log "Python seleccionado: $PY311_BIN"

export PATH="$FAKE_USR/bin:$TMX_PREFIX/bin:$PATH"
export LD_LIBRARY_PATH="$FAKE_USR/lib:$TMX_PREFIX/lib:${LD_LIBRARY_PATH:-}"
export PKG_CONFIG_PATH="$FAKE_USR/lib/pkgconfig:$TMX_PREFIX/lib/pkgconfig:${PKG_CONFIG_PATH:-}"

export CC="${CC:-clang}"
export CXX="${CXX:-clang++}"
export FC="${FC:-gfortran}"
export F77="${F77:-gfortran}"
export AR="${AR:-llvm-ar}"
export RANLIB="${RANLIB:-llvm-ranlib}"
export LD="${LD:-ld.lld}"

export CPPFLAGS="-I$FAKE_USR/include -I$TMX_PREFIX/include"
export CFLAGS="-fPIC -fPIE -O2 -ffile-prefix-map=$DESTDIR= $CPPFLAGS"
export CXXFLAGS="-std=c++17 -fPIC -fPIE -O2 -ffile-prefix-map=$DESTDIR= $CPPFLAGS"
export FFLAGS="-fPIC -fPIE -O2"
export FCFLAGS="-fPIC -fPIE -O2"

# TFEL maneja excepciones C++ y trazas de error; libandroid-execinfo evita
# referencias indefinidas a backtrace en tiempo de ejecucion.
export SHARED_LDFLAGS="-Wl,-z,max-page-size=16384 -Wl,-z,common-page-size=16384 -L$FAKE_USR/lib -L$TMX_PREFIX/lib -lexecinfo -landroid-posix-semaphore -landroid-shmem -lpthread"
export EXE_LDFLAGS="-pie -Wl,-z,max-page-size=16384 -Wl,-z,common-page-size=16384 -L$FAKE_USR/lib -L$TMX_PREFIX/lib -lexecinfo -landroid-posix-semaphore -landroid-shmem -lpthread"

export CMAKE_PREFIX_PATH="$FAKE_USR;$TMX_PREFIX"

SRC="$HOME/tfel"
BUILD="$HOME/tfel-build"
TFEL_REF="${TFEL_REF:-TFEL-5.1.0}"
TFEL_COMMIT="${TFEL_COMMIT:-653f297bd179acb1385ef34a2d7950e7c19b54fd}"

rm -rf "$SRC" "$BUILD"

log "Clonando TFEL/MFront ($TFEL_REF)"
git clone --depth 1 --branch "$TFEL_REF" https://github.com/thelfer/tfel.git "$SRC"
TFEL_ACTUAL="$(git -C "$SRC" rev-parse HEAD)"
[ "$TFEL_ACTUAL" = "$TFEL_COMMIT" ] \
  || die "Commit inesperado de TFEL: $TFEL_ACTUAL (esperado $TFEL_COMMIT)."

mkdir -p "$BUILD"
cd "$BUILD" || exit 1

log "Verificando opcion Aster en el arbol de fuentes"
grep -ri "aster" "$SRC/CMakeLists.txt" 2>/dev/null | grep -i "option" || true
grep -rli "enable-aster" "$SRC" --include="CMakeLists.txt" 2>/dev/null || true

log "Configurando TFEL/MFront"
# -Denable-aster=ON genera libAsterInterface, que Code_Aster busca en waf.
# C++17 es obligatorio para las versiones recientes de TFEL.
export Python_EXECUTABLE="$PY311_BIN"

cmake "$SRC" \
  -Wno-dev \
  -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_INSTALL_PREFIX="$APP_PREFIX" \
  -DCMAKE_SKIP_RPATH=ON \
  -DCMAKE_SKIP_BUILD_RPATH=ON \
  -DCMAKE_BUILD_WITH_INSTALL_RPATH=OFF \
  -DPython_EXECUTABLE="$PY311_BIN" \
  -DCMAKE_C_COMPILER="$CC" \
  -DCMAKE_CXX_COMPILER="$CXX" \
  -DCMAKE_CXX_STANDARD=17 \
  -DCMAKE_CXX_STANDARD_REQUIRED=ON \
  -DCMAKE_CXX_EXTENSIONS=OFF \
  -DCMAKE_Fortran_COMPILER="$FC" \
  -DCMAKE_C_FLAGS="$CFLAGS" \
  -DCMAKE_CXX_FLAGS="$CXXFLAGS" \
  -DCMAKE_Fortran_FLAGS="$FFLAGS" \
  -DCMAKE_EXE_LINKER_FLAGS="$EXE_LDFLAGS" \
  -DCMAKE_SHARED_LINKER_FLAGS="$SHARED_LDFLAGS" \
  -DCMAKE_MODULE_LINKER_FLAGS="$SHARED_LDFLAGS" \
  -DCMAKE_Fortran_IMPLICIT_LINK_LIBRARIES="gfortran;m;dl;lexecinfo;android-posix-semaphore;android-shmem;pthread" \
  -DTFEL_APPEND_VERSION=OFF \
  -Denable-portable-build=ON \
  -Denable-static=OFF \
  -Denable-python=ON \
  -Denable-python-bindings=ON \
  -Denable-fortran=ON \
  -Denable-fortran-bindings=ON \
  -Denable-doc=OFF \
  -Denable-doxygen-doc=OFF \
  -Denable-website=OFF \
  -Denable-mfront=ON \
  -Denable-aster=ON \
  -Denable-cyrano=ON \
  -Denable-castem=OFF \
  -Denable-abaqus=OFF \
  -Denable-ansys=OFF \
  -Denable-europlexus=OFF \
  -Denable-calculix=OFF \
  -Denable-comsol=OFF \
  -Denable-diana-fea=OFF \
  -Denable-lsdyna=OFF \
  -Denable-zmat=OFF

log "Compilando TFEL/MFront"
cmake --build . -j"$JOBS" --verbose

log "Instalando TFEL/MFront"
DESTDIR="$DESTDIR" cmake --install .

log "Binarios instalados"
find "$FAKE_USR/bin" -maxdepth 1 \( \
  -name 'mfront*' -o \
  -name 'mtest*' -o \
  -name 'tfel-config*' -o \
  -name 'tfel-check*' \
\) | sort || true

log "Bibliotecas TFEL instaladas"
find "$FAKE_USR/lib" -maxdepth 1 \( \
  -name 'libTFEL*' -o \
  -name 'libMFront*' \
\) | sort | head -n 300 || true

log "Verificacion critica: libAsterInterface"
ASTER_LIB="$(find "$FAKE_USR/lib" -maxdepth 1 -iname 'libAsterInterface*' | head -n 1 || true)"
if [ -n "${ASTER_LIB:-}" ] && [ -f "$ASTER_LIB" ]; then
  log "libAsterInterface encontrada en: $ASTER_LIB"
  readelf -d "$ASTER_LIB" | grep NEEDED || true
else
  die "libAsterInterface.so NO se genero. Revisa la opcion -Denable-aster=ON."
fi

log "Share / CMake instalados"
find "$FAKE_USR/share" -maxdepth 4 \( \
  -iname '*tfel*' -o \
  -iname '*mfront*' \
\) | sort | head -n 300 || true

log "Test rapido de tfel-config"
TFELCFG="$(find "$FAKE_USR/bin" -maxdepth 1 -type f -name 'tfel-config*' | head -n 1 || true)"
if [ -n "${TFELCFG:-}" ] && [ -x "$TFELCFG" ]; then
  "$TFELCFG" --include-path || true
  log "Estandar C++ usado por TFEL"
  "$TFELCFG" --cxx-standard || true

  log "Flags de compilacion recomendados por TFEL"
  "$TFELCFG" --compiler-flags || true
fi

log "Test rapido de mfront"
MFRONT_BIN="$(find "$FAKE_USR/bin" -maxdepth 1 -type f -name 'mfront*' | head -n 1 || true)"
if [ -n "${MFRONT_BIN:-}" ] && [ -x "$MFRONT_BIN" ]; then
  "$MFRONT_BIN" --help 2>/dev/null | head -n 20 || true
fi

log "Dependencias de una biblioteca TFEL"
TFEL_SO="$(find "$FAKE_USR/lib" -maxdepth 1 -name 'libTFEL*.so' | head -n 1 || true)"
if [ -n "${TFEL_SO:-}" ] && [ -f "$TFEL_SO" ]; then
  readelf -d "$TFEL_SO" | grep NEEDED || true
  log "Alineacion 16KB"
  readelf -l "$TFEL_SO" | grep LOAD || true
fi

log "TFEL/MFront compilado correctamente (con AsterInterface y C++17)"

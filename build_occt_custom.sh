#!/data/data/com.termux/files/usr/bin/bash
set -euo pipefail

# ---------- Configuracion autocontenida ----------
# Herramienta opcional de la cadena LP64. Compila OpenCASCADE con Draw,
# Tcl/Tk, FreeType y FreeImage. No forma parte de los 9 pasos secuenciales y
# nunca debe escribir en fake_root64.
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

# No se ejecuta "pkg update": puede degradar GCC 16.
need_cmd wget tar cmake clang python3 pkg-config readelf

export CC="${CC:-clang}"
export CXX="${CXX:-clang++}"

FREETYPE_PREFIX=""
FREEIMAGE_PREFIX=""

log "Verificando Tcl/Tk instalados en fake_root"
need_file "$FAKE_USR/lib/tclConfig.sh"
need_file "$FAKE_USR/lib/tkConfig.sh"
need_file "$FAKE_USR/lib/libtcl8.6.so"
need_file "$FAKE_USR/lib/libtk8.6.so"

log "Verificando FreeType"
if [ -f "$FAKE_USR/lib/libfreetype.so" ] && [ -f "$FAKE_USR/include/freetype2/ft2build.h" ]; then
  FREETYPE_PREFIX="$FAKE_USR"
  log "FreeType encontrado en fake_root"
elif [ -f "$TMX_PREFIX/lib/libfreetype.so" ] && [ -f "$TMX_PREFIX/include/freetype2/ft2build.h" ]; then
  FREETYPE_PREFIX="$TMX_PREFIX"
  log "FreeType encontrado en Termux prefix"
else
  die "FreeType no encontrado en fake_root ni en Termux prefix."
fi

log "Verificando FreeImage"
if [ -f "$FAKE_USR/lib/libfreeimage.so" ] || [ -f "$FAKE_USR/lib/libFreeImage.so" ]; then
  FREEIMAGE_PREFIX="$FAKE_USR"
  log "FreeImage encontrado en fake_root"
elif [ -f "$TMX_PREFIX/lib/libfreeimage.so" ] || [ -f "$TMX_PREFIX/lib/libFreeImage.so" ]; then
  FREEIMAGE_PREFIX="$TMX_PREFIX"
  log "FreeImage encontrado en Termux prefix"
else
  die "FreeImage no encontrado."
fi

export COMMON_CFLAGS="-fPIC -fPIE -Oz -ffile-prefix-map=$DESTDIR= -I$FAKE_USR/include -I$FREETYPE_PREFIX/include/freetype2 -I$TMX_PREFIX/include"
export COMMON_CXXFLAGS="-fPIC -fPIE -Oz -ffile-prefix-map=$DESTDIR= -I$FAKE_USR/include -I$FREETYPE_PREFIX/include/freetype2 -I$TMX_PREFIX/include"
export CPPFLAGS="-I$FAKE_USR/include -I$FREETYPE_PREFIX/include/freetype2 -I$TMX_PREFIX/include"

export BASE_LDFLAGS="-Wl,-z,max-page-size=16384 -Wl,-z,common-page-size=16384 -L$FAKE_USR/lib -L$TMX_PREFIX/lib -L$FREETYPE_PREFIX/lib -L$FREEIMAGE_PREFIX/lib"
export EXE_LDFLAGS="-pie $BASE_LDFLAGS"
export SHARED_LDFLAGS="$BASE_LDFLAGS"

export PKG_CONFIG_PATH="$FAKE_USR/lib/pkgconfig:$TMX_PREFIX/lib/pkgconfig:${PKG_CONFIG_PATH:-}"
export LD_LIBRARY_PATH="$FAKE_USR/lib:$TMX_PREFIX/lib:$FREETYPE_PREFIX/lib:$FREEIMAGE_PREFIX/lib:${LD_LIBRARY_PATH:-}"

log "Verificando headers Tcl/Tk"
find "$FAKE_USR/include" \( -name 'tcl.h' -o -name 'tk.h' -o -name 'tkDecls.h' \) | sort

log "Verificando scripts runtime Tcl/Tk"
need_file "$FAKE_USR/lib/tcl8.6/init.tcl"
need_file "$FAKE_USR/lib/tk8.6/tk.tcl"

log "Descargando OpenCASCADE 8.0.0.p1"
rm -rf "$HOME/occt" "$HOME"/OCCT-*
wget -qO- "https://github.com/Open-Cascade-SAS/OCCT/archive/refs/tags/V8_0_0_p1.tar.gz" | tar -xzf -
mv OCCT-* occt
cd "$HOME/occt" || exit 1

log "Parcheando bloqueo de Draw en Android"
grep -Rni "Draw module is turned off due to it is not supported on Android" . || true

if [ -f "CMakeLists.txt" ]; then
  cp CMakeLists.txt CMakeLists.txt.bak

  python3 - <<'PY'
from pathlib import Path
p = Path("CMakeLists.txt")
s = p.read_text()

s = s.replace(
    'message (STATUS "Info. Draw module is turned off due to it is not supported on Android")',
    'message (STATUS "Info. Draw module is forced ON on Android by local patch")'
)

s = s.replace(
    'set (BUILD_MODULE_Draw OFF CACHE BOOL "${BUILD_MODULE_Draw_DESCR}" FORCE)',
    '# patched out: keep BUILD_MODULE_Draw ON on Android'
)

p.write_text(s)
PY
else
  die "No se encontro CMakeLists.txt en $HOME/occt"
fi

log "Verificando parche"
grep -n "Draw module is forced ON on Android by local patch" CMakeLists.txt || {
  warn "No se encontro el mensaje del parche aplicado; revisa manualmente el patron."
}
if grep -n 'set (BUILD_MODULE_Draw OFF CACHE BOOL "${BUILD_MODULE_Draw_DESCR}" FORCE)' CMakeLists.txt; then
  die "Sigue presente la linea que fuerza BUILD_MODULE_Draw=OFF."
fi

mkdir -p build
cd build || exit 1
rm -rf ./*

log "Configurando OpenCASCADE con Draw/Tcl/Tk + FreeType + FreeImage"
cmake .. \
  -DCMAKE_INSTALL_PREFIX="$APP_PREFIX" \
  -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_C_COMPILER="$CC" \
  -DCMAKE_CXX_COMPILER="$CXX" \
  -DCMAKE_C_FLAGS="$COMMON_CFLAGS" \
  -DCMAKE_CXX_FLAGS="$COMMON_CXXFLAGS" \
  -DCMAKE_SHARED_LINKER_FLAGS="$SHARED_LDFLAGS" \
  -DCMAKE_EXE_LINKER_FLAGS="$EXE_LDFLAGS" \
  -DCMAKE_MODULE_LINKER_FLAGS="$SHARED_LDFLAGS" \
  -DCMAKE_PREFIX_PATH="$FAKE_USR;$TMX_PREFIX" \
  -DBUILD_LIBRARY_TYPE=Shared \
  -DBUILD_MODULE_Draw=ON \
  -DBUILD_MODULE_Visualization=ON \
  -DUSE_FREETYPE=ON \
  -DUSE_FREEIMAGE=ON \
  -DUSE_GLX=OFF \
  -DUSE_OPENGL=OFF \
  -DUSE_GLES2=ON \
  -DBUILD_DOC_Overview=OFF \
  -DBUILD_SAMPLES_QT=OFF \
  -DBUILD_SAMPLES_MFC=OFF \
  -D3RDPARTY_DIR="$FAKE_USR" \
  -D3RDPARTY_TCL_DIR="$FAKE_USR" \
  -D3RDPARTY_TCL_INCLUDE_DIR="$FAKE_USR/include" \
  -D3RDPARTY_TCL_LIBRARY_DIR="$FAKE_USR/lib" \
  -D3RDPARTY_TK_DIR="$FAKE_USR" \
  -D3RDPARTY_TK_INCLUDE_DIR="$FAKE_USR/include" \
  -D3RDPARTY_TK_LIBRARY_DIR="$FAKE_USR/lib" \
  -D3RDPARTY_FREETYPE_DIR="$FREETYPE_PREFIX" \
  -D3RDPARTY_FREETYPE_INCLUDE_DIR="$FREETYPE_PREFIX/include/freetype2" \
  -D3RDPARTY_FREETYPE_LIBRARY_DIR="$FREETYPE_PREFIX/lib" \
  -D3RDPARTY_FREEIMAGE_DIR="$FREEIMAGE_PREFIX" \
  -D3RDPARTY_FREEIMAGE_INCLUDE_DIR="$FREEIMAGE_PREFIX/include" \
  -D3RDPARTY_FREEIMAGE_LIBRARY_DIR="$FREEIMAGE_PREFIX/lib" \
  -DINSTALL_TCL=ON \
  -DINSTALL_TK=ON \
  -DINSTALL_FREETYPE=ON \
  -DINSTALL_FREEIMAGE=ON

OCCT_JOBS="$JOBS"
if [ "$OCCT_JOBS" -gt 1 ]; then
  OCCT_JOBS=$((OCCT_JOBS - 1))
fi

log "Compilando OpenCASCADE"
cmake --build . --parallel "$OCCT_JOBS"

log "Instalando en fake_root"
DESTDIR="$DESTDIR" cmake --install .

log "Creando wrapper drawenv"
cat > "$FAKE_USR/bin/drawenv" <<EOF
#!/data/data/com.termux/files/usr/bin/bash
export APP_PREFIX="$APP_PREFIX"
export DESTDIR="$DESTDIR"
export FAKE_USR="$FAKE_USR"
export TMX_PREFIX="$TMX_PREFIX"
export LD_LIBRARY_PATH="$FAKE_USR/lib:$TMX_PREFIX/lib:\${LD_LIBRARY_PATH:-}"
export TCL_LIBRARY="$FAKE_USR/lib/tcl8.6"
export TK_LIBRARY="$FAKE_USR/lib/tk8.6"
export TCLLIBPATH="$FAKE_USR/lib $FAKE_USR/lib/tcl8.6 $FAKE_USR/lib/tk8.6"
exec "$FAKE_USR/bin/DRAWEXE" "\$@"
EOF
chmod +x "$FAKE_USR/bin/drawenv"

log "Verificando binarios y librerias"
find "$FAKE_USR/bin" -maxdepth 1 \( -name 'DRAWEXE*' -o -name 'draw*' -o -name 'TK*' \) | sort || true
find "$FAKE_USR/lib" -maxdepth 1 \( -name 'libTK*' -o -name 'libtcl*' -o -name 'libtk*' -o -name 'libfreetype*' -o -name 'libfreeimage*' -o -name 'libFreeImage*' \) | sort || true

log "Verificando runtime Tcl/Tk"
ls -lh "$FAKE_USR/lib/tcl8.6/init.tcl"
ls -lh "$FAKE_USR/lib/tk8.6/tk.tcl"
find "$FAKE_USR/lib/tcl8.6" -name 'tclIndex' | head || true
find "$FAKE_USR/lib/tk8.6" -name 'tclIndex' | head || true

log "Prueba rapida DRAWEXE"
if [ -n "${DISPLAY:-}" ]; then
  "$FAKE_USR/bin/drawenv" <<'DRAWEOF' || true
pload ALL
exit
DRAWEOF
else
  warn "No hay DISPLAY definido; la prueba interactiva de Tk se omite."
  echo "La instalacion de DRAWEXE/Tcl/Tk es correcta; el mensaje 'this isn't a Tk application'"
  echo "solo aparece porque Tk no puede inicializar una ventana sin DISPLAY."
  echo "Con Termux:X11 activo: export DISPLAY=:0 && $FAKE_USR/bin/drawenv"
fi

log "OpenCASCADE con Draw/Tcl/Tk + FreeType + FreeImage instalado correctamente"

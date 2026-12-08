#!/data/data/com.termux/files/usr/bin/bash
set -euo pipefail

# ---------- Configuracion autocontenida ----------
# Herramienta opcional de la cadena LP64. No forma parte de los 9 pasos
# secuenciales y nunca debe escribir en fake_root64.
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

mkdir -p "$FAKE_USR/include" "$FAKE_USR/lib"

# X11 es necesario para Tk. No se instala nada automaticamente: se comprueba
# y se indica el paquete que falta.
if [ ! -f "$TMX_PREFIX/include/X11/Xlib.h" ]; then
  die "Faltan las cabeceras X11. Instalalas manualmente con:
  pkg install x11-repo && pkg install libx11 libxft libxext xorgproto"
fi

need_cmd git make clang pkg-config readelf
need_file "$TMX_PREFIX/include/X11/Xlib.h"
need_file "$FAKE_USR/lib/tclConfig.sh"
need_file "$FAKE_USR/lib/libtcl8.6.so"

rm -rf "$HOME/tk"

log "Clonando Tk 8.6.18"
git clone --branch core-8-6-18 --depth 1 https://github.com/tcltk/tk.git
cd "$HOME/tk/unix" || exit 1

make clean 2>/dev/null || true

export CC="${CC:-clang}"
export CPPFLAGS="-I$FAKE_USR/include -I$TMX_PREFIX/include -I$TMX_PREFIX/include/X11"
export CFLAGS="-fPIC -fPIE -Oz -ffile-prefix-map=$DESTDIR="
export LDFLAGS="-pie -Wl,-z,max-page-size=16384 -Wl,-z,common-page-size=16384 -L$FAKE_USR/lib -L$TMX_PREFIX/lib"
export PKG_CONFIG_PATH="$FAKE_USR/lib/pkgconfig:$TMX_PREFIX/lib/pkgconfig:${PKG_CONFIG_PATH:-}"
export LD_LIBRARY_PATH="$FAKE_USR/lib:$TMX_PREFIX/lib:${LD_LIBRARY_PATH:-}"

log "Configurando Tk con X11"
./configure \
  --prefix="$APP_PREFIX" \
  --enable-shared \
  --enable-threads \
  --disable-symbols \
  --with-tcl="$FAKE_USR/lib" \
  CC="$CC" \
  CPPFLAGS="$CPPFLAGS" \
  CFLAGS="$CFLAGS" \
  LDFLAGS="$LDFLAGS"

log "Compilando Tk (binarios y librerias; se omite la regla de docs)"
make binaries libraries -j"$JOBS"

log "Instalando Tk"
make install-binaries DESTDIR="$DESTDIR"
make install-libraries DESTDIR="$DESTDIR"
make install-private-headers DESTDIR="$DESTDIR"

log "Ajustando tkConfig.sh"
if [ -f "$FAKE_USR/lib/tkConfig.sh" ]; then
  sed -i "s|$HOME/tk/unix|$APP_PREFIX/lib|g" "$FAKE_USR/lib/tkConfig.sh"
  sed -i "s|$HOME/tk|$APP_PREFIX/include|g" "$FAKE_USR/lib/tkConfig.sh"
  sed -i "s|$DESTDIR||g" "$FAKE_USR/lib/tkConfig.sh"
fi

log "Creando enlace wish"
if [ -f "$FAKE_USR/bin/wish8.6" ] && [ ! -e "$FAKE_USR/bin/wish" ]; then
  ln -sf wish8.6 "$FAKE_USR/bin/wish"
fi

log "Verificando Tk"
ls -lh "$FAKE_USR/lib/libtk8.6.so"
ls -lh "$FAKE_USR/lib/tkConfig.sh"
find "$FAKE_USR/include" \( -name 'tk.h' -o -name 'tkDecls.h' \) | sort
ls -lh "$FAKE_USR/bin"/wish*

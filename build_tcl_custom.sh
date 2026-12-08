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

case "$DESTDIR" in
  *fake_root64*)
    die "DESTDIR=$DESTDIR es la cadena ILP64. Este script es para fake_root (LP64)."
    ;;
esac

cd "$HOME" || exit 1

mkdir -p "$FAKE_USR/lib" "$FAKE_USR/bin" "$FAKE_USR/include"

# No se ejecuta "pkg update": puede degradar GCC 16.
need_cmd git make clang pkg-config readelf

rm -rf "$HOME/tcl"

log "Clonando Tcl 8.6.18"
git clone --branch core-8-6-18 --depth 1 https://github.com/tcltk/tcl.git
cd "$HOME/tcl/unix" || exit 1

make clean 2>/dev/null || true

export CC="${CC:-clang}"
export CPPFLAGS="-I$FAKE_USR/include -I$TMX_PREFIX/include"
export CFLAGS="-fPIC -fPIE -Oz -ffile-prefix-map=$DESTDIR="
export LDFLAGS="-pie -Wl,-z,max-page-size=16384 -Wl,-z,common-page-size=16384 -L$FAKE_USR/lib -L$TMX_PREFIX/lib"
export PKG_CONFIG_PATH="$FAKE_USR/lib/pkgconfig:$TMX_PREFIX/lib/pkgconfig:${PKG_CONFIG_PATH:-}"

log "Configurando Tcl"
./configure \
  --prefix="$APP_PREFIX" \
  --enable-shared \
  --disable-symbols \
  CC="$CC" \
  CPPFLAGS="$CPPFLAGS" \
  CFLAGS="$CFLAGS" \
  LDFLAGS="$LDFLAGS"

log "Compilando Tcl"
make -j"$JOBS"

log "Instalando binarios y librerias sin docs"
make install-binaries DESTDIR="$DESTDIR"
make install-libraries DESTDIR="$DESTDIR"

log "Instalando headers privados"
make install-private-headers DESTDIR="$DESTDIR"

log "Ajustando tclConfig.sh"
if [ -f "$FAKE_USR/lib/tclConfig.sh" ]; then
  sed -i "s|$HOME/tcl/unix|$APP_PREFIX/lib|g" "$FAKE_USR/lib/tclConfig.sh"
  sed -i "s|$HOME/tcl|$APP_PREFIX/include|g" "$FAKE_USR/lib/tclConfig.sh"
  sed -i "s|$DESTDIR||g" "$FAKE_USR/lib/tclConfig.sh"
fi

log "Creando enlace tclsh si hace falta"
if [ -f "$FAKE_USR/bin/tclsh8.6" ] && [ ! -e "$FAKE_USR/bin/tclsh" ]; then
  ln -sf tclsh8.6 "$FAKE_USR/bin/tclsh"
fi

# init.tcl es necesario para los runtime Tcl/Tk de OCCT y de otras herramientas.
INIT_TCL=$(find "$FAKE_USR/lib" -maxdepth 2 -name 'init.tcl' 2>/dev/null | head -n1)
if [ -z "$INIT_TCL" ]; then
  warn "init.tcl no encontrado; copiando manualmente desde el codigo fuente"
  mkdir -p "$FAKE_USR/lib/tcl8.6"
  cp -r "$HOME/tcl/library/"* "$FAKE_USR/lib/tcl8.6/"
else
  log "init.tcl encontrado en $INIT_TCL"
fi

log "Verificando instalacion"
ls -lh "$FAKE_USR/lib/libtcl8.6.so"
ls -lh "$FAKE_USR/lib/tclConfig.sh"
find "$FAKE_USR/include" -name 'tcl.h' | head -n 5
ls -lh "$FAKE_USR/bin"/tclsh*

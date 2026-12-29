#!/usr/bin/env bash
# Open CASCADE 8.0.2 completo para CAD/Gmsh + DRAWEXE -b headless (sin Tk ni X11).
# Requiere Tcl 8.6.19 ya instalado en $prefix para habilitar BUILD_MODULE_Draw=ON.
source "$(dirname "$0")/android.sh" "$@"

test -s "$prefix/lib/libtcl8.6.so" || { echo "Falta libtcl8.6.so; ejecuta tcl.sh primero" >&2; exit 1; }
test -s "$prefix/include/tcl.h" || { echo "Falta tcl.h; ejecuta tcl.sh primero" >&2; exit 1; }

cmake -S "$src/occt" -B "$build/occt" "${cmake_args[@]}" \
  -DBUILD_LIBRARY_TYPE=Shared \
  -DBUILD_USE_PCH=ON \
  -DBUILD_MODULE_FoundationClasses=ON \
  -DBUILD_MODULE_ModelingData=ON \
  -DBUILD_MODULE_ModelingAlgorithms=ON \
  -DBUILD_MODULE_Visualization=ON \
  -DBUILD_MODULE_ApplicationFramework=ON \
  -DBUILD_MODULE_DataExchange=ON \
  -DBUILD_MODULE_Draw=ON \
  -DUSE_TK=OFF \
  -DUSE_FREETYPE=OFF \
  -DUSE_FREEIMAGE=OFF \
  -DUSE_OPENGL=OFF \
  -DUSE_GLES2=OFF \
  -DUSE_TBB=OFF \
  -DUSE_VTK=OFF \
  -DUSE_FFMPEG=OFF \
  -DUSE_OPENVR=OFF \
  -DBUILD_DOC_Overview=OFF \
  -DBUILD_SAMPLES_QT=OFF \
  -DBUILD_SAMPLES_MFC=OFF \
  -D3RDPARTY_TCL_DIR="$prefix" \
  -D3RDPARTY_TCL_INCLUDE_DIR="$prefix/include" \
  -D3RDPARTY_TCL_LIBRARY_DIR="$prefix/lib" \
  -D3RDPARTY_TCL_LIBRARY="$prefix/lib/libtcl8.6.so" \
  -DINSTALL_TCL=OFF \
  -DINSTALL_DIR="$prefix" \
  -DINSTALL_DIR_LIB=lib \
  -DINSTALL_DIR_INCLUDE=include/opencascade \
  -DINSTALL_DIR_BIN=bin \
  -DCMAKE_CXX_FLAGS_RELEASE="-O1 -DNDEBUG"

cmake --build "$build/occt" --parallel "$jobs"
cmake --install "$build/occt"

test -f "$prefix/include/opencascade/Standard_Version.hxx"
for lib in TKernel TKBRep TKMesh TKDESTEP TKDEIGES TKDESTL TKDraw TKTopTest TKXSDRAW TKXSDRAWSTEP TKXSDRAWIGES TKXDEDRAW; do
  test -s "$prefix/lib/lib$lib.so" || { echo "Falta lib$lib.so" >&2; exit 1; }
done
# Garantizar binario DRAWEXE (OCCT puede instalarlo como DRAWEXE-8.0.2 + symlink DRAWEXE)
draw_bin="$prefix/bin/DRAWEXE"
if [[ -L "$draw_bin" ]]; then
  real_draw="$(readlink -f "$draw_bin")"
  rm -f "$draw_bin"
  cp -a "$real_draw" "$draw_bin"
fi
test -x "$draw_bin" || { echo "Falta $draw_bin" >&2; exit 1; }
bash "$tools_dir/check-elf.sh" "$abi" "$draw_bin" "$prefix/lib/libTKDraw.so" "$prefix/lib/libTKernel.so"

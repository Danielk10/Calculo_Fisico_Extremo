#!/usr/bin/env bash
# Conjunto CAD para Gmsh. STEP e IGES arrastran los módulos OCAF necesarios.
source "$(dirname "$0")/android.sh" "$@"
cmake -S "$src/occt" -B "$build/occt" "${cmake_args[@]}" \
  -DOPENGL_USE_GLES2=ON -DUSE_TK=OFF -DUSE_FREETYPE=OFF -DUSE_FREEIMAGE=OFF \
  -DUSE_TBB=OFF -DBUILD_MODULE_Draw=OFF -DBUILD_MODULE_Visualization=OFF \
  -DBUILD_MODULE_ApplicationFramework=OFF -DBUILD_MODULE_DataExchange=OFF \
  -DBUILD_ADDITIONAL_TOOLKITS="TKDESTEP TKDEIGES TKDESTL" -DBUILD_USE_PCH=ON \
  -DBUILD_LIBRARY_TYPE=Shared -DINSTALL_DIR="$prefix" -DINSTALL_DIR_LIB=lib \
  -DINSTALL_DIR_INCLUDE=include/opencascade -DINSTALL_DIR_BIN=bin \
  -DCMAKE_CXX_FLAGS_RELEASE="-O1 -DNDEBUG"
cmake --build "$build/occt" --parallel "$jobs"
cmake --install "$build/occt"
test -f "$prefix/include/opencascade/Standard_Version.hxx"
for lib in TKernel TKBRep TKMesh TKDESTEP TKDEIGES; do test -s "$prefix/lib/lib$lib.so"; done

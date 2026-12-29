#!/usr/bin/env bash
# MGIS 2.2.3 (MFrontGenericInterfaceSupport) para Code_Aster 17.6.
# Desactiva FindTFEL en CMake para evitar que intente ejecutar tfel-config de
# Android sobre el anfitrión Linux cuando TFEL ya está instalado en el prefijo.
source "$(dirname "$0")/android.sh" "$@"
rm -rf "$build/mgis"
cmake -S "$src/mgis" -B "$build/mgis" "${cmake_args[@]}" \
  -DCMAKE_CXX_STANDARD=17 \
  -DCMAKE_CXX_STANDARD_REQUIRED=ON \
  -DUSE_EXTERNAL_COMPILER_FLAGS=ON \
  -Dmarch=native_AVAILABLE=OFF \
  -DCMAKE_DISABLE_FIND_PACKAGE_TFEL=ON \
  -DCMAKE_C_FLAGS="$flags -O2" \
  -DCMAKE_CXX_FLAGS="$flags -O2" \
  -Denable-portable-build=ON \
  -Denable-website=OFF \
  -Denable-c-bindings=ON \
  -Denable-fortran-bindings=OFF \
  -Denable-python-bindings=OFF \
  -Denable-fenics-bindings=OFF \
  -Denable-julia-bindings=OFF \
  -Denable-testing=OFF
cmake --build "$build/mgis" --parallel "$jobs"
cmake --install "$build/mgis"
test -s "$prefix/lib/libMFrontGenericInterface.so"
test -s "$prefix/include/MGIS/Config-c.h"
test -s "$prefix/include/MGIS/Behaviour/Behaviour.hxx"
bash "$tools_dir/check-elf.sh" "$abi" "$prefix/lib"/libMFrontGenericInterface*.so

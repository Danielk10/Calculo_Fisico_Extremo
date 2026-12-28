#!/usr/bin/env bash
# MGIS 2.2.3 (MFrontGenericInterfaceSupport) para Code_Aster 17.6.
source "$(dirname "$0")/android.sh" "$@"
cmake -S "$src/mgis" -B "$build/mgis" "${cmake_args[@]}" \
  -DCMAKE_CXX_STANDARD=17 \
  -DCMAKE_CXX_STANDARD_REQUIRED=ON \
  -DCMAKE_C_FLAGS="$flags -O2" \
  -DCMAKE_CXX_FLAGS="$flags -O2" \
  -Denable-portable-build=ON \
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

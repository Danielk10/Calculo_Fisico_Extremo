#!/usr/bin/env bash
# TFEL 4.2.6 / MFront: compila una vez la herramienta mfront del anfitrión
# (para generar C++ de leyes .mfront durante la compilación de Code_Aster)
# y compila en modo cruzado las bibliotecas y el binario mfront de Android.
source "$(dirname "$0")/android.sh" "$@"

host_tfel="$work/host/tfel"
if [[ ! -f "$host_tfel/.built" ]]; then
  if [[ -f "$work/host/tfel-build/CMakeCache.txt" ]] && grep -q 'android-sdk' "$work/host/tfel-build/CMakeCache.txt"; then
    rm -rf "$work/host/tfel-build"
  fi
  mkdir -p "$work/host/tfel-build"
  (
    unset CC CXX AR RANLIB STRIP READELF PKG_CONFIG_LIBDIR PKG_CONFIG_PATH
    cmake -G Ninja -S "$src/tfel" -B "$work/host/tfel-build" \
      -DCMAKE_C_COMPILER=cc -DCMAKE_CXX_COMPILER=c++ \
      -DCMAKE_BUILD_TYPE=Release \
      -DCMAKE_INSTALL_PREFIX="$host_tfel" \
      -DCMAKE_CXX_STANDARD=17 \
      -DTFEL_DL_LIBRARY=dl \
      -DTFEL_APPEND_VERSION=OFF \
      -Denable-portable-build=ON \
      -Denable-static=OFF \
      -Denable-testing=OFF \
      -Denable-python=OFF \
      -Denable-python-bindings=OFF \
      -Denable-fortran=OFF \
      -Denable-fortran-bindings=OFF \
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
    cmake --build "$work/host/tfel-build" --parallel "$jobs"
    cmake --install "$work/host/tfel-build"
  )
  test -x "$host_tfel/bin/mfront"
  touch "$host_tfel/.built"
fi

cmake -S "$src/tfel" -B "$build/tfel" "${cmake_args[@]}" \
  -DCMAKE_CXX_STANDARD=17 \
  -DCMAKE_CXX_STANDARD_REQUIRED=ON \
  -DCMAKE_C_FLAGS="$flags -O2" \
  -DCMAKE_CXX_FLAGS="$flags -O2" \
  -DTFEL_DL_LIBRARY=dl \
  -DTFEL_APPEND_VERSION=OFF \
  -Denable-portable-build=ON \
  -Denable-static=OFF \
  -Denable-testing=OFF \
  -Denable-python=OFF \
  -Denable-python-bindings=OFF \
  -Denable-fortran=OFF \
  -Denable-fortran-bindings=OFF \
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

cmake --build "$build/tfel" --parallel "$jobs"
cmake --install "$build/tfel"

for lib in libTFELSystem.so libTFELUtilities.so libTFELMaterial.so libAsterInterface.so; do
  test -s "$prefix/lib/$lib" || { echo "Falta $lib" >&2; exit 1; }
done
test -x "$prefix/bin/mfront" || { echo "Falta $prefix/bin/mfront" >&2; exit 1; }

# Wrapper de tfel-config ejecutable en el anfitrión que devuelve rutas y libs Android.
mkdir -p "$prefix/share"
cat > "$prefix/share/tfel-config-android" <<EOS
#!/usr/bin/env bash
set -eu
out=()
for arg in "\$@"; do
  case "\$arg" in
    --cppflags)  out+=(-DTFEL_ARCH64) ;;
    --includes)  out+=(-I$prefix/include) ;;
    --oflags0)   out+=(-O2) ;;
    --libs)      out+=(-L$prefix/lib) ;;
    --material)  out+=(-lTFELMaterial -lTFELMath -lTFELNUMODIS) ;;
    --utilities) out+=(-lTFELUtilities -lTFELGlossary) ;;
    --system)    out+=(-lTFELSystem) ;;
    --library-path) printf '%s\n' "$prefix/lib"; exit 0 ;;
    --include-path) printf '%s\n' "$prefix/include"; exit 0 ;;
    --version)   printf '%s\n' "4.2.6"; exit 0 ;;
  esac
done
printf '%s\n' "\${out[*]}"
EOS
if [[ "$abi" == "armeabi-v7a" || "$abi" == "x86" ]]; then
  sed -i 's/-DTFEL_ARCH64/-DTFEL_ARCH32/g' "$prefix/share/tfel-config-android"
fi
chmod +x "$prefix/share/tfel-config-android"

bash "$tools_dir/check-elf.sh" "$abi" "$prefix/lib"/libTFEL*.so "$prefix/lib/libAsterInterface.so" "$prefix/bin/mfront"

#!/usr/bin/env bash
# Code_Aster 17.6.0 secuencial con OpenMP Fortran (libgomp única), MUMPS 5.7.3,
# METIS 64-bit, SCOTCH 7.0.4, OpenBLAS, HDF5 1.14.6, MED 6.0.1, NumPy 1.26.4 y TFEL/MGIS.
source "$(dirname "$0")/fortran.sh" "$@"
for dep in "$prefix/lib/libopenblas.so" "$prefix/lib/libhdf5.so" \
           "$prefix/lib/libmedC.so" "$prefix/lib/libmed.so" \
           "$prefix/lib/libmetis.so" "$prefix/lib/libscotch.so" \
           "$prefix/lib/libscotcherr.so" "$prefix/lib/libesmumps.so" \
           "$prefix/lib/libpord.so" "$prefix/lib/libmpiseq.so" \
           "$prefix/lib/libmumps_common.so" "$prefix/lib/libdmumps.so" \
           "$prefix/lib/libzmumps.so" "$prefix/lib/libsmumps.so" \
           "$prefix/lib/libcmumps.so" "$prefix/lib/libpython3_11.so" \
           "$prefix/lib/libgfortran.so" "$prefix/lib/libgomp.so" \
           "$prefix/lib/python3.11/site-packages/numpy/__init__.py"; do
  test -s "$dep" || { echo "Falta dependencia: $dep" >&2; exit 1; }
done

hostpy="$work/host/py311/bin/python3.11"
"$hostpy" -c 'import sys; assert sys.version_info[:3] == (3,11,18)'

case "$abi" in
  arm64-v8a)   dest_cpu=aarch64 ;;
  armeabi-v7a) dest_cpu=armv7 ;;
  x86_64)      dest_cpu=x86_64 ;;
  x86)         dest_cpu=i686 ;;
  riscv64)     dest_cpu=riscv64 ;;
esac

atools="$build/aster-tools"
abuild="$build/aster"
mkdir -p "$atools" "$abuild" "$build/tmp"

rt_libs="$prefix/lib:$prefix/lib/aster:$prefix/lib64/aster:$abuild/release/bibfor:$abuild/release/bibc:$abuild/release/bibcxx:$abuild/release/libs:$abuild/release/mfront"
py_path="$src/python/Lib:$prefix/lib:$prefix/lib/python3.11/site-packages:$prefix/lib/aster:$prefix/lib64/aster"

cat > "$atools/android-exec.sh" <<EOS
#!/usr/bin/env bash
export TIMEOUT="\${TIMEOUT:-900}"
export RUNTIME_LIBS="$rt_libs\${LD_LIBRARY_PATH:+:\$LD_LIBRARY_PATH}"
export RUNTIME_PYTHONPATH="$py_path\${PYTHONPATH:+:\$PYTHONPATH}"
export OMP_NUM_THREADS="\${OMP_NUM_THREADS:-1}"
export OPENBLAS_NUM_THREADS="\${OPENBLAS_NUM_THREADS:-1}"
exec bash "$tools_dir/run-android.sh" "$abi" "\$@"
EOS

cat > "$atools/android-python.sh" <<EOS
#!/usr/bin/env bash
export TIMEOUT="\${TIMEOUT:-900}"
export RUNTIME_LIBS="$rt_libs\${LD_LIBRARY_PATH:+:\$LD_LIBRARY_PATH}"
export RUNTIME_PYTHONPATH="$py_path\${PYTHONPATH:+:\$PYTHONPATH}"
export OMP_NUM_THREADS="\${OMP_NUM_THREADS:-1}"
export OPENBLAS_NUM_THREADS="\${OPENBLAS_NUM_THREADS:-1}"
exec bash "$tools_dir/run-android.sh" "$abi" "$prefix/bin/python3.11" "\$@"
EOS

cat > "$atools/python3.11-config" <<EOS
#!/usr/bin/env bash
out=()
for arg in "\$@"; do
  case "\$arg" in
    --prefix|--exec-prefix) printf '%s\n' "$prefix"; exit 0 ;;
    --includes) out+=(-I$prefix/include/python3.11) ;;
    --cflags)   out+=(-I$prefix/include/python3.11 -fPIC) ;;
    --ldflags)  out+=(-L$prefix/lib -lpython3_11 -lm) ;;
    --libs)     out+=(-lpython3_11 -lm) ;;
    --extension-suffix) printf '%s\n' ".cpython-311.so"; exit 0 ;;
    --abiflags) printf '\n'; exit 0 ;;
    --configdir) printf '%s\n' "$prefix/lib"; exit 0 ;;
    --embed) ;;
  esac
done
printf '%s\n' "\${out[*]}"
EOS
chmod +x "$atools/android-exec.sh" "$atools/android-python.sh" "$atools/python3.11-config"

mfront_args=(--disable-mfront)
tfel_cfg="$prefix/share/tfel-config-android"
[[ -x "$tfel_cfg" ]] || tfel_cfg="$build/tfel/tfel-config-android"
if [[ -x "$work/host/tfel/bin/mfront" && -x "$tfel_cfg" && \
      -s "$prefix/lib/libTFELSystem.so" && -s "$prefix/lib/libMFrontGenericInterface.so" ]]; then
  mkdir -p "$atools/tfelhome/bin"
  rm -f "$atools/tfelhome/bin/mfront"
  cat > "$atools/tfelhome/bin/mfront" <<EOS
#!/usr/bin/env bash
export LD_LIBRARY_PATH="$work/host/tfel/lib\${LD_LIBRARY_PATH:+:\$LD_LIBRARY_PATH}"
exec "$work/host/tfel/bin/mfront" "\$@"
EOS
  chmod +x "$atools/tfelhome/bin/mfront"
  ln -sfn "$tfel_cfg" "$atools/tfelhome/bin/tfel-config"
  ln -sfn "$prefix/lib" "$atools/tfelhome/lib"
  ln -sfn "$prefix/include" "$atools/tfelhome/include"
  export TFELHOME="$atools/tfelhome"
  mfront_args=(--enable-mfront)
fi

export PATH="$atools:$prefix/bin:$PATH"
export PYTHON_CONFIG="$atools/python3.11-config"
export ASTER_ANDROID_EXEC="$atools/android-exec.sh"
export ASTER_ANDROID_FORTRAN_OPENMP=1
export ASTER_ANDROID_DEST_CPU="$dest_cpu"
export ASTER_BLAS_INT_SIZE=4
export ASTER_MUMPS_INT_SIZE=4
export ASTER_TMPDIR="$build/tmp"
export TMPDIR="$build/tmp"
export ENABLE_MPI=0
export ENABLE_ALL=0

export CFLAGS="$flags -O2 -I$prefix/include"
export CXXFLAGS="$flags -O2 -I$prefix/include"
export FCFLAGS="-fPIC -O2 -fallow-argument-mismatch -I$prefix/include -I$prefix/include_seq"
export FFLAGS="$FCFLAGS"
export LINKFLAGS="-Wl,-z,max-page-size=16384,-z,relro,-z,now -L$prefix/lib"
export LIBPATH_HDF5="$prefix/lib"
export INCLUDES_HDF5="$prefix/include"
export LIBPATH_MED="$prefix/lib"
export INCLUDES_MED="$prefix/include"
export LIBPATH_METIS="$prefix/lib"
export INCLUDES_METIS="$prefix/include"
export LIBPATH_SCOTCH="$prefix/lib"
export INCLUDES_SCOTCH="$prefix/include"
export LIBPATH_MUMPS="$prefix/lib"
export INCLUDES_MUMPS="$prefix/include $prefix/include_seq"
export LIBPATH_MATH="$prefix/lib"
export INCLUDES_MATH="$prefix/include"
export LIBPATH_MGIS="$prefix/lib"
export INCLUDES_MGIS="$prefix/include"
export LIBPATH_PYEMBED="$prefix/lib"
export INCLUDES_PYEMBED="$prefix/include/python3.11"
export LIB_PYEMBED="python3_11"

cd "$src/aster"
if [[ "${ASTER_SKIP_CONFIGURE:-0}" != "1" || ! -f "$abuild/c4che/release_cache.py" ]]; then
  "$hostpy" ./waf.engine configure \
    -o "$abuild" \
    --prefix="$prefix" \
    --libdir="$prefix/lib" \
    --python="$atools/android-python.sh" \
    --disable-mpi \
    --enable-openmp \
    --disable-lto \
    --maths-libs=openblas \
    --enable-hdf5 \
    --enable-med \
    --enable-metis \
    --enable-scotch \
    --enable-mumps \
    --disable-petsc \
    --disable-parmetis \
    --without-hg \
    "${mfront_args[@]}"
fi

"$hostpy" ./waf.engine build_release -j "$jobs"
"$hostpy" ./waf.engine install_release -j "$jobs"

aster_libdir="$prefix/lib/aster"
if [[ ! -d "$aster_libdir" && -d "$prefix/lib64/aster" ]]; then
  ln -sfn ../lib64/aster "$aster_libdir"
fi
test -s "$aster_libdir/libaster.so"
test -s "$aster_libdir/libbibfor.so"
test -s "$aster_libdir/elem.1"
bash "$tools_dir/check-elf.sh" "$abi" "$aster_libdir"/*.so
"$bin/llvm-nm" -D --defined-only "$prefix/lib/libgomp.so" | grep ' GOMP_parallel$' >/dev/null
if "$READELF" -d "$aster_libdir/libaster.so" "$aster_libdir/libbibfor.so" | grep 'libomp\.so' >/dev/null; then
  echo "Code_Aster enlazó libomp.so por error" >&2; exit 1
fi

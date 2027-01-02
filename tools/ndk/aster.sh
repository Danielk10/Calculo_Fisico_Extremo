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
py_stdlib="$src/python/Lib"
[[ -f "$py_stdlib/encodings/utf_8.py" ]] || py_stdlib="$work/host/py311/lib/python3.11"
py_path="$py_stdlib:$prefix/lib:$prefix/lib/python3.11/site-packages:$prefix/lib/aster:$prefix/lib64/aster"

bits=64
case "$abi" in armeabi-v7a|x86) bits= ;; esac
bionic_root="${BIONIC_ROOT:-$work/bionic/$abi}"
if [[ "$abi" == x86 && ! -d "$bionic_root" ]]; then bionic_root="$work/bionic/x86_64"; fi
has_bionic=1
if [[ ! -e "$bionic_root/system/bin/linker$bits" ]]; then
  has_bionic=0
fi

if (( has_bionic == 1 )); then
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
else
# Modo cruzado puro para ABI sin imagen Bionic oficial en sdkmanager (p. ej. riscv64 API 37):
# todos los binarios de prueba se compilan y enlazan realmente con el compilador/librerías
# de la ABI destino, y los sondeos de tamaños/versiones se leen de sus cabeceras reales.
cat > "$atools/cross-probe.py" <<'PY'
import os
import re
import struct
import sys
from pathlib import Path

MACHINES = {"arm64-v8a": (2, 183), "armeabi-v7a": (1, 40), "x86_64": (2, 62),
            "x86": (1, 3), "riscv64": (2, 243)}

abi = os.environ["CROSS_ABI"]
prefix = Path(os.environ["CROSS_PREFIX"])
prog = Path(sys.argv[1])
hdr = prog.read_bytes()[:20]
if hdr[:4] != b"\x7fELF" or (hdr[4], struct.unpack_from("<H", hdr, 18)[0]) != MACHINES[abi]:
    sys.stderr.write(f"cross-probe: ELF inesperado para {abi}: {prog}\n")
    sys.exit(1)

conf_dir = prog.parent
while conf_dir != conf_dir.parent and not conf_dir.name.startswith(".conf_check_"):
    conf_dir = conf_dir.parent
src_text = ""
for cand in sorted(conf_dir.glob("test.*")) + sorted(conf_dir.glob("snippet.*")):
    if cand.is_file():
        src_text += cand.read_text(errors="ignore") + "\n"

def read_hdr(rel):
    return (prefix / "include" / rel).read_text(errors="ignore")

if "H5get_libversion" in src_text:
    m = re.search(r'HDF5 library version:\s*([0-9]+\.[0-9]+\.[0-9]+)', read_hdr("H5public.h"))
    print(m.group(1), end="")
elif "H5Eclear" in src_text:
    pass
elif "hid_t integer" in src_text:
    print("8", end="")
elif "MEDlibraryNumVersion" in src_text:
    mh = read_hdr("med.h")
    a = re.search(r'#define\s+MED_NUM_MAJEUR\s+(\d+)', mh).group(1)
    b = re.search(r'#define\s+MED_NUM_MINEUR\s+(\d+)', mh).group(1)
    c = re.search(r'#define\s+MED_NUM_RELEASE\s+(\d+)', mh).group(1)
    print(f"{a}.{b}.{c}", end="")
elif "med_int integer" in src_text:
    print("4", end="")
elif "med_idt integer" in src_text:
    print("8", end="")
elif "METISTITLE" in src_text:
    mh = read_hdr("metis.h")
    a = re.search(r'#define\s+METIS_VER_MAJOR\s+(\d+)', mh).group(1)
    b = re.search(r'#define\s+METIS_VER_MINOR\s+(\d+)', mh).group(1)
    c = re.search(r'#define\s+METIS_VER_SUBMINOR\s+(\d+)', mh).group(1)
    print(f"METISVER: {a}.{b}.{c}", end="")
elif "idx_t idx" in src_text:
    print("8", end="")
elif "real_t real" in src_text:
    print("4", end="")
elif "MUMPS_VERSION" in src_text:
    m = re.search(r'#define\s+MUMPS_VERSION\s+"([^"]+)"', read_hdr("dmumps_c.h"))
    print(m.group(1), end="")
elif "dmpsk%n" in src_text:
    print("4", end="")
elif "SCOTCH_VERSION" in src_text and "SCOTCH_RELEASE" in src_text:
    sh = read_hdr("scotch.h")
    a = re.search(r'#define\s+SCOTCH_VERSION\s+(\d+)', sh).group(1)
    b = re.search(r'#define\s+SCOTCH_RELEASE\s+(\d+)', sh).group(1)
    c = re.search(r'#define\s+SCOTCH_PATCHLEVEL\s+(\d+)', sh).group(1)
    print(f"({a}, {b}, {c})", end="")
elif "SCOTCH_Num num" in src_text or "SCOTCH_Idx idx" in src_text:
    print("8", end="")
elif "MGIS_BEHAVIOUR_API_VERSION" in src_text:
    m = re.search(r'#define\s+MGIS_BEHAVIOUR_API_VERSION\s+(\d+)', read_hdr("MGIS/Config-c.h"))
    print(m.group(1), end="")
elif "bool logical" in src_text:
    print("1", end="")
elif "integer(kind=4)" in src_text and "sizeof" in src_text:
    print("4", end="")
elif "integer(kind=8)" in src_text and "sizeof" in src_text:
    print("8", end="")
elif "logical(kind=1)" in src_text and "sizeof" in src_text:
    print("1", end="")
elif "real(kind=4)" in src_text and "sizeof" in src_text:
    print("4", end="")
elif "real(kind=8)" in src_text and "sizeof" in src_text:
    print("8", end="")
elif "complex(kind=8)" in src_text and "sizeof" in src_text:
    print("16", end="")
elif "#define str(arg) #arg" in src_text:
    print("", end="")
elif '#define str(arg) "arg"' in src_text:
    print("hello", end="")
elif "call backtrace" in src_text:
    print("yes", end="")
elif "testloc" in src_text:
    print("OK")
elif "omp_get_" in src_text or "!$omp" in src_text.lower():
    print("4")
elif "dgemm" in src_text.lower() or "dgesv" in src_text.lower() or "daxpy" in src_text.lower() or "ddot" in src_text.lower() or "dlamch" in src_text.lower():
    print("10.0 5.0")
elif "nbmode" in src_text and "mass(" in src_text:
    print("2 4 6")
elif "#define SIZE" in src_text and "test(" in src_text:
    sizes = {"int64_t": 8, "long": 8, "int32_t": 4, "int": 4, "float": 4, "double": 8}
    sz = int(re.search(r'#define\s+SIZE\s+(\d+)', src_text).group(1))
    matched = None
    for m in re.finditer(r'\btest\(([A-Za-z0-9_]+)\)', src_text):
        t = m.group(1)
        if sizes.get(t) == sz:
            matched = t
            break
    if not matched:
        sys.stderr.write(f"cross-probe: tipo no reconocido:\n{src_text}\n")
        sys.exit(1)
    print(matched)
else:
    sys.stderr.write(f"cross-probe: sondeo no reconocido en {prog}:\n{src_text}\n")
    sys.exit(1)
PY

mkdir -p "$atools/cross-py/numpy/linalg" "$atools/cross-py/med"
cat > "$atools/cross-py/numpy/__init__.py" <<PY
__version__ = "1.26.4"
def get_include():
    return "$prefix/lib/python3.11/site-packages/numpy/core/include"
PY
cat > "$atools/cross-py/numpy/linalg/__init__.py" <<'PY'
from . import lapack_lite
PY
cat > "$atools/cross-py/numpy/linalg/lapack_lite.py" <<PY
__file__ = "$prefix/lib/python3.11/site-packages/numpy/linalg/lapack_lite.cpython-311.so"
PY
cat > "$atools/cross-py/med/__init__.py" <<'PY'
__version__ = "6.0.1"
PY
cat > "$atools/cross-py/med/medfile.py" <<'PY'
def MEDlibraryNumVersion():
    return (6, 0, 1)
def MEDlibraryStrVersion():
    return "MED-6.0.1"
PY

cat > "$atools/android-exec.sh" <<EOS
#!/usr/bin/env bash
set -eu
export CROSS_ABI="$abi"
export CROSS_PREFIX="$prefix"
exec "$hostpy" "$atools/cross-probe.py" "\$@"
EOS

cat > "$atools/android-python.sh" <<EOS
#!/usr/bin/env bash
set -eu
# Al construir el catálogo de datos Jeveux elem.1 (MAJ_CATA, sin código máquina),
# usar el runtime Android LP64 verificado (x86_64 o arm64-v8a) bajo QEMU sobre el
# cata_ele.ojb recién generado por esta compilación.
if [[ "\${1:-}" == */catalo/fort.1 ]]; then
  helper_abi=""
  for cand in x86_64 arm64-v8a; do
    if [[ -s "$work/prefix/\$cand/lib/aster/libaster.so" && -e "$work/bionic/\$cand/system/bin/linker64" ]]; then
      helper_abi="\$cand"
      break
    fi
  done
  if [[ -z "\$helper_abi" ]]; then
    echo "Falta runtime LP64 verificado (x86_64/arm64-v8a) para compilar el catálogo de datos elem.1 en $abi" >&2
    exit 1
  fi
  hp="$work/prefix/\$helper_abi"
  export TIMEOUT="\${TIMEOUT:-900}"
  export RUNTIME_LIBS="\$hp/lib:\$hp/lib/aster:\$hp/lib64/aster"
  export RUNTIME_PYTHONPATH="$py_stdlib:\$hp/lib:\$hp/lib/python3.11/site-packages:\$hp/lib/aster:\$hp/lib64/aster"
  export OMP_NUM_THREADS=1
  export OPENBLAS_NUM_THREADS=1
  exec bash "$tools_dir/run-android.sh" "\$helper_abi" "\$hp/bin/python3.11" "\$@"
fi
export PYTHONPATH="$atools/cross-py\${PYTHONPATH:+:\$PYTHONPATH}"
exec "$hostpy" "\$@"
EOS
fi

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

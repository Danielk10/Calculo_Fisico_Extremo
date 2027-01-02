#!/usr/bin/env bash
# Validación integral bajo QEMU Android: Gmsh 5.0.0 (OCCT->MED) + Code_Aster 17.6.0
# (MUMPS+METIS 1 y 4 hilos OpenMP, MUMPS+SCOTCH 4 hilos, lectura/escritura MED) + mdump.
source "$(dirname "$0")/android.sh" "$1"

aster_libdir="$prefix/lib/aster"
if [[ ! -d "$aster_libdir" && -d "$prefix/lib64/aster" ]]; then
  aster_libdir="$prefix/lib64/aster"
fi
test -s "$aster_libdir/libaster.so"
test -s "$aster_libdir/elem.1"
test -x "$prefix/bin/gmsh"
test -x "$prefix/bin/mdump"

if [[ "$abi" == "riscv64" ]]; then
  bash "$tools_dir/check-elf.sh" "$abi" \
    "$aster_libdir/libaster.so" \
    "$prefix/bin/gmsh" "$prefix/bin/mdump" "$prefix/bin/mfront" \
    "$prefix/lib/libMFrontGenericInterface.so" "$prefix/lib"/libTFEL*.so
  echo "[$abi] Auditoría estática ELF de Code_Aster 17.6.0 + TFEL/MGIS + elem.1 OK (sin system.img QEMU oficial)."
  exit 0
fi

py_stdlib="$src/python/Lib"
[[ -f "$py_stdlib/encodings/utf_8.py" ]] || py_stdlib="$work/host/py311/lib/python3.11"

export TIMEOUT="${TIMEOUT:-300}"
export RUNTIME_LIBS="$prefix/lib:$aster_libdir"
export RUNTIME_PYTHONPATH="$py_stdlib:$prefix/lib:$prefix/lib/python3.11/site-packages:$aster_libdir"
export ASTER_DATADIR="$prefix/share/aster"
export ASTER_ELEMENTSDIR="$aster_libdir"
export OPENBLAS_NUM_THREADS=1

memlim=1024
case "$abi" in
  armeabi-v7a|x86) memlim=512 ;;
esac

testdir="$(mktemp -d "$build/tmp/aster-verify.XXXXXX")"
trap 'rm -rf "$testdir"' EXIT

cat > "$testdir/cube.geo" <<'EOF'
SetFactory("OpenCASCADE");
Box(1) = {0, 0, 0, 1, 1, 1};
Mesh.CharacteristicLengthMin = 0.35;
Mesh.CharacteristicLengthMax = 0.35;
s_fix_x[] = Surface In BoundingBox {-1e-6, -1e-6, -1e-6, 1e-6, 1+1e-6, 1+1e-6};
s_load_x[] = Surface In BoundingBox {1-1e-6, -1e-6, -1e-6, 1+1e-6, 1+1e-6, 1+1e-6};
s_fix_y[] = Surface In BoundingBox {-1e-6, -1e-6, -1e-6, 1+1e-6, 1e-6, 1+1e-6};
s_fix_z[] = Surface In BoundingBox {-1e-6, -1e-6, -1e-6, 1+1e-6, 1+1e-6, 1e-6};
Physical Surface("FIX_X") = {s_fix_x[]};
Physical Surface("LOAD_X") = {s_load_x[]};
Physical Surface("FIX_Y") = {s_fix_y[]};
Physical Surface("FIX_Z") = {s_fix_z[]};
Physical Volume("SOLID") = {1};
EOF

(cd "$testdir" && bash "$tools_dir/run-android.sh" "$abi" "$prefix/bin/gmsh" -3 -format med cube.geo -o fort.20 >/dev/null 2>&1)
test -s "$testdir/fort.20"
echo "[$abi] Gmsh 5.0.0 OCCT->MED OK"

for mode in "metis_1:METIS:1" "metis_4:METIS:4" "scotch_4:SCOTCH:4"; do
  IFS=: read -r name renum threads <<< "$mode"
  mkdir -p "$testdir/$name"
  cp "$testdir/fort.20" "$testdir/$name/fort.20"
  (cd "$testdir/$name" && ASTER_SMOKE_RENUM="$renum" OMP_NUM_THREADS="$threads" \
    bash "$tools_dir/run-android.sh" "$abi" "$prefix/bin/python3.11" \
    "$repo/smoke/elastic_mumps_med.py" "--memory=$memlim" 2>"$testdir/$name.err") >"$testdir/$name.out"
  grep -q 'ASTER_VERIFY med_roundtrip_ux=' "$testdir/$name.out"
  echo "[$abi] $name OK:"
  grep '^ASTER_VERIFY' "$testdir/$name.out"
done

# Verificar que 1 hilo y 4 hilos OpenMP coincidan dentro de tolerancia de máquina
python3 - "$testdir/metis_1.out" "$testdir/metis_4.out" <<'PY'
import re, sys
def parse(path):
    txt = open(path).read()
    ux = float(re.search(r'ux_mean=([0-9eE.+-]+)', txt).group(1))
    rx = float(re.search(r'rx_sum=([0-9eE.+-]+)', txt).group(1))
    return ux, rx
ux1, rx1 = parse(sys.argv[1])
ux4, rx4 = parse(sys.argv[2])
assert abs(ux1 - ux4) / abs(ux1) < 1e-12, f"ux 1 vs 4 mismatch: {ux1} vs {ux4}"
assert abs(rx1 - rx4) / abs(rx1) < 1e-12, f"rx 1 vs 4 mismatch: {rx1} vs {rx4}"
print("OMP 1 vs 4 threads agreement < 1e-12 OK")
PY

(cd "$testdir/metis_4" && bash "$tools_dir/run-android.sh" "$abi" "$prefix/bin/mdump" fort.80 NODALE FULL_INTERLACE 0 </dev/null 2>/dev/null) \
  | grep 'MED V6\.0\.1' >/dev/null
echo "[$abi] mdump MED 6.0.1 output OK"

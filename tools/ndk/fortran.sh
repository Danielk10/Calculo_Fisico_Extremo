#!/usr/bin/env bash
# GCC emite ensamblador, el ensamblador integrado y el enlazador son del NDK.
source "$(dirname "${BASH_SOURCE[0]}")/android.sh" "$@"
fcdir="$build/gnu"
compiler="$work/host/gcc16/usr/bin/$gnu-gfortran-16"
test -x "$compiler" || { echo "Falta $compiler" >&2; exit 1; }
case "$abi" in
    arm64-v8a)   fopts="-ffixed-x18 -mno-outline-atomics" ;;
    armeabi-v7a) fopts="-march=armv7-a -mfpu=neon -mfloat-abi=softfp -mthumb" ;;
    x86)         fopts="-march=i686 -msse3 -mfpmath=sse" ;;
    x86_64)      fopts="-march=x86-64 -msse4.2 -mpopcnt" ;;
    riscv64)     fopts="-march=rv64gc -mabi=lp64d" ;;
esac
mkdir -p "$fcdir"
cat > "$fcdir/as" <<EOS
#!/usr/bin/env bash
set -eu
args=()
while ((\$#)); do
 case "\$1" in
   -o) args+=(-o "\$2"); shift ;;
   -|*.s|*.S) args+=("\$1") ;;
 esac
 shift
done
exec "$CC" -c -x assembler "\${args[@]}"
EOS
cat > "$fcdir/gfortran" <<EOS
#!/usr/bin/env bash
exec "$compiler" -B"$fcdir/" $fopts -fPIC -ffile-prefix-map="$work"=. "\$@"
EOS
chmod +x "$fcdir/as" "$fcdir/gfortran"
export FC="$fcdir/gfortran" F77="$fcdir/gfortran"
export GFORTRAN="$FC"

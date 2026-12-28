#!/usr/bin/env bash
# GCC emite ensamblador, el ensamblador integrado y el enlazador son del NDK.
# Cuando se invoca sin -c/-S/-E (modo enlace), compila fuentes Fortran a .o
# con gfortran-16 y enlaza con el clang del NDK contra libgfortran.so/libgomp.so.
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
set -eu
compiler="$compiler"
fcdir="$fcdir"
work="$work"
cc="$CC"
prefix="$prefix"
fopts=($fopts)

# Modo compilación pura o consulta de versión/rutas.
compile_only=0
if (( \$# == 0 )); then compile_only=1; fi
if (( \$# == 1 )) && [[ "\$1" == "-v" ]]; then compile_only=1; fi
for a in "\$@"; do
  case "\$a" in
    -c|-S|-E|-M|-MM|-fsyntax-only|--version|-version|-dumpversion|-dumpmachine|-dumpspecs|-print-*|-help|--help)
      compile_only=1
      break
      ;;
  esac
done
if (( compile_only == 1 )); then
  filtered=()
  has_src_or_c=0
  for a in "\$@"; do
    case "\$a" in
      -flto|-flto=*|-ffat-lto-objects) ;;
      -c|-S) has_src_or_c=1; filtered+=("\$a") ;;
      *) filtered+=("\$a") ;;
    esac
  done
  if (( has_src_or_c == 1 )); then
    exec "\$compiler" -B"\$fcdir/" "\${fopts[@]}" -fPIC -fno-lto -ffile-prefix-map="\$work"=. "\${filtered[@]}"
  fi
  exec "\$compiler" -B"\$fcdir/" "\${fopts[@]}" -fPIC -ffile-prefix-map="\$work"=. "\${filtered[@]}"
fi

# Modo enlace: separa fuentes Fortran, opciones Fortran y argumentos de enlace Android.
tmpdir="\$(mktemp -d)"
trap 'rm -rf "\$tmpdir"' EXIT
fc_flags=()
fc_srcs=()
cc_args=()
is_shared=0
is_static=0
use_omp=0
nostdlib=0

while (( \$# )); do
  a="\$1"
  shift
  case "\$a" in
    -o|-L|-l|-I|-J|-Wl,-soname|-soname)
      val="\${1:-}"
      shift || true
      case "\$a" in
        -I|-J) fc_flags+=("\$a" "\$val") ;;
        -o)    cc_args+=(-o "\$val") ;;
        -L|-l) cc_args+=("\$a" "\$val") ;;
        *)     cc_args+=("\$a" "\$val") ;;
      esac
      ;;
    -shared)
      is_shared=1
      cc_args+=(-shared)
      ;;
    -static)
      is_static=1
      cc_args+=(-static)
      ;;
    -nostdlib|-nodefaultlibs)
      nostdlib=1
      cc_args+=("\$a")
      ;;
    -fopenmp)
      use_omp=1
      fc_flags+=(-fopenmp)
      ;;
    -I*|-D*|-U*|-J*|-cpp|-w|-fdefault-*|-fallow-*|-ffree-*|-ffixed-*|-fimplicit-*|-Wimplicit-interface|-Wintrinsic-shadow|-fno-aggressive-loop-optimizations|-fbacktrace|-fcheck=*|-fbounds-check|-finit-*|-fconvert=*|-frecord-marker=*|-fmax-errors=*|-fdollar-ok|-fno-underscoring|-std=*)
      fc_flags+=("\$a")
      ;;
    -O*|-g*|-fPIC|-fpic|-fno-lto|-flto*|-m*)
      fc_flags+=("\$a")
      ;;
    -Wl,-rpath,*|-Wl,-rpath-link,*)
      # Android no usa RPATH/RUNPATH del anfitrión.
      ;;
    -Wl,-rpath|-rpath)
      shift || true
      ;;
    -L*|-l*|-Wl,*|-pthread|-rdynamic|-pie|-fPIE|-v)
      cc_args+=("\$a")
      ;;
    -W*)
      fc_flags+=("\$a")
      ;;
    *.f|*.F|*.f90|*.F90|*.f95|*.F95|*.f03|*.F03|*.f08|*.F08|*.for|*.FOR)
      fc_srcs+=("\$a")
      ;;
    *)
      cc_args+=("\$a")
      ;;
  esac
done

obj_idx=0
compiled_objs=()
for s in "\${fc_srcs[@]}"; do
  obj="\$tmpdir/fc_\${obj_idx}.o"
  obj_idx=\$((obj_idx + 1))
  "\$compiler" -B"\$fcdir/" "\${fopts[@]}" -fPIC -ffile-prefix-map="\$work"=. "\${fc_flags[@]}" -c "\$s" -o "\$obj"
  compiled_objs+=("\$obj")
done

link_cmd=("\$cc" "-Wl,-z,max-page-size=16384,-z,relro,-z,now")
if (( is_shared == 0 && is_static == 0 )); then
  link_cmd+=(-fPIE -pie)
fi
link_cmd+=("\${compiled_objs[@]}" "\${cc_args[@]}")
if (( nostdlib == 0 )); then
  link_cmd+=(-L"\$prefix/lib")
  if (( is_static == 1 )); then
    [[ -s "\$prefix/lib/libgfortran.a" ]] && link_cmd+=("\$prefix/lib/libgfortran.a")
    if (( use_omp == 1 )) && [[ -s "\$prefix/lib/libgomp.a" ]]; then
      link_cmd+=("\$prefix/lib/libgomp.a")
    fi
    [[ -s "\$prefix/lib/libbacktrace.a" ]] && link_cmd+=("\$prefix/lib/libbacktrace.a")
  else
    [[ -s "\$prefix/lib/libgfortran.so" ]] && link_cmd+=(-lgfortran)
    if [[ -s "\$prefix/lib/libgomp.so" ]]; then
      if (( use_omp == 1 )); then
        link_cmd+=(-lgomp)
      else
        link_cmd+=(-Wl,--as-needed -lgomp -Wl,--no-as-needed)
      fi
    fi
  fi
  link_cmd+=(-lm -ldl)
fi
exec "\${link_cmd[@]}"
EOS
chmod +x "$fcdir/as" "$fcdir/gfortran"
export FC="$fcdir/gfortran" F77="$fcdir/gfortran"
export GFORTRAN="$FC"

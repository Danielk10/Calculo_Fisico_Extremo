#!/usr/bin/env bash
source "$(dirname "$0")/android.sh" "$1"
shift
if (( $# == 0 )); then
  set -- gomp check-fortran libgfortran check-runtime python hdf5 openblas tcl freetype freeimage rapidjson draco onetbb vtk occt metis scotch mumps numpy med tfel mgis gmsh aster
fi
failed=0
for task in "$@"; do
    case "$task" in gomp|check-fortran|libgfortran|check-runtime|python|hdf5|openblas|tcl|freetype|freeimage|rapidjson|draco|onetbb|vtk|occt|metis|scotch|mumps|numpy|med|tfel|mgis|gmsh|aster) ;; *) exit 2 ;; esac
    log="$work/logs/$task-$abi.log"
    echo "[$abi] $task"
    if bash "$tools_dir/$task.sh" "$abi" >"$log" 2>&1; then
        echo "[$abi] $task OK"
        if [[ "${CAE_CLEAN_BUILD:-1}" == "1" ]]; then
            case "$task" in
                gomp|libgfortran|python|hdf5|openblas|tcl|freetype|freeimage|draco|onetbb|vtk|occt|metis|scotch|mumps|numpy|med|tfel|mgis|gmsh|aster)
                    rm -rf "$build/$task"
                    ;;
            esac
        fi
    else
        echo "[$abi] $task ERROR" >&2
        grep -Em 12 'error:|CMake Error|FAILED:|undefined symbol|^configure: error' "$log" | cut -c 1-300 >&2 || :
        tail -c 2200 "$log" >&2
        failed=1
        break
    fi
done
exit "$failed"

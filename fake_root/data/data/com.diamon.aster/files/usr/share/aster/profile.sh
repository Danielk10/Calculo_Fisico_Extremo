# created by waf using data/wscript

# to avoid recursive calls
if [ ! -z "${ASTER_PROFILE_LOADED}" ]; then
    return
fi

# Prefijo deducido de la ubicacion de este archivo (../.. desde share/aster).
ASTER_PROFILE_PREFIX=$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")/../.." && pwd)




remove_path()
{
    # usage: remove_path value pattern1 [pattern2 [...]]
    #     Returns the 'value' with excluding the given patterns.
    #     Example of use: export PATH=$(remove_path "${PATH}" ${HOME}/local)
    if [ ${#} -lt 2 ]
    then
        echo ${1}
        return
    fi
    local values=${1}
    shift

    local i
    for i in ${@}
    do
        values=$(echo ${values} | tr ":" "\n" | grep -v -F ${i} | tr "\n" ":" | sed -e "s%:\+%:%g;s%^:%%g;s%:$%%g")
    done

    echo ${values}
}

LD_LIBRARY_PATH=${ASTER_PROFILE_PREFIX}/lib:${ASTER_PROFILE_PREFIX}/lib/aster:${LD_LIBRARY_PATH}:.
export LD_LIBRARY_PATH

# Exclude paths to 'python2.7'.
PYTHONPATH=$(remove_path "${PYTHONPATH}" python2.7)

PYTHONPATH=${ASTER_PROFILE_PREFIX}/lib/aster:${PYTHONPATH}:.
export PYTHONPATH

# sometimes one should not change PYTHONHOME under SALOME environment...
PYTHONHOME=/data/data/com.termux/files/usr
export PYTHONHOME

# as PYTHONHOME is changed, path to 'python' must preceed all others if a
# subprocess calls it
PATH=/data/data/com.termux/files/usr/bin:${PATH}
export PATH

ASTER_LIBDIR=${ASTER_PROFILE_PREFIX}/lib/aster
export ASTER_LIBDIR

ASTER_DATADIR=${ASTER_PROFILE_PREFIX}/share/aster
export ASTER_DATADIR

ASTER_LOCALEDIR=${ASTER_PROFILE_PREFIX}/share/locale/aster
export ASTER_LOCALEDIR

ASTER_ELEMENTSDIR=${ASTER_PROFILE_PREFIX}/lib/aster
export ASTER_ELEMENTSDIR



# to avoid recursive calls
export ASTER_PROFILE_LOADED=1

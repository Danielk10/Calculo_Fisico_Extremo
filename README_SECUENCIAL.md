# Code_Aster 15.5.0 - cadena secuencial para Termux

Esta carpeta contiene **9 scripts independientes** para compilar Code_Aster
15.5.0 secuencial. Cada script se puede ejecutar solo: no hay `common.sh` ni un
lanzador `build_all.sh`; se ejecutan manualmente en orden.

El orden sí es obligatorio porque cada script consume lo que deja el anterior.
Los scripts también están en el repositorio `~/Calculo_Fisico_Extremo`.

No se compilan OpenMPI, PMIx, PRRTE, PT-SCOTCH, ParMETIS ni ScaLAPACK en esta
cadena. Los scripts opcionales de herramientas (Tcl/Tk, TFEL, OCCT, Gmsh) y de
la cadena MPI están documentados en `README_HERRAMIENTAS.md`.

## Versiones fijadas

| Componente | Version / revision |
|---|---|
| OpenBLAS | 0.3.34 (`v0.3.34`, commit `e0166008...`) |
| Boost | 1.92.0 |
| NumPy | 1.26.4 |
| HDF5 | **1.14.6** (`hdf5_1.14.6`, commit `7bf34044...`) |
| METIS | rama `code_aster`, commit `699afe383cc8` |
| SCOTCH | 6.0.4, commit `357ab97e9827` |
| MUMPS | rama `for_aster`, commit `768dcb88317b` (5.2.1) |
| MED | 6.0.1 (`v6.0.1`, commit `2802c288...`) |
| Code_Aster | 15.5.0, SHA-256 `9d4344b0...` |

## Estado final (6 de diciembre de 2026)

- Instalación completa en `fake_root/data/data/com.diamon.aster/files/usr`
  y dependencias en `~/aster-deps`.
- `smoke/verify_install.sh` pasa: librerías, símbolos de MUMPS, dependencias,
  alineación a 16 KB, `run_aster --version` y smoke test `DEBUT()/FIN()` con
  `DIAGNOSTIC JOB : OK` y `EXECUTION_CODE_ASTER_EXIT=0`.
- `elem.1` (36 MB) generado e instalado en `lib/aster/elem.1`.
- La variante OpenMP se compiló sobre este `fake_root` el 6 de diciembre de
  2026 y pasó `smoke/verify_install.sh` y el smoke con `OMP_NUM_THREADS=4`.
- Las fuentes (`src-15.5.0`, `mumps-aster`) y los archivos temporales se
  eliminaron tras verificar. Los registros de compilación no se incluyen en el
  repositorio.

## Decisiones importantes

- **Cada script es autocontenido.** Define sus propias rutas y funciones. No
  depende de `common.sh` ni de un lanzador comun.
- **HDF5 se fija en 1.14.6.** No se usa `master` (2.3.0) y **no** se aplica el
  parche `IF (FALSE)` al chequeo de version de MED. Si HDF5 no es 1.14, el
  script de MED aborta con un mensaje claro.
- **No se ejecuta `pkg update`.** Tampoco se instala `gcc-default-14`, para no
  degradar el GCC/GCC-Fortran 16 ya instalado.
- **No se clona Code_Aster completo.** Se descarga el archivo del tag 15.5.0 y
  se verifica su SHA-256.
- **METIS, SCOTCH y MUMPS se fijan por commit.** No se usan ramas movibles.
- **MUMPS `for_aster` 5.2.1 se compila con enteros de 32 bits.** Su
  `dmumps_struc.h` declara `INTEGER(4)` explícito para `N`, `IRN` y `JCN`.
  Por eso Code_Aster usa `ASTER_MUMPS_INT_SIZE=4`. Code_Aster, en cambio, se
  compila con `-fdefault-integer-8` (enteros internos de 8 bytes, como exige
  su diseño en plataformas de 64 bits). Sin ese flag, `ASTERINTEGER` y
  `ASTERINTEGER4` son ambos `int` y `JeveuxAllowedTypes.h` falla por
  redefinición de la plantilla. METIS y SCOTCH van en 64 bits, y MUMPS adapta
  sus llamadas de ordenación. `NNZ`/`MUMPS_INT8` siguen siendo de 64 bits.
- **MUMPS necesita `ORDERINGSC`, no solo `ORDERINGSF`.** Los archivos `.c` de
  MUMPS (`mumps_metis.c`, `mumps_metis64.c`, `mumps_scotch.c`,
  `mumps_scotch64.c`, `mumps_pord.c`) se compilan con `$(ORDERINGSC)`. Si el
  `Makefile.inc` solo define `ORDERINGSF`, esos wrappers quedan vacíos y
  `libmumps_common.so` conserva símbolos indefinidos como
  `mumps_metis_kway_64_`, `mumps_scotch_64_` o `mumps_pordf_`; el error solo
  aparece al cargar `libaster` (`dlopen failed: cannot locate symbol ...`).
  El script define `ORDERINGSC = -Dmetis -Dpord -Dscotch` y también
  `IORDERINGSC = $(IMETIS) $(IPORD) $(ISCOTCH)` (necesario para que
  `mumps_pord.c` encuentre `space.h`). `RESUME=1` reutiliza `~/mumps-aster` y
  conserva los objetos si el build se interrumpe; sin `RESUME=1` se borra y se
  clona de nuevo.
- **El `mpif.h` de `include_seq` va primero en `CPPFLAGS`.** Es el stub
  secuencial de MUMPS/libseq. Si el `mpif.h` de OpenMPI de Termux se cuela
  antes, el configure no lo encuentra completo y desactiva MUMPS en silencio
  (`ASTER_HAVE_MUMPS` indefinido). El script fuerza `--enable-mumps` y
  verifica la configuración generada.
- **La cadena es secuencial (sin MPI).** El paso 9 (`build_codeaster_openmp.sh`)
  compila Code_Aster con OpenMP solo en Fortran; el resto de la cadena no usa
  OpenMP. `waf configure` usa `--disable-openmp` a propósito para que waf no
  añada `-fopenmp` a clang/clang++ ni enlace `libomp`; `-fopenmp` y `libgomp`
  se añaden manualmente en los flags de Fortran.
- Se separan `EXE_LDFLAGS` y `SHARED_LDFLAGS` en las dependencias y se usa
  alineacion de 16 KB (`max-page-size` y `common-page-size`).

## Parches especificos de Termux/Android

Estas correcciones se aplican automaticamente en
`build_codeaster_openmp.sh` antes de `./waf configure` o entre
`./waf build` y `./waf install`:

- **Python 3.11 y formatos `#`:** `bibc/supervis/aster_core_module.c` define
  `PY_SSIZE_T_CLEAN` antes de `Python.h` y convierte las longitudes de
  `Py_BuildValue("s#s#...")` a `Py_ssize_t`. Sin esto, Python devuelve `NULL`
  y `utprin_` termina en SIGSEGV al imprimir cualquier mensaje.
- **Longitudes ocultas de cadenas C/Fortran:** gfortran 16 usa el tipo entero
  por defecto para las longitudes ocultas de `character(len=*)`. Con
  `-fdefault-integer-8` son de 8 bytes; Code_Aster 15.5 las declara como
  `unsigned int` (4 bytes). clang solo escribe 4 bytes en la pila y gfortran
  lee basura en los 4 altos, corrompiendo los identificadores de mensaje
  (`JEVEUX_45` se convertia en `JEVEUX_45\0ComputePartitionInfo...`). El
  script parchea `bibfor/wscript` para generar
  `ASTER_C_STRING_SIZE=size_t` y verifica la cabecera.
- **Alias obsoletos de NumPy:** NumPy 1.26 elimino `numpy.int`,
  `numpy.float` y `numpy.complex`. Code_Aster 15.5 los usa en
  `code_aster/Cata/Language/SyntaxChecker.py` y en
  `code_aster/Utilities/base_utils.py`; el script los sustituye por los
  tipos nativos equivalentes.
- **Limite JEVEUX del catalogo:** Android reserva ~11.5 GB de `VmSize` al
  importar `code_aster.Commands`, aunque el RSS sea de decenas de MB.
  `catalo/wscript` usa `memlim=32768` MB en 64 bits.
- **Copia del catalogo con `--destdir`:** `catalo/wscript` copia `elem.1`
  mediante un post-build propio que no pasa por las tareas de instalacion de
  waf. El script antepone `Options.options.destdir` para que el catalogo
  acabe en `$HOME/fake_root/...` y no en el prefijo real inexistente.
- **Memoria real en Android:** `bibc/utilitai/mempid.c` usa `VmRSS`/`VmHWM`
  en lugar de `VmSize`/`VmPeak`, para que el limite JEVEUX de los calculos
  normales (por ejemplo 512 MB) siga siendo util. El buffer de lectura sube a
  4096 bytes.
- **Tabla de unidades de Fortran:** `libbibfor.so` se enlaza con
  `libgfortran.a` completa mediante un objeto relocatable combinado
  (`ld -r --whole-archive`). En Bionic, `libbibfor` definia
  `_gfortran_st_open` pero importaba `_gfortran_st_inquire`/`_gfortran_st_close`
  de las MUMPS; cada copia tiene su propia tabla de unidades y OPEN/INQUIRE
  dejaban de ser coherentes. El relink se hace despues de `./waf build` y
  antes de `./waf install`, y se verifica que no queden simbolos
  `_gfortran_*` indefinidos.

## Prerrequisitos

El entorno debe tener GCC/GCC-Fortran 16, Clang, CMake, Ninja, Git, Mercurial,
`patchelf`, `pkg-config`, `zlib`, `bison`, `flex`, `libopenblas` y las librerias
de Termux `libandroid-shmem` y `libandroid-posix-semaphore`.

Ejemplo de instalacion (sin `pkg update`):

```bash
pkg install -y \
  clang cmake ninja git wget tar make pkg-config patchelf \
  binutils grep sed coreutils findutils gawk zlib bison flex \
  libopenblas libandroid-shmem libandroid-posix-semaphore python3.11

# GCC 16 (si no esta instalado; no usar gcc-default-14):
pkg install -y gcc-16

# Mercurial no suele estar en los repositorios de Termux:
python3 -m pip install --user mercurial
```

Comprueba las versiones:

```bash
gcc --version | head -1
gfortran --version | head -1
clang --version | head -1
hg --version | head -1
```

## Orden de compilacion

Son **9 pasos**. Ejecuta uno, revisa el resultado y continua con el siguiente:

```bash
chmod +x *.sh

./build_openblas_custom.sh
./build_boost_custom.sh
./build_numpy_custom.sh
./build_hdf5_custom.sh
./build_metis_custom_64.sh
./build_scotch_custom_sequential_64.sh
./build_mumps_custom_sequential.sh
./build_medfile_custom.sh
./build_codeaster_openmp.sh
```

Cuando el prefijo esté completo, comprueba el entorno con
`./smoke/preflight_deps.sh` (los detalles de validación están en
`VALIDACION.md`). El preflight falla mientras falten artefactos, así que no se
ejecuta al principio de una cadena desde cero:

```bash
./smoke/preflight_deps.sh
```

El orden no es arbitrario:

1. **OpenBLAS** deja `libopenblas.so` en `fake_root`.
2. **Boost** instala `libboost_python311.so` en `~/aster-deps/boost`.
3. **NumPy** se instala en el `site-packages` de Python 3.11 y usa OpenBLAS.
4. **HDF5 1.14.6** debe existir antes de MED.
5. **METIS** debe existir antes de MUMPS.
6. **SCOTCH** debe existir antes de MUMPS.
7. **MUMPS secuencial** necesita OpenBLAS, METIS y SCOTCH.
8. **MED 6.0.1** necesita HDF5 1.14.6.
9. **Code_Aster** necesita todo lo anterior, Boost y NumPy incluidos.

Cada script comprueba sus dependencias directas y aborta con un mensaje claro
si falta algo. No intenta compilar dependencias ajenas ni borra `fake_root`.

## OpenMP (paso 9)

El paso 9 compila **solo Code_Aster** con OpenMP sobre las dependencias ya
instaladas en `fake_root`:

```bash
./build_codeaster_openmp.sh
```

El script:

1. Mantiene `--disable-openmp` en `waf configure` para que waf **no** añada
   `-fopenmp` a clang/clang++ ni enlace `libomp`.
2. Compila solo Fortran con `-fopenmp -DASTER_HAVE_OPENMP`.
3. Enlaza `libbibfor.so` con **gfortran**, que incluye `libgomp.a` de forma
   estatica. No hay `libgomp.so` en Termux y no se usa `libomp`.
4. Verifica `GOMP_parallel` en `libbibfor.so` y que `libaster.so` no dependa
   de `libomp`.

Esta build se verificó con `smoke/verify_install.sh` y con
`smoke/smoke_4cpus.export` (`OMP_NUM_THREADS=4`, `OPENBLAS_NUM_THREADS=1`);
ambos terminaron con `DIAGNOSTIC JOB : OK`.

La comparación automática 1 vs N núcleos está en `smoke/run_parallel_compare.sh`:

```bash
./smoke/run_parallel_compare.sh --jobs 4
```

El script **no crea respaldos**: instala sobre `fake_root`. Si quieres
conservar una build anterior, copia `fake_root` antes de ejecutarlo.

En ejecucion, reparte los 4 nucleos entre OpenMP y OpenBLAS, por ejemplo:

```bash
export OMP_NUM_THREADS=4
export OPENBLAS_NUM_THREADS=1
"$FAKE_USR/bin/run_aster" caso.export
```

Los detalles y la justificacion estan en
`NOTA_RECOMPILACION_CODE_ASTER_OPENMP.md`.

## Espacio y limpieza

La cadena completa suele necesitar mas de 8 GB libres entre fuentes, objetos y
`fake_root`. Si ya existe un `fake_root` con HDF5 2.x, no lo reutilices:

```bash
rm -rf "$HOME/fake_root"
```

Si quieres conservar otras dependencias, al menos elimina las bibliotecas y
cabeceras de HDF5/MED antiguas y vuelve a compilar MED y Code_Aster.

Las fuentes se dejan en `$HOME` para poder recompilar. Cuando termines:

```bash
rm -rf "$HOME/OpenBLAS-0.3.34" \
       "$HOME/hdf5-1.14.6" \
       "$HOME/metis-aster" \
       "$HOME/scotch-6.0.4" \
       "$HOME/mumps-aster" \
       "$HOME/med-6.0.1" \
       "$HOME/medfile-build" \
       "$HOME/src-15.5.0"
```

`build_boost_custom.sh` y `build_numpy_custom.sh` borran sus propias fuentes
después de instalar. No borres `~/aster-deps` ni `~/fake_root` si quieres
conservar la instalacion.

## Verificaciones que hacen los scripts

- `check_elf_16k`: comprueba que todos los segmentos `LOAD` tengan alineacion
  de al menos 16 KB.
- `check_hdf5_1_14`: lee `H5public.h` y aborta si HDF5 no es 1.14.x.
- `verify_git_commit`: comprueba el commit exacto de OpenBLAS, HDF5 y MED.
- METIS/SCOTCH/MUMPS se verifican con `hg id -i`.
- Se comprueba `SCOTCH_Num` de 64 bits, `IDXTYPEWIDTH=64` en METIS y que la
  interfaz de MUMPS `for_aster` tenga `N` de 32 bits y `NNZ`/`MUMPS_INT8` de
  64 bits.
- Code_Aster verifica el SHA-256 del archivo fuente antes de extraerlo.

## Hilos de OpenBLAS en ejecución

OpenBLAS se compila con `USE_THREAD=1` y `USE_OPENMP=0`, así que usa **pthreads**,
no OpenMP. `NUM_THREADS` se fija al compilar con el valor de `nproc`, pero el
script garantiza un mínimo de **8** (se puede sobrescribir con
`OPENBLAS_MAX_THREADS`). En ejecución, OpenBLAS usa los núcleos disponibles del
teléfono hasta ese máximo.

En ejecución, el número real se controla con:

```bash
export OPENBLAS_NUM_THREADS="$(nproc)"
```

La prioridad es `OPENBLAS_NUM_THREADS` > `GOTO_NUM_THREADS` > `OMP_NUM_THREADS`.
Si no se define ninguna, OpenBLAS detecta los CPUs disponibles (hasta
`NUM_THREADS`). Si la aplicación define `OMP_NUM_THREADS=1`, conviene definir
`OPENBLAS_NUM_THREADS` explícitamente para que OpenBLAS no se quede en un hilo.

Esto acelera las llamadas BLAS de MUMPS/Code_Aster, pero **no paraleliza el
ensamblaje ni el solver completo**: la CPU se usa a ráfagas, no al 100 % todo el
tiempo. Para paralelismo completo de Code_Aster hace falta la variante MPI.

## Ejecución

`run_aster` se instala con shebang de Termux y `profile.sh` añade
`$APP_PREFIX/lib` a `LD_LIBRARY_PATH` para encontrar MUMPS, METIS, SCOTCH,
MED y HDF5. Boost sigue en `~/aster-deps/boost/lib`; si ejecutas fuera de la
app, añade también esa ruta:

```bash
export LD_LIBRARY_PATH="$HOME/aster-deps/boost/lib:$LD_LIBRARY_PATH"
"$FAKE_USR/bin/run_aster" --help
```

### Ejecución sin Termux

Para ejecutar sin Termux, usa `libs/` y el lanzador portátil:

```bash
export ASTER_FAKE_ROOT="$HOME/fake_root"
export ASTER_TMPDIR="$HOME/cache_aster"
./libs/run_aster_portable.sh --help
```

`libs/` incluye Boost, `libpython3.11`, el runtime Python 3.11 y NumPy 1.26.4;
el lanzador no usa `profile.sh` ni bash. Detalles en `libs/README.md` y
`smoke/verify_portable.sh`.

> **Clonación:** el repositorio usa Git LFS para
> `fake_root/.../lib/aster/libbibcxx.so` (233,9 MB). Ejecuta `git lfs install`
> y `git lfs pull` después de clonar. Los detalles y la comprobación del
> binario están en `README.md`, sección "Clonar el repositorio".

## Notas

- `profile.sh` se genera con rutas absolutas al prefijo. El script lo hace
  relocalizable: define `ASTER_PROFILE_PREFIX` a partir de su propia
  ubicación y lo usa en `LD_LIBRARY_PATH`, `PYTHONPATH`, `ASTER_LIBDIR`,
  `ASTER_DATADIR`, `ASTER_LOCALEDIR` y `ASTER_ELEMENTSDIR`. Así el mismo
  `fake_root` encuentra `elem.1` y los datos sin depender del prefijo real.
- Los módulos C de Code_Aster se compilan para **Python 3.11**, pero en
  Termux `python3` ya es 3.14. Mezclarlos provoca un SIGSEGV en
  `PyModule_Create2`. El script configura
  `CONFIG_PARAMETERS_python=python3.11` y parchea `run_aster`/`run_ctest`
  para elegir un intérprete 3.11 (primero el del prefijo, luego el del
  `PATH`) antes de ejecutar.
- Android no permite escribir en `/tmp`. El script exporta
  `ASTER_TMPDIR="$TMX_PREFIX/tmp"` antes de `./waf configure`, de modo que
  `share/aster/config.json` apunta al tmp de Termux. En una instalación ya
  hecha, cambia `"tmpdir"` en ese archivo o define `ASTER_TMPDIR` al
  reconfigurar.
- Los chequeos de simbolos usan `nm -D ... | grep patron >/dev/null`, no
  `grep -q`. Con `set -o pipefail`, `grep -q` sale en cuanto encuentra la
  coincidencia, `nm` recibe `SIGPIPE` y el pipeline devuelve 141 aunque el
  simbolo exista. Eso hacia fallar la verificacion de MUMPS de forma
  intermitente.
- `build_codeaster_openmp.sh` ya no exige `~/aster-deps/deps.env`. Detecta
  Python 3.11, `~/aster-deps/boost` y `numpy.get_include()` por su cuenta. Si
  existe un `deps.env` antiguo, lo reutiliza, pero no es obligatorio.
- Si falta Boost, vuelve a ejecutar `build_boost_custom.sh`. Si falta NumPy,
  vuelve a ejecutar `build_numpy_custom.sh`.
- No se toca `~/Calculo_Fisico_Extremo`. Los scripts de herramientas y de la
  cadena MPI de esa copia son opcionales y se documentan en
  `README_HERRAMIENTAS.md`; no forman parte de esta cadena secuencial.

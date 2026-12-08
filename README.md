# Calculo_Fisico_Extremo — Code_Aster 15.5.0 en Termux/Android

Guía de compilación **secuencial y OpenMP** de Code_Aster 15.5.0 para Termux
(aarch64/Android), con dependencias instaladas en `fake_root` y las externas
(Boost, Python 3.11 y NumPy) reunidas en `libs/` para ejecutar sin Termux.

La cadena secuencial y la variante **OpenMP solo en Fortran** (`libgomp`, sin
`libomp`) están **compiladas y verificadas** en este Termux.

## Variantes

| Variante | Script | Prefijo |
|---|---|---|
| Secuencial LP64 (MUMPS 32) | `build_codeaster_openmp.sh` | `fake_root` |
| Secuencial ILP64 (MUMPS 64) | `64bit/09_codeaster_64.sh` | `fake_root64` |
| Paralela LP64 (OpenMPI, MUMPS 32) | `build_codeaster_parallel_mumps32.sh` | `fake_root` |
| Paralela ILP64 (OpenMPI, MUMPS 64) | `build_codeaster_parallel_mumps64.sh` | `fake_root64` |

Las dos variantes paralelas son opcionales y requieren OpenMPI, ParMETIS,
PT-SCOTCH y ScaLAPACK; se detallan en `README_HERRAMIENTAS.md`.

## Versiones fijadas

| Componente | Versión / revisión |
|---|---|
| OpenBLAS | 0.3.34 (`e0166008...`) |
| Boost | 1.92.0 |
| NumPy | 1.26.4 |
| HDF5 | 1.14.6 (`7bf34044...`) |
| METIS | rama `code_aster`, `699afe383cc8` |
| SCOTCH | 6.0.4, `357ab97e9827` |
| MUMPS | rama `for_aster`, `768dcb88317b` (5.2.1) |
| MED | 6.0.1 (`2802c288...`) |
| Code_Aster | 15.5.0, SHA-256 `9d4344b0...` |

## Orden de compilación secuencial

Los scripts son autocontenidos y se ejecutan **en este orden**:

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

Cada paso:

- instala en `fake_root/data/data/com.diamon.aster/files/usr` mediante
  `APP_PREFIX` + `DESTDIR`;
- usa `clang`/`clang++` para C/C++ y `gfortran` para Fortran;
- no ejecuta `pkg update` ni instala `gcc-default-14`;
- no compila MPI, OpenMPI, PMIx, PRRTE, PT-SCOTCH, ParMETIS ni ScaLAPACK;
- borra únicamente su propio árbol fuente al empezar.

Code_Aster se compila con `-fdefault-integer-8` y `JOBS=$(nproc)` por defecto
(configurable con `JOBS`).

## Verificación

Con el prefijo ya compilado, comprueba las dependencias antes de ejecutar y
después de recompilar cualquier biblioteca:

```bash
./smoke/preflight_deps.sh
```

Después de compilar, ejecuta la verificación completa y la comparación 1 vs N
núcleos (detalles en `VALIDACION.md`):

```bash
bash smoke/verify_install.sh
./smoke/run_parallel_compare.sh --jobs 4
```

Comprueba binarios, shebang de Termux, símbolos de MUMPS, dependencias
resueltas, alineación de 16 KB, `run_aster --version` y un smoke test
`DEBUT()/FIN()`. La instalación secuencial validada terminó con:

```
DIAGNOSTIC JOB : OK
EXECUTION_CODE_ASTER_EXIT=0
=== INSTALACION VERIFICADA ===
```

## OpenMP (solo Fortran)

El paso 9 de la cadena es `build_codeaster_openmp.sh`. Compila **solo
Code_Aster** desde el código fuente, usando las dependencias ya instaladas en
`fake_root`:

```bash
./build_codeaster_openmp.sh
```

Características:

- No crea respaldos: instala sobre `fake_root`. Haz tu propia copia antes si
  quieres conservar una build anterior.
- Mantiene `--disable-openmp` para que waf no añada `-fopenmp` a clang/clang++.
- Compila Fortran con `-fopenmp -DASTER_HAVE_OPENMP`.
- **El enlace de `libbibfor.so` lo hace gfortran**, con `libgomp.a` estático.
- No usa `libomp`; así no se mezclan dos runtimes OpenMP.
- Verifica `GOMP_parallel` en `libbibfor.so` y que `libaster.so` no dependa de
  `libomp.so`.

La build OpenMP se compiló y verificó el **6 de diciembre de 2026**:

- `smoke/verify_install.sh` terminó con `exit=0` y `DIAGNOSTIC JOB : OK`.
- `smoke/smoke_4cpus.export` con `OMP_NUM_THREADS=4` y
  `OPENBLAS_NUM_THREADS=1` terminó con `exit=0` y `DIAGNOSTIC JOB : OK`.
- `libbibfor.so` exporta `GOMP_parallel`; `libaster.so` no depende de
  `libomp.so` ni de `libgomp.so`.

Los detalles están en `NOTA_RECOMPILACION_CODE_ASTER_OPENMP.md`.

## Ejecución sin Termux

`libs/` reúne las dependencias externas que no están en `fake_root` y el
runtime Python 3.11 + NumPy 1.26.4. Para ejecutar Code_Aster usando solo
`fake_root` + `libs/`:

```bash
export ASTER_FAKE_ROOT="$HOME/fake_root"
export ASTER_TMPDIR="$HOME/cache_aster"
./libs/run_aster_portable.sh caso.export
```

El lanzador no usa `bash`, no sourcea `profile.sh` (que fija `PYTHONHOME` y
`PATH` a Termux) y no modifica ningún binario. Ajusta `OMP_NUM_THREADS` y
`OPENBLAS_NUM_THREADS` si quieres más hilos. La verificación aislada está en
`smoke/verify_portable.sh` y el inventario en `libs/README.md`.

## Clonar el repositorio: Git LFS y `libbibcxx.so`

El repositorio no contiene solo scripts: incluye la instalación `fake_root`
completa (~1,0 GB, 14.181 archivos) y `libs/` (~48 MB). GitHub limita los
archivos normales a 100 MB, así que el binario más grande está en **Git LFS**:

```
fake_root/data/data/com.diamon.aster/files/usr/lib/aster/libbibcxx.so
233.929.088 bytes (~224 MiB)
```

### Clonación correcta

```bash
pkg install git-lfs        # Termux; en Debian/Ubuntu: sudo apt install git-lfs
git lfs install
git clone https://github.com/Danielk10/Calculo_Fisico_Extremo.git
cd Calculo_Fisico_Extremo
git lfs pull
```

`git lfs install` se ejecuta una vez por usuario; `git lfs pull` descarga los
objetos LFS que falten.

### Comprobar que el binario está completo

```bash
cd fake_root/data/data/com.diamon.aster/files/usr/lib/aster
ls -lh libbibcxx.so        # debe rondar 224M, no 130 bytes
file libbibcxx.so          # ELF 64-bit LSB shared object, ARM aarch64
cd -
git lfs ls-files --long
git lfs fsck
```

Si `ls` muestra un archivo de ~130 bytes o su contenido empieza por
`version https://git-lfs.github.com/spec/v1`, es el **puntero** y falta el
objeto LFS.

### Si ya clonaste sin LFS

```bash
git lfs install
git lfs pull
```

### No uses "Download ZIP"

El ZIP de GitHub no incluye los objetos LFS: `libbibcxx.so` quedaría como
puntero y Code_Aster fallaría al cargar `libaster.so`. Usa `git clone` +
`git lfs pull`.

Sin `libbibcxx.so` real, `libaster.so` no arranca; el resto de `fake_root` y
`libs/` sí se clona con normalidad.

## Documentación

- `README_SECUENCIAL.md`: guía detallada, decisiones, parches Android y
  solución de problemas.
- `README_HERRAMIENTAS.md`: herramientas opcionales (Tcl/Tk, TFEL, OCCT,
  Gmsh) y cadena MPI/paralela (OpenMPI, PMIx, PRRTE, ParMETIS, PT-SCOTCH,
  ScaLAPACK).
- `NOTA_RECOMPILACION_CODE_ASTER_OPENMP.md`: diseño y verificación de la
  variante OpenMP.

## Estructura del repositorio

Los 9 scripts de la cadena secuencial (el último compila Code_Aster con
OpenMP) están en la raíz. `libs/` contiene las dependencias externas y el
runtime Python para ejecutar sin Termux.

También están en la raíz los scripts de herramientas y de la cadena
MPI/paralela. Son opcionales, no forman parte de la cadena validada y se
documentan en `README_HERRAMIENTAS.md`:

- Herramientas: `build_tcl_custom.sh`, `build_tk_custom.sh`,
  `build_tfel_custom.sh`, `build_occt_custom.sh`,
  `build_gmsh_hdf5_custom.sh`.
- MPI/paralela: `build_hwloc_custom.sh`, `build_libevent_custom.sh`,
  `build_pmix_custom.sh`, `build_prrte_custom.sh`,
  `build_openmpi_5_custom.sh`, `build_parmetis_custom_64.sh`,
  `build_scotch_ptscotch_custom_64.sh`, `build_scalapack_custom.sh`,
  `build_codeaster_parallel_mumps32.sh` (LP64) y
  `build_codeaster_parallel_mumps64.sh` (ILP64).

Se eliminaron las versiones antiguas que quedaron sustituidas por los scripts
validados:

- `build_codeaster_custom.sh`
- `build_codeaster_custon_n.sh`
- `build_numpy_from_source.sh`
- `build_mumps_custom_sequential_64.sh`
- `build_mumps_customl_64.sh`
- `build_tfel_custom_cxx17.sh` (su contenido C++17 se fusionó en
  `build_tfel_custom.sh`)

## Requisitos

Termux con:

```bash
pkg install clang gfortran make cmake ninja git mercurial wget tar \
  binutils grep sed coreutils findutils gawk zlib bison flex \
  python3.11 python3.11-pip patchelf pkg-config \
  libandroid-shmem libandroid-posix-semaphore
```

No se debe ejecutar `pkg update`: el equipo validado usa GCC/GCC-Fortran 16 y
degradarlo puede romper la cadena. El `python3` de Termux es 3.14; los módulos
C de Code_Aster se compilan contra **Python 3.11** y los lanzadores eligen
explícitamente un intérprete 3.11.

Para **ejecutar** una instalación ya compilada no hace falta Termux: alcanza
con `fake_root` y `libs/` (ver "Ejecución sin Termux"). Termux solo se usa
para compilar y para el script de verificación.

## Notas Android

- `ASTER_TMPDIR` apunta a `$PREFIX/tmp` porque `/tmp` es de solo lectura.
- `profile.sh` se hace relocalizable con `ASTER_PROFILE_PREFIX`, para que
  `fake_root` encuentre `elem.1` y los directorios de datos.
- `catalo/wscript` usa un límite JEVEUX de 32768 MB y respeta `--destdir`.
- `libbibfor.so` incluye `libgfortran.a` completa para unificar la tabla de
  unidades de `OPEN`/`INQUIRE`/`CLOSE`.
- Los módulos C se compilan con `PY_SSIZE_T_CLEAN` para Python 3.11.
- Se adaptaron los alias obsoletos `numpy.int`, `numpy.float` y
  `numpy.complex` a NumPy 1.26.

## Licencia

Consulta `LICENSE`. Code_Aster y las dependencias conservan sus licencias
originales.

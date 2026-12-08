# Code_Aster 15.5 de 64 bits (ILP64) en Termux/Android

Guía de la cadena **64-bit desde cero**: Code_Aster 15.5.0 + MUMPS con enteros de
64 bits, OpenBLAS ILP64, METIS/SCOTCH de 64 bits, HDF5, MED, Boost y NumPy ILP64.

La cadena es **independiente de `~/fake_root`** (la build LP64 ya validada). No
reutiliza ninguna biblioteca, cabecera ni objeto de esa instalación. El prefijo
nuevo es:

```
~/fake_root64/data/data/com.diamon.aster/files/usr
```

y las fuentes/dependencias viven en `~/aster-deps64`.

> Cada script de `64bit/` es **autosuficiente**: define su propia configuración y
> sus utilidades. No hay `common.sh` ni dependencias entre scripts más allá del
> orden de compilación.

---

## 1. Requisitos

Paquetes de Termux (además de los que ya usa la build LP64):

```bash
pkg install clang gfortran cmake ninja make git mercurial wget \
            flex bison pkg-config python python3.11 binutils
```

Comprobaciones rápidas:

```bash
clang --version
gfortran --version
python3.11 --version
cmake --version
hg --version
```

Espacio libre recomendado: **10 GB** (fuentes + objetos + instalación). La build
completa tarda varias horas en un dispositivo móvil.

---

## 2. Orden de compilación

| Paso | Script | Versión / commit | Resultado |
|------|--------|------------------|------------|
| 01 | `01_openblas_ilp64.sh` | OpenBLAS 0.3.34 `e0166008` | `libopenblas64.so`, `openblas64.pc`, alias `libopenblas.so`/`openblas.pc` |
| 02 | `02_boost.sh` | Boost 1.92.0 | `libboost_python311.so`, `libboost_graph.so`, `libboost_container.so` |
| 03 | `03_numpy_ilp64.sh` | NumPy 1.26.4 | NumPy ILP64 en `usr/lib/python3.11/site-packages` |
| 04 | `04_hdf5.sh` | HDF5 1.14.6 `7bf34044` | `libhdf5*.so` con Fortran |
| 05 | `05_metis_64.sh` | METIS `code_aster` `699afe38` | `libmetis.so` con `IDXTYPEWIDTH=64` |
| 06 | `06_scotch_64.sh` | SCOTCH 6.0.4 `357ab97e` | `libscotch.so`, `libesmumps.so`, `SCOTCH_Num=64` |
| 07 | `07_mumps_64.sh` | MUMPS 5.2.1 `d9ab33ab` (rama `default`) | `libdmumps.so` etc. con `MUMPS_INT=64` |
| 08 | `08_med.sh` | MED 6.0.1 `2802c288` | `libmed.so`, `libmedC.so` contra HDF5 1.14 |
| 09 | `09_codeaster_64.sh` | Code_Aster 15.5.0 | `run_aster64`, `libaster.so` con MUMPS/BLAS de 64 bits |

El orden no es negociable: OpenBLAS debe existir antes de NumPy y MUMPS; METIS y
SCOTCH antes de MUMPS; HDF5 antes de MED; todo antes de Code_Aster.

---

## 3. Compilación paso a paso

Cada script se ejecuta por separado, en este orden exacto:

```bash
cd ~/Calculo_Fisico_Extremo
./64bit/01_openblas_ilp64.sh
./64bit/02_boost.sh
./64bit/03_numpy_ilp64.sh
./64bit/04_hdf5.sh
./64bit/05_metis_64.sh
./64bit/06_scotch_64.sh
./64bit/07_mumps_64.sh
./64bit/08_med.sh
./64bit/09_codeaster_64.sh
```

Cuando el prefijo esté completo, comprueba el entorno con el preflight ILP64
(detalles en `VALIDACION.md`); falla mientras falten artefactos:

```bash
./smoke/preflight_deps.sh --ilp64
```

No hay orquestador ni `common.sh`. Si un paso falla, se corrige y se vuelve a
ejecutar ese mismo script antes de continuar con el siguiente. Cada paso
reinstala sus propios artefactos en `fake_root64`.

Antes de empezar, comprueba el espacio disponible:

```bash
df -h "$HOME"
```

Cada script avisa si detecta menos espacio del recomendado para su paso, pero no
aborta; la comprobación fuerte es manual.

Variables habituales:

```bash
DESTDIR=$HOME/fake_root64        # prefijo de instalación
DEPS64=$HOME/aster-deps64        # fuentes, venv y logs
JOBS=4                           # paralelismo
KEEP_SRC=1                       # no borrar fuentes al terminar
RESUME=1                         # MUMPS: reutiliza la fuente y objetos
```

---

## 4. Ejecutar Code_Aster

```bash
~/fake_root64/data/data/com.diamon.aster/files/usr/bin/run_aster64 --version
```

O desde el repo:

```bash
./64bit/run_aster64.sh --version
./64bit/run_aster64.sh caso.export
```

El lanzador:

- deduce el prefijo si está instalado en `usr/bin/run_aster64`;
- usa `~/fake_root64/...` por defecto si se ejecuta desde el repo;
- pone primero el NumPy ILP64 de `fake_root64`;
- fija `LD_LIBRARY_PATH`, `RUNASTER_ROOT`, `ASTER_LIBDIR`, `ASTER_DATADIR`;
- usa Python 3.11 de Termux (no el runtime LP64 de `libs/python`);
- deja `OMP_NUM_THREADS=1` y `OPENBLAS_NUM_THREADS=1` salvo que se definan.

Variables útiles:

```bash
ASTER_FAKE_ROOT=$HOME/fake_root64 ./64bit/run_aster64.sh caso.export
ASTER_TMPDIR=$HOME/tmp OMP_NUM_THREADS=4 ./64bit/run_aster64.sh caso.export
ASTER_PYTHON=$PREFIX/bin/python3.11 ./64bit/run_aster64.sh caso.export
```

---

## 5. Verificación

```bash
./64bit/verify_64bit.sh
```

Compila y ejecuta comprobaciones reales contra la instalación:

- `sizeof(blasint)=8` y `USE_64BITINT=1` en OpenBLAS;
- `sizeof(MUMPS_INT)=8` y `storage_size(d%n)=64` en MUMPS;
- `sizeof(SCOTCH_Num)=8` y `metis.h` con `IDXTYPEWIDTH=64`;
- NumPy importado desde `fake_root64`, enlazado a `libopenblas64`;
- Code_Aster enlazado a `libdmumps`, con `GOMP_parallel` y sin `libomp`;
- alineación de segmentos `LOAD` a 16 KB;
- smoke test `DEBUT()/FIN()` con `DIAGNOSTIC JOB : OK`.

Para omitir el smoke (más rápido):

```bash
SMOKE_SKIP=1 ./64bit/verify_64bit.sh
```

Comparación 1 vs N núcleos con el lanzador ILP64:

```bash
./smoke/run_parallel_compare.sh --ilp64 --jobs 4
```

---

## 6. Decisiones de diseño

### Sin parchear binarios

No se usa `patchelf`, `RPATH`/`RUNPATH`, ni renombrado de símbolos. Solo se
copian o enlazan bibliotecas y se editan archivos de texto (fuentes, `wscript`,
cabeceras y `.pc`).

### OpenBLAS ILP64

- `INTERFACE64=1`, `LIBNAMESUFFIX=64`, `USE_OPENMP=0`, `DYNAMIC_ARCH=1`.
- Se obtiene `libopenblas64.so` y `openblas64.pc`.
- Se crean enlaces `libopenblas.so -> libopenblas64.so` y
  `openblas.pc -> openblas64.pc` para que MUMPS/Code_Aster usen `-lopenblas`
  sin tocar binarios.
- `openblas64.pc` se corrige para apuntar a `fake_root64`, porque OpenBLAS lo
  genera con `$APP_PREFIX`.
- Los símbolos siguen siendo `dgemm_` y `cblas_dgemm` (sin sufijo `64_`).

### NumPy ILP64

- Se compila con Meson en un venv de herramientas (`~/aster-deps64/venv-numpy`)
  para no alterar el NumPy/Cython de Termux.
- `-Duse-ilp64=true -Dblas=openblas -Dlapack=openblas -Dallow-noblas=false`.
- Se instala con `pip --target` en `fake_root64`, no en Termux.
- `PKG_CONFIG_LIBDIR` apunta solo a `~/aster-deps64/pkgconfig` para que no se
  cuele la OpenBLAS LP64 de Termux.

### MUMPS de 64 bits

- Se usa la rama mainline `default` en `d9ab33ab`, **no** `for_aster`: esa rama
  fija `INTEGER(4)` en `dmumps_struc.h` y no sirve para ILP64.
- Fortran: `-fdefault-integer-8 -DINTSIZE64`.
- C: `-DINTSIZE64`, de modo que `MUMPS_INT` es `int64_t`.
- BLAS/LAPACK: OpenBLAS ILP64; METIS/SCOTCH de 64 bits.

### Code_Aster

- `ASTER_MUMPS_INT_SIZE=8` y `ASTER_BLAS_INT_SIZE=8`.
- `-DINTSIZE64` en `CPPFLAGS` para que las cabeceras C de MUMPS declaren
  `MUMPS_INT` de 64 bits y las estructuras no queden desalineadas.
- `-fdefault-integer-8` en Fortran; `ASTER_INT_SIZE=8`.
- OpenMP solo en Fortran con `libgomp`; se verifica que no aparezca `libomp`.
- `bibfor/wscript` usa `size_t` como longitud oculta de cadenas cuando
  `ASTER_INT_SIZE=8`.
- Se mantienen los parches Android ya validados (Bionic, `backtrace`, `VmRSS`,
  `PY_SSIZE_T_CLEAN`, `catalo/wscript`, shebangs, etc.).

---

## 7. Problemas frecuentes

| Síntoma | Causa / solución |
|---------|------------------|
| GitLab devuelve HTTP 429 | Límite de peticiones. Espera y vuelve a ejecutar el paso que falló. |
| “espacio insuficiente” | Libera espacio o borra `~/aster-deps64/src`; cada script solo avisa. |
| OpenBLAS no es ILP64 | Revisa `openblas_config.h`: debe tener `OPENBLAS_USE64BITINT 1`. |
| NumPy carga el de Termux | `PYTHONPATH` debe empezar por `fake_root64/.../site-packages`; usa el lanzador. |
| Faltan `mumps_metis_kway_64_` etc. | Recompila MUMPS con `ORDERINGSC`/`IORDERINGSC`; el paso 07 lo verifica. |
| `_gfortran_*` indefinidos | El paso 09 relinka `libbibfor.so` con `libgfortran.a` + `libgomp`. |
| `metis.h` de compatibilidad | SCOTCH lo copia a `include/scotch-metis-compat/`; el paso 05 restaura el real. |
| `libomp` en `libaster.so` | Mezcla de runtimes OpenMP; reconstruye el paso 09 con `libgomp`. |
| El smoke falla por memoria | Android reserva mucho `VmSize`; el parche usa `VmRSS`. Sube `memory_limit` si hace falta. |
| `run_aster64` no encuentra Python | Define `ASTER_PYTHON=$PREFIX/bin/python3.11`. |

---

## 8. Limpieza y vuelta atrás

La build LP64 no se toca. Para descartar solo la cadena 64-bit:

```bash
rm -rf ~/fake_root64 ~/aster-deps64
```

Si quieres conservar las fuentes para depurar, usa `KEEP_SRC=1`; si no, cada
script borra su fuente al terminar (solo dentro de `~/aster-deps64/src`).

Para volver a empezar un paso concreto, basta con ejecutar su script: los pasos
reinstalan sus propios artefactos en `fake_root64`.

---

## 9. Resumen rápido

```bash
cd ~/Calculo_Fisico_Extremo
./64bit/01_openblas_ilp64.sh
./64bit/02_boost.sh
./64bit/03_numpy_ilp64.sh
./64bit/04_hdf5.sh
./64bit/05_metis_64.sh
./64bit/06_scotch_64.sh
./64bit/07_mumps_64.sh
./64bit/08_med.sh
./64bit/09_codeaster_64.sh
./64bit/verify_64bit.sh
~/fake_root64/data/data/com.diamon.aster/files/usr/bin/run_aster64 --version
```

---

## 10. Variante paralela 64-bit (OpenMPI)

`build_codeaster_parallel_mumps64.sh` compila la misma cadena ILP64, pero con
MPI activado en Code_Aster:

```bash
./build_codeaster_parallel_mumps64.sh
```

Antes deben existir en `fake_root64` ParMETIS, PT-SCOTCH, ScaLAPACK y MUMPS
compilado con MPI e `INTSIZE64`; la cadena 01–09 no los incluye porque es
secuencial. OpenMPI se toma de `fake_root` mediante `MPI_PREFIX` (su ABI C es
común); define `MPI_PREFIX=$HOME/fake_root64` si lo compilas aparte.

La variante LP64 equivalente es `build_codeaster_parallel_mumps32.sh`.

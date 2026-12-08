# Validación de Code_Aster 15.5.0

Esta guía describe cómo comprobar una instalación LP64 o ILP64 ya compilada,
cómo comparar 1 núcleo con N núcleos y qué resultados se consideran válidos. Code_Aster se mantiene en **15.5.0**; las dependencias se fijan en la
última versión compatible verificada.

## 1. Versiones de referencia

| Componente | Versión fijada | Límite de Code_Aster 15.5 |
|---|---|---|
| Code_Aster | 15.5.0 | — |
| OpenBLAS | 0.3.34 | LP64 / ILP64 |
| Boost | 1.92.0 | Python 3.11 |
| NumPy | 1.26.4 | `< 2.0` |
| HDF5 | 1.14.6 | MED 6.x exige 1.14 |
| METIS | `code_aster` 5.1.0 (`699afe38`) | major 5 |
| SCOTCH | 6.0.4 (`357ab97e`) | major 6 |
| MUMPS | `for_aster` 5.2.1 (`768dcb88`) | 5.2.1 / 5.1.2 |
| MED | 6.0.1 (`2802c288`) | 6.0.x |
| TFEL/MFront | 5.1.0 (`653f297b`) | `>= 3.2.1` |
| OCCT | 8.0.2 (`V8_0_2`) | herramienta externa |
| Tcl/Tk | 8.6.18 (`core-8-6-18`) | herramienta externa |
| Gmsh | 4.15.2 (`657c8e91`) | herramienta externa |

METIS y SCOTCH se mantienen en las revisiones `code_aster`/6.0.4 porque son las
que MUMPS `for_aster` 5.2.1 y Code_Aster 15.5 compilan y verifican en esta
cadena. Subir a METIS 5.2.1 o SCOTCH 6.1.3 exige repetir la compilación de
MUMPS y la validación completa; no se hace sin esa prueba. TFEL 5.1.0 sí se
adopta porque cumple el mínimo de MFront y se fija por commit.

## 2. Preflight sobre la instalación compilada

El preflight se ejecuta sobre un prefijo que ya contiene los artefactos. En una
cadena desde cero falla mientras falten bibliotecas, así que se usa al terminar
la compilación o después de recompilar una dependencia. Comprueba herramientas,
bibliotecas, versiones, símbolos de MUMPS, dependencias resueltas, alineación
ELF de 16 KB y espacio libre.

```bash
# Cadena LP64 (~/fake_root)
./smoke/preflight_deps.sh

# Cadena ILP64 (~/fake_root64)
./smoke/preflight_deps.sh --ilp64

# Cualquier aviso pasa a ser un fallo
./smoke/preflight_deps.sh --strict
```

Códigos de salida: `0` si no hay fallos; `1` si falta una dependencia, una
versión es incompatible, hay símbolos o dependencias rotas, o la alineación ELF
es menor de 16 KB. Los avisos (por ejemplo, espacio libre bajo o el `RUNPATH`
que inyecta el clang de Termux) no fallan salvo con `--strict`.

Variables útiles: `APP_PREFIX`, `DESTDIR`, `FAKE_USR`, `BOOST_LIB_DIR`,
`TMX_PREFIX`, `JOBS`, `MIN_FREE_GB` y `PY311_BIN`.

## 3. Verificación después de compilar

### 3.1 Cadena LP64

```bash
bash smoke/verify_install.sh
```

Comprueba:

- `run_aster`, `libaster.so`, `libbibfor.so`, `libbibcxx.so` y `libbibc.so`;
- shebang de Termux en `run_aster`;
- símbolos de ordenación de MUMPS (`mumps_metis_kway_64_`,
  `mumps_scotch_64_`, `mumps_pordf_`, `mumps_pordf_wnd_`);
- dependencias resueltas con `ldd`;
- segmentos `LOAD` alineados a 16 KB;
- `run_aster --version`;
- smoke test `DEBUT()/FIN()` con `DIAGNOSTIC JOB : OK`.

### 3.2 Cadena ILP64

```bash
./64bit/verify_64bit.sh
```

Además de lo anterior, comprueba en tiempo de ejecución:

- `sizeof(blasint) == 8` y `USE_64BITINT=1` en OpenBLAS;
- `sizeof(MUMPS_INT) == 8` y `storage_size(d%n) == 64`;
- `sizeof(SCOTCH_Num) == 8` y `IDXTYPEWIDTH=64` en `metis.h`;
- NumPy importado desde `fake_root64` y enlazado a `libopenblas64`;
- `libaster.so` enlazado a `libdmumps`, con `GOMP_parallel` y sin `libomp`;
- alineación ELF de 16 KB y smoke test.

Para omitir el smoke: `SMOKE_SKIP=1 ./64bit/verify_64bit.sh`.

## 4. Comparación 1 núcleo frente a N núcleos

`smoke/run_parallel_compare.sh` ejecuta el mismo caso dos veces y exige
`exit=0` y `DIAGNOSTIC JOB : OK` en ambas.

```bash
# Smoke test con todos los núcleos
./smoke/run_parallel_compare.sh

# Número de núcleos concreto
./smoke/run_parallel_compare.sh --jobs 4

# Caso real de astest
./smoke/run_parallel_compare.sh --test ssll100b \
  --astest "$TMX_PREFIX/tmp/opencode/src-15.5.0/astest"

# Cadena ILP64
./smoke/run_parallel_compare.sh --ilp64 --test ssll100b \
  --astest "$TMX_PREFIX/tmp/opencode/src-15.5.0/astest"

# Conservar los directorios y los logs
./smoke/run_parallel_compare.sh --keep
```

El script reescribe en cada copia del `.export`:

- `P ncpus N`;
- `P mpi_nbnoeud 1`;
- `P mpi_nbcpu 1` en la build secuencial;
- `P mpi_nbcpu N` si detecta una build MPI en `libaster.so`; en ese caso
  `run_aster` relanza con `mpiexec`.

Interpretación:

- En la build secuencial/OpenMP, `P ncpus` fija `OMP_NUM_THREADS`. El solver
  MUMPS secuencial no escala por sí mismo; esta prueba valida que el arranque,
  la carga de módulos y el caso funcionan con varios hilos.
- En las variantes MPI, la comparación valida el reparto y la convergencia del
  mismo caso. Diferencias de tiempo no son un criterio de fallo.
- Un `ssll100b` correcto debe terminar con `DIAGNOSTIC JOB : OK` en ambas
  configuraciones. Si falla solo con N núcleos, revisa la variante MPI, los
  límites de memoria y los logs conservados con `--keep`.

## 5. Comprobaciones manuales de ELF y enlazado

```bash
FAKE_USR="$HOME/fake_root/data/data/com.diamon.aster/files/usr"

# Cada segmento LOAD debe tener alineación >= 16384
for lib in "$FAKE_USR"/lib/aster/libaster.so \
           "$FAKE_USR"/lib/aster/libbib*.so; do
  readelf -lW "$lib" | awk -v f="$lib" '$1 == "LOAD" {print f, $NF}'
done

# No debe haber RPATH/RUNPATH que apunte al prefijo de la build ni $ORIGIN
for lib in "$FAKE_USR"/lib/aster/libaster.so \
           "$FAKE_USR"/lib/libmumps_common.so; do
  readelf -d "$lib" | grep -E 'RPATH|RUNPATH' || echo "$lib: sin RPATH/RUNPATH"
done

# Dependencias resueltas
LD_LIBRARY_PATH="$FAKE_USR/lib/aster:$FAKE_USR/lib:$HOME/aster-deps/boost/lib:$PREFIX/lib" \
  ldd "$FAKE_USR/lib/aster/libaster.so" | grep 'not found' || echo "sin dependencias rotas"
```

El clang de Termux añade un `RUNPATH` por defecto hacia `$PREFIX/lib`. No lo
añaden los scripts y es inocuo; lo que no se acepta es un `RUNPATH` que apunte a
`fake_root`/`fake_root64` o que use `$ORIGIN`.

## 6. Registro de la validación

Cada build deja un snapshot del entorno en `~/aster_build_env/<script>.env`
(por ejemplo `build_codeaster_openmp.env` o `09_codeaster_64.env`). Para que una
validación sea reproducible, guarda junto a los logs:

- la salida de `preflight_deps.sh`;
- la salida de `verify_install.sh` o `verify_64bit.sh`;
- la salida de `run_parallel_compare.sh`;
- `run_aster --version`;
- el commit de cada dependencia fijada y el SHA-256 de Code_Aster;
- el espacio libre y la versión de Termux/Android.

## 7. Lista de comprobación

- [ ] `preflight_deps.sh` termina en `PREFLIGHT: OK` (o solo con avisos
      justificados).
- [ ] `verify_install.sh` termina en `INSTALACION VERIFICADA`.
- [ ] `verify_64bit.sh` termina sin fallos y sin `SKIP` inesperados.
- [ ] `run_parallel_compare.sh` obtiene `DIAGNOSTIC JOB : OK` con 1 y N
      núcleos.
- [ ] Todos los `LOAD` de `libaster.so` y `libbib*.so` están a 16 KB.
- [ ] No hay `RPATH`/`RUNPATH` hacia `fake_root` ni `$ORIGIN`.
- [ ] No queda ningún `not found` en `ldd`.
- [ ] El snapshot de entorno y los logs están guardados.

# Herramientas opcionales y cadena MPI (LP64)

Esta guía cubre los scripts que **no** forman parte de los 9 pasos de la
cadena secuencial validada. Todos son autocontenidos, se ejecutan por separado
y escriben en `fake_root` (LP64):

```
fake_root/data/data/com.diamon.aster/files/usr
```

No escriben en `~/fake_root64`, que es la cadena ILP64 independiente. Si
detectan un `DESTDIR` que apunta a `fake_root64`, abortan.

La cadena validada y documentada en `README.md` es la secuencial de 9 pasos;
su último paso (`build_codeaster_openmp.sh`) compila Code_Aster con OpenMP.
Los scripts de este documento son opcionales y se conservan porque fueron
utilizados para las herramientas de CAD y para las variantes MPI.

## Convenciones comunes

- `APP_PREFIX` por defecto:
  `/data/data/com.diamon.aster/files/usr`.
- `DESTDIR` por defecto: `$HOME/fake_root`. Se puede sobrescribir:
  ```bash
  DESTDIR="$HOME/otro_prefijo" ./build_tcl_custom.sh
  ```
- `TMX_PREFIX` por defecto: `/data/data/com.termux/files/usr`.
- `JOBS` controla `make`/`cmake --build`; por defecto `nproc`.
- Ningún script ejecuta `pkg update` (puede degradar GCC 16). Solo se
  comprueban las herramientas y librerías necesarias.
- Cada script verifica sus dependencias directas y aborta con un mensaje
  claro si falta algo. No hay `common.sh` ni lanzador común.

## Herramientas de CAD y escritorio

Orden recomendado:

```bash
./build_tcl_custom.sh
./build_tk_custom.sh
./build_tfel_custom.sh
./build_occt_custom.sh
./build_gmsh_hdf5_custom.sh
```

| Script | Resultado | Depende de |
|---|---|---|
| `build_tcl_custom.sh` | Tcl 8.6.18 en `fake_root` | `git`, `make`, `clang` |
| `build_tk_custom.sh` | Tk 8.6.18 + `wish` | Tcl, cabeceras X11 |
| `build_tfel_custom.sh` | TFEL/MFront 5.1.0 con `libAsterInterface` | Python 3.11, `libandroid-execinfo` |
| `build_occt_custom.sh` | OpenCASCADE 8.0.2 + `DRAWEXE` | Tcl/Tk, FreeType, FreeImage |
| `build_gmsh_hdf5_custom.sh` | Gmsh 4.15.2 con OCCT, HDF5 y MED | OCCT, HDF5, MED |

Notas:

- **TFEL usa C++17.** `build_tfel_custom.sh` ya incluye
  `-DCMAKE_CXX_STANDARD=17` y comprueba que se genere
  `libAsterInterface.so`. La antigua variante duplicada
  `build_tfel_custom_cxx17.sh` se eliminó porque su contenido se fusionó en
  este script.
- **OCCT** necesita Tcl/Tk, FreeType y FreeImage. `DRAWEXE` requiere un
  servidor X11 (por ejemplo Termux:X11); sin `DISPLAY` la instalación es
  válida pero la prueba interactiva se omite.
- **Gmsh** se fija por etiqueta y commit (`gmsh_4_15_2`,
  `657c8e91...`). No se usa la rama por defecto. El script verifica el commit
  antes de compilar.
- Gmsh es una herramienta externa: Code_Aster lo detecta en `PATH` pero no lo
  enlaza, así que actualizarlo no obliga a recompilar Code_Aster. Se compila
  sin FLTK, sin OpenGL y sin MPI; produce `libgmsh.so` y el ejecutable `gmsh`.

## Cadena MPI / paralela

Hay dos variantes MPI, según la cadena base:

| Script | Base | Enteros | Resultado |
|---|---|---|---|
| `build_codeaster_parallel_mumps32.sh` | `fake_root` (LP64) | MUMPS 32 | Code_Aster 15.5.0 con MPI |
| `build_codeaster_parallel_mumps64.sh` | `fake_root64` (ILP64) | MUMPS 64 | Code_Aster 15.5.0 con MPI |

Orden recomendado para la variante LP64:

```bash
./build_hwloc_custom.sh
./build_libevent_custom.sh
./build_pmix_custom.sh
./build_prrte_custom.sh
./build_openmpi_5_custom.sh
./build_parmetis_custom_64.sh
./build_scotch_ptscotch_custom_64.sh
./build_scalapack_custom.sh
./build_codeaster_parallel_mumps32.sh
```

| Script | Resultado | Depende de |
|---|---|---|
| `build_hwloc_custom.sh` | hwloc 2.16.0 | libxml2/cairo opcionales |
| `build_libevent_custom.sh` | libevent 2.1.13-stable | — |
| `build_pmix_custom.sh` | PMIx 5.0.11 | libevent, hwloc |
| `build_prrte_custom.sh` | PRRTE 3.0.14 | PMIx, hwloc, libevent |
| `build_openmpi_5_custom.sh` | Open MPI 5.0.11 | PMIx, PRRTE, hwloc, libevent |
| `build_parmetis_custom_64.sh` | ParMETIS 4.0.3 (64 bits) | OpenMPI, METIS 64 |
| `build_scotch_ptscotch_custom_64.sh` | PT-SCOTCH 6.0.4 (64 bits) | OpenMPI, METIS 64 |
| `build_scalapack_custom.sh` | ScaLAPACK 2.2.3 | OpenMPI, OpenBLAS |
| `build_codeaster_parallel_mumps32.sh` | Code_Aster LP64 con MPI | todo lo anterior + cadena secuencial |
| `build_codeaster_parallel_mumps64.sh` | Code_Aster ILP64 con MPI | cadena 64 + ParMETIS/PT-SCOTCH/ScaLAPACK/MUMPS MPI en `fake_root64` |

La variante LP64 reutiliza de la cadena secuencial:

- OpenBLAS, METIS, SCOTCH/ESMUMPS, MUMPS, HDF5 y MED en `fake_root`.
- Boost en `~/aster-deps/boost`.
- NumPy 1.26.4 instalado para Python 3.11.

La variante ILP64 usa OpenBLAS ILP64, METIS/SCOTCH/ParMETIS/PT-SCOTCH de
64 bits, MUMPS con `INTSIZE64` y ScaLAPACK en `fake_root64`. OpenMPI se toma
por defecto de `fake_root` (`MPI_PREFIX`), porque su ABI C es común; si se
compila aparte, basta con definir `MPI_PREFIX=$HOME/fake_root64`.

### Limitación importante de MUMPS

Las dos cadenas secuenciales (`build_codeaster_openmp.sh` y
`64bit/09_codeaster_64.sh`) compilan **MUMPS sin MPI**. Los scripts
paralelos habilitan MPI para el ensamblaje y otras partes de Code_Aster,
pero el solver MUMPS seguirá siendo secuencial salvo que se recompile con
OpenMPI y ScaLAPACK. El script `build_codeaster_parallel_mumps64.sh` exige
que `libdmumps.so` enlace `libmpi.so`; el LP64 avisa y continúa con el MUMPS
secuencial de `fake_root`.

### Aviso de estado

La variante **validada** es la secuencial y su OpenMP. La cadena MPI se
conserva como alternativa experimental: los scripts están normalizados y
verifican dependencias, pero no se ha vuelto a ejecutar completa en este
equipo tras la limpieza. Si la usas, revisa la salida de cada paso antes de
continuar con el siguiente.

## Verificaciones rápidas

```bash
# Sintaxis de todos los scripts
for f in *.sh; do bash -n "$f" || echo "FALLA $f"; done

# OpenMPI
fake_root/data/data/com.diamon.aster/files/usr/bin/mpicc --showme
fake_root/data/data/com.diamon.aster/files/usr/bin/ompi_info --version

# Herramientas
fake_root/data/data/com.diamon.aster/files/usr/bin/tfel-config --version
fake_root/data/data/com.diamon.aster/files/usr/bin/gmsh --version

# Librerías y alineación
readelf -d fake_root/data/data/com.diamon.aster/files/usr/lib/libmpi.so | grep NEEDED
readelf -l fake_root/data/data/com.diamon.aster/files/usr/lib/libmpi.so | grep LOAD
```

## Scripts obsoletos eliminados

- `build_tfel_custom_cxx17.sh`: duplicado del TFEL con C++17; su contenido se
  integró en `build_tfel_custom.sh`.
- `build_codeaster_custom.sh`, `build_codeaster_custon_n.sh`,
  `build_numpy_from_source.sh`, `build_mumps_custom_sequential_64.sh` y
  `build_mumps_customl_64.sh`: versiones antiguas ya sustituidas por los
  scripts validados de la cadena secuencial.

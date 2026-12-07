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
| `build_tcl_custom.sh` | Tcl 8.6 en `fake_root` | `git`, `make`, `clang` |
| `build_tk_custom.sh` | Tk 8.6 + `wish` | Tcl, cabeceras X11 |
| `build_tfel_custom.sh` | TFEL/MFront con `libAsterInterface` | Python 3.11, `libandroid-execinfo` |
| `build_occt_custom.sh` | OpenCASCADE 8.0.0.p1 + `DRAWEXE` | Tcl/Tk, FreeType, FreeImage |
| `build_gmsh_hdf5_custom.sh` | Gmsh con OCCT, HDF5 y MED | OCCT, HDF5, MED |

Notas:

- **TFEL usa C++17.** `build_tfel_custom.sh` ya incluye
  `-DCMAKE_CXX_STANDARD=17` y comprueba que se genere
  `libAsterInterface.so`. La antigua variante duplicada
  `build_tfel_custom_cxx17.sh` se eliminó porque su contenido se fusionó en
  este script.
- **OCCT** necesita Tcl/Tk, FreeType y FreeImage. `DRAWEXE` requiere un
  servidor X11 (por ejemplo Termux:X11); sin `DISPLAY` la instalación es
  válida pero la prueba interactiva se omite.
- **Gmsh** clona la rama por defecto del repositorio si `GMSH_REF` está
  vacío. Para una build reproducible, fija una etiqueta:
  ```bash
  GMSH_REF=gmsh_4_13_1 ./build_gmsh_hdf5_custom.sh
  ```
- Gmsh se compila sin FLTK, sin OpenGL y sin MPI; produce `libgmsh.so` y,
  cuando el árbol lo permite, el ejecutable `gmsh`.

## Cadena MPI / paralela

Orden recomendado:

```bash
./build_hwloc_custom.sh
./build_libevent_custom.sh
./build_pmix_custom.sh
./build_prrte_custom.sh
./build_openmpi_5_custom.sh
./build_parmetis_custom_64.sh
./build_scotch_ptscotch_custom_64.sh
./build_scalapack_custom.sh
./build_codeaster_parallel.sh
```

| Script | Resultado | Depende de |
|---|---|---|
| `build_hwloc_custom.sh` | hwloc 2.11.2 | libxml2/cairo opcionales |
| `build_libevent_custom.sh` | libevent 2.1.12 | — |
| `build_pmix_custom.sh` | PMIx 5.0.11 | libevent, hwloc |
| `build_prrte_custom.sh` | PRRTE 3.0.13 | PMIx, hwloc, libevent |
| `build_openmpi_5_custom.sh` | Open MPI 5.0.9 | PMIx, PRRTE, hwloc, libevent |
| `build_parmetis_custom_64.sh` | ParMETIS 4.0.3 (64 bits) | OpenMPI, METIS 64 |
| `build_scotch_ptscotch_custom_64.sh` | PT-SCOTCH 6.0.4 (64 bits) | OpenMPI, METIS 64 |
| `build_scalapack_custom.sh` | ScaLAPACK 2.2.2 | OpenMPI, OpenBLAS |
| `build_codeaster_parallel.sh` | Code_Aster 15.5.0 con MPI | todo lo anterior + cadena secuencial |

La cadena MPI reutiliza de la cadena secuencial:

- OpenBLAS, METIS, SCOTCH/ESMUMPS, MUMPS, HDF5 y MED en `fake_root`.
- Boost en `~/aster-deps/boost`.
- NumPy 1.26.4 instalado para Python 3.11.

### Limitación importante de MUMPS

La cadena secuencial compila **MUMPS sin MPI**. Por eso
`build_codeaster_parallel.sh` puede habilitar MPI para el ensamblaje y otras
partes de Code_Aster, pero el solver MUMPS seguirá siendo secuencial. El
script avisa de esta situación y no la oculta.

Para un MUMPS realmente paralelo hay que recompilarlo con OpenMPI, ScaLAPACK
y las opciones MPI correspondientes. Ese paso no está incluido en esta cadena
porque el `fake_root` validado usa MUMPS secuencial (`for_aster`, enteros de
32 bits).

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

# Librerías externas y runtime de Code_Aster

Esta carpeta contiene todo lo que los binarios y el arranque de Code_Aster
necesitan y que **no está dentro de `fake_root`**. Se copió desde Termux y
desde `~/aster-deps` para que la instalación pueda ejecutarse sin depender de
esas rutas.

**No se modificó ningún binario:** no se usó `patchelf`, no se cambiaron
`RPATH`/`RUNPATH` ni se renombraron símbolos. Solo se copiaron archivos y se
añadió el lanzador `run_aster_portable.sh`.

## Contenido

### Librerías ELF

| Librería | Origen | Uso |
|---|---|---|
| `libandroid-posix-semaphore.so` | Termux | semáforos POSIX |
| `libandroid-shmem.so` | Termux | memoria compartida |
| `libandroid-support.so` | Termux | compatibilidad Android |
| `libc++_shared.so` | Termux | runtime C++ de clang |
| `libpython3.11.so.1.0` | Termux | Python 3.11 que enlazan `libaster.so` y `libbibfor.so` |
| `libz.so.1` / `libz.so.1.4` | Termux | zlib (HDF5/MED/Python) |
| `libboost_container.so` | `aster-deps` | Boost.Container |
| `libboost_graph.so` | `aster-deps` | Boost.Graph |
| `libboost_python311.so` | `aster-deps` | Boost.Python para Python 3.11 |
| `libbz2.so.1.0` | Termux | módulo `bz2` |
| `libcrypt.so` | Termux | módulo `crypt` |
| `libcrypto.so.3` | Termux | `ssl`/`hashlib` |
| `libexpat.so.1` | Termux | `pyexpat`/`xml` |
| `libffi.so` | Termux | `ctypes` |
| `libgdbm.so` / `libgdbm_compat.so` | Termux | módulos `dbm`/`gdbm` |
| `liblzma.so.5` | Termux | módulo `lzma` |
| `libncursesw.so.6` | Termux | `curses`/`readline` |
| `libpanelw.so.6` | Termux | `curses.panel` |
| `libreadline.so.8` | Termux | `readline` (lo importa `run_aster`) |
| `libsqlite3.so` | Termux | módulo `sqlite3` |
| `libssl.so.3` | Termux | módulo `ssl` |

`libz.so.1` es el SONAME que piden HDF5/MED; `libz.so.1.4` es el archivo real
de Termux. Se copian los dos para que el enlazador encuentre el nombre que
espera sin crear enlaces simbólicos. Lo mismo se hace con los demás SONAME
(`libbz2.so.1.0`, `libexpat.so.1`, `liblzma.so.5`, `libncursesw.so.6`,
`libpanelw.so.6`, `libreadline.so.8`). `libsqlite3.so.3.54.1` no tiene SONAME,
así que se copia también el nombre `libsqlite3.so` que pide `_sqlite3`.

### Runtime Python

- `python/bin/python3.11`, `python/bin/python3` y `python/bin/python`: el
  intérprete de Termux. Se incluyen los tres nombres porque Code_Aster lanza
  subprocesos con `python3.11` y algunos scripts usan `python`.
- `python/lib/python3.11`: biblioteca estándar y `lib-dynload`.
- `python/lib/python3.11/site-packages/numpy`: NumPy 1.26.4.

Para reducir el paquete se excluyeron `ensurepip`, `pydoc_data`, el
`distutils` de la stdlib, `lib2to3`, los `__pycache__` y los tests internos
de NumPy. No son necesarios para ejecutar Code_Aster. El resto de la stdlib
está completo.

### Lanzador

`run_aster_portable.sh` es un script POSIX que:

- fija `LD_LIBRARY_PATH` a `fake_root/lib/aster`, `fake_root/lib` y `libs/`;
- fija `PYTHONHOME` a `libs/python` y `PYTHONPATH` a `fake_root/lib/aster`;
- añade `libs/python/bin` y `fake_root/bin` al `PATH`;
- define `RUNASTER_ROOT`, `ASTER_LIBDIR`, `ASTER_DATADIR`,
  `ASTER_LOCALEDIR` y `ASTER_ELEMENTSDIR`;
- ejecuta `python3.11 -m run_aster.run_aster_main`.

No usa `bash` ni sourcea `share/aster/profile.sh`, porque ese archivo fija
`PYTHONHOME` y `PATH` a `/data/data/com.termux/files/usr`. Tampoco modifica
ningún binario.

## Cómo se generó

Se recorrieron los **66 ELF** de `fake_root/.../lib` y `fake_root/.../bin` con
`ldd`, usando un `LD_LIBRARY_PATH` que incluía `fake_root`, `aster-deps` y
Termux. Se conservaron las rutas externas que no son del sistema Android:
9 librerías (7.7 MiB).

Después se recorrieron los **97 ELF** del runtime Python (intérprete,
`lib-dynload` y NumPy) y se añadieron 13 librerías Termux (8.2 MiB) más el
nombre `libsqlite3.so`. El chequeo final sobre **127 ELF** de `libs/` quedó
sin dependencias `not found` y sin ninguna ruta resuelta desde
`/data/data/com.termux/files/usr/lib`.

## Uso

Con `fake_root` y `libs/` como hermanos:

```bash
export ASTER_FAKE_ROOT="$HOME/fake_root"
export ASTER_TMPDIR="$HOME/cache_aster"
./libs/run_aster_portable.sh caso.export
```

Si `fake_root` está en otra ruta, define `ASTER_FAKE_ROOT`. `ASTER_TMPDIR`
debe ser un directorio escribible; si no se define, se usa `TMPDIR` o
`libs/../tmp`. `OMP_NUM_THREADS` y `OPENBLAS_NUM_THREADS` valen `1` por
defecto; se pueden exportar antes de llamar al lanzador.

Equivalente manual para integrarlo en una app:

```bash
FAKE_USR="$ASTER_FAKE_ROOT/data/data/com.diamon.aster/files/usr"
LIBS=/ruta/a/libs
export LD_LIBRARY_PATH="$FAKE_USR/lib/aster:$FAKE_USR/lib:$LIBS"
export PYTHONHOME="$LIBS/python"
export PYTHONPATH="$FAKE_USR/lib/aster"
export PATH="$LIBS/python/bin:$FAKE_USR/bin:/system/bin:/system/xbin"
export ASTER_PROFILE_LOADED=1
export RUNASTER_ROOT="$FAKE_USR"
export ASTER_LIBDIR="$FAKE_USR/lib/aster"
export ASTER_DATADIR="$FAKE_USR/share/aster"
export ASTER_LOCALEDIR="$FAKE_USR/share/locale/aster"
export ASTER_ELEMENTSDIR="$FAKE_USR/lib/aster"
"$LIBS/python/bin/python3.11" -m run_aster.run_aster_main caso.export
```

## Empaquetado en la app

- `libs/*.so` deben quedar en un directorio real con sus nombres originales
  (por ejemplo `filesDir/libs`) y ese directorio debe entrar en
  `LD_LIBRARY_PATH`. Si se empaquetan en `jniLibs`, Android puede renombrar
  los `.so`; conserva los nombres que espera el enlazador o crea enlaces desde
  el nombre empaquetado al nombre original, como hace el repo de ejemplo.
- `libs/python` se puede extraer desde assets a `filesDir/libs/python`. El
  lanzador espera esa estructura (`bin/python3.11` y `lib/python3.11`). Al
  extraer, da permiso de ejecución a `python/bin/python*` y a
  `run_aster_portable.sh`.
- `libs/` y `fake_root/` pueden ser hermanos; si no lo son, define
  `ASTER_FAKE_ROOT`.
- `ASTER_TMPDIR` debe apuntar a un directorio escribible de la app.
- No se copian las librerías del sistema Android (`libc.so`, `libm.so`,
  `libdl.so`, `liblog.so`, `libc++.so`, `ld-android.so`, etc.) ni las que ya
  están dentro de `fake_root`.

## No incluido

- MPI/OpenMPI, PMIx, PRRTE, PT-SCOTCH, ParMETIS y ScaLAPACK: la cadena
  validada es secuencial/OpenMP, no MPI.
- Paquetes Python opcionales como `mpi4py`, `matplotlib`, `sympy`,
  `medcoupling` o `debugpy`. Code_Aster los importa solo en rutas opcionales;
  el smoke OpenMP no los necesita. Si se usan, hay que añadirlos a
  `site-packages` y repetir el cierre ELF.
- `bash` y `readline` de Termux: el lanzador portátil no los necesita.

## Verificación

```bash
bash smoke/verify_portable.sh
```

Ejecuta el smoke con `env -i` y solo `fake_root` + `libs/`; debe terminar con
`DIAGNOSTIC JOB : OK`.

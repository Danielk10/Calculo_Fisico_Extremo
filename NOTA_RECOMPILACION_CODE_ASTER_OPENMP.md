# Nota: Code_Aster 15.5.0 con OpenMP (cadena secuencial)

**Fecha:** 2026-12-05 (actualizada el 2026-12-07)  
**Estado:** la build OpenMP se compiló y verificó en este Termux el
2026-12-06. `fake_root` contiene la instalación OpenMP, que es la build
secuencial estándar del repositorio. La antigua variante sin OpenMP se
eliminó; la build anterior queda archivada en `~/fake_root_code_aster.tar.gz`.
`libbibfor.so` enlaza `libgomp.a` de forma estática y no depende de `libomp`.

---

## 1. Objetivo

Recompilar **Code_Aster 15.5.0** con soporte OpenMP, siguiendo el enfoque del script de CalculiX:

- `~/revision_scripts_calculo/estructural/build_calculix_custom.sh`
- `~/revision_scripts_calculo/estructural/INFORME_COMPILACION_CALCULIX.md`

CalculiX usa:

- C: `-fopenmp=libomp -pthread`
- Fortran: `-fopenmp`
- Enlace: `-fopenmp -pthread -lomp`

En Code_Aster hay que adaptarlo porque el enlace final lo hace **waf con clang++**, no gfortran, y porque Code_Aster mezcla C/C++ y Fortran.

---

## 2. Hechos verificados en este Termux

| Comprobación | Resultado |
|---|---|
| `clang -fopenmp` | ✅ compila y ejecuta |
| `clang -fopenmp=libomp` | ✅ compila y ejecuta |
| `libomp` compartida | ❌ no existe `libomp.so`; sí `$PREFIX/lib/libomp.a` |
| `gfortran -fopenmp` con `!$OMP` | ✅ compila, enlaza y ejecuta |
| `libgomp` compartida | ❌ no está en `$PREFIX/lib`; sí `.../gcc/aarch64-linux-android/16.2.0/libgomp.a` |
| `omp_lib.mod` | ❌ no existe |
| Code_Aster usa `use omp_lib` | ❌ no; solo 9 archivos con directivas `!$OMP` |
| Code_Aster usa `#pragma omp` en C/C++ | ❌ ninguno |
| Objeto Fortran `-fopenmp -fPIC` + clang + `libgomp.a` en una `.so` | ✅ funciona y exporta símbolos `GOMP_*` |
| MUMPS `.c` usa `ORDERINGSC` | ⚠️ debe definirse en `Makefile.inc`; si no, faltan `mumps_metis_kway_64_`, `mumps_scotch_64_` y `mumps_pordf_`, y `dlopen` falla |

**Conclusión:** todo el OpenMP de Code_Aster 15.5 está en Fortran. No hace falta el parche `omp_lib.h` de CalculiX, y se puede evitar `libomp` por completo.

---

## 3. Opción recomendada: OpenMP solo en Fortran (sin `libomp`)

Ventaja: un único runtime OpenMP (`libgomp`), sin mezclar `libomp` y `libgomp` en el mismo proceso.

### 3.1 Script `build_codeaster_openmp.sh`

El repositorio incluye `build_codeaster_openmp.sh`, que es el paso 9 de la
cadena secuencial y sustituye al antiguo script sin OpenMP. Instala sobre
`fake_root` y no crea respaldos: haz tu propia copia antes de ejecutarlo. Ya
implementa los cambios de las secciones siguientes.

#### a) Mantener `--disable-openmp` en `waf configure`

Así waf **no** añade `-fopenmp` a clang ni enlaza `libomp`. El OpenMP se activa manualmente solo en Fortran.

#### b) Añadir `-fopenmp` y el define a Fortran

Localizar:

```bash
export FCFLAGS="-fPIC -O2 -B$LD_WRAPPER_DIR -ffile-prefix-map=$DESTDIR= -fdefault-integer-8 -fallow-argument-mismatch $CPPFLAGS"
export FFLAGS="$FCFLAGS"
```

Sustituir por:

```bash
export FCFLAGS="-fPIC -O2 -B$LD_WRAPPER_DIR -ffile-prefix-map=$DESTDIR= -fdefault-integer-8 -fallow-argument-mismatch -fopenmp -DASTER_HAVE_OPENMP $CPPFLAGS"
export FFLAGS="$FCFLAGS"
```

> `-DASTER_HAVE_OPENMP` activa en Fortran las rutas de `superv_module.F90`, `entete.F90` y `threading_interfaces.h`. Sin ese define, Code_Aster compila pero se comporta como si no hubiera OpenMP.

#### c) Enlazar `libgomp.a` en `bibfor.so`

El enlace de `bibfor.so` lo hace gfortran con `-fopenmp`, pero conviene asegurar que `libgomp.a` se encuentre. En `custom_config_alt.py`, localizar:

```python
self.env.append_value("LIB_MATH", ["openblas"])
```

Sustituir por:

```python
self.env.append_value("LIBPATH", ["$TMX_PREFIX/lib/gcc/aarch64-linux-android/16.2.0"])
self.env.append_value("LIB_MATH", ["openblas", "gomp"])
```

Si cambia la versión de GCC, calcular la ruta real:

```bash
dirname "$(gfortran -print-file-name=libgomp.a)"
```

y usarla en lugar de `.../16.2.0`.

> `LIB_MATH` se usa en `bibfor/wscript` mediante `use = [..., 'MATH', ...]`, por lo que `libgomp.a` queda dentro de `bibfor.so`. Es importante que quede ahí: `bibfor.so` contiene los objetos Fortran que llaman a `GOMP_*`.

#### d) No añadir `-fopenmp` a `CFLAGS` ni a `CXXFLAGS`

Code_Aster 15.5 no tiene pragmas OpenMP en C/C++. Añadirlo solo obligaría a enlazar `libomp` y mezclaría runtimes.

#### e) Mantener el resto igual

- `--disable-openmp`
- alineación 16 KB: `-Wl,-z,max-page-size=16384 -Wl,-z,common-page-size=16384`
- `-B$LD_WRAPPER_DIR`
- `-ffile-prefix-map=$DESTDIR=`
- `-fdefault-integer-8` (Code_Aster usa enteros internos de 8 bytes)
- el parche de `bibfor/wscript` que fija `ASTER_C_STRING_SIZE=size_t`
  (con `-fdefault-integer-8`, gfortran pasa longitudes ocultas de 8 bytes;
  el valor por defecto `unsigned int` corrompe los mensajes)
- el parche `PY_SSIZE_T_CLEAN` de `bibc/supervis/aster_core_module.c`
- los parches de alias obsoletos de NumPy 1.26 en
  `code_aster/Cata/Language/SyntaxChecker.py` y
  `code_aster/Utilities/base_utils.py`
- el parche `VmRSS`/`VmHWM` de `bibc/utilitai/mempid.c` y `memlim=32768`
  en `catalo/wscript`
- el parche de `catalo/wscript` para que la copia de `elem.1` respete
  `--destdir`
- `export ASTER_TMPDIR="$TMX_PREFIX/tmp"` antes de `./waf configure` para que
  el directorio temporal no sea el `/tmp` de solo lectura de Android
- el `profile.sh` relocalizable basado en `ASTER_PROFILE_PREFIX`, necesario
  para que `fake_root` encuentre `elem.1` y los directorios de datos
- `CONFIG_PARAMETERS_python=python3.11` y
  `CONFIG_PARAMETERS_python_interactive=python3.11` en el configure, más el
  parche de `run_aster`/`run_ctest` que exige Python 3.11: los módulos C no
  son compatibles con el `python3` 3.14 de Termux
- el relink de `libbibfor.so` con `libgfortran.a` completa
  (`ld -r --whole-archive`) antes de `./waf install`
- `ASTER_MUMPS_INT_SIZE=4` (nuestra MUMPS está compilada con `MUMPS_INT` de 32 bits)
- `JOBS=4`

---

## 4. Verificación de la build OpenMP

### 4.1 Símbolos y dependencias

```bash
FAKE_USR="$HOME/fake_root/data/data/com.diamon.aster/files/usr"

# libomp no debe aparecer
readelf -d "$FAKE_USR/lib/libaster.so" | grep -E 'libomp|libgomp' || true

# bibfor debe contener el runtime OpenMP de gfortran
nm -D "$FAKE_USR/lib/bibfor.so" | grep -E 'GOMP_parallel|GOMP_team' | head

# libaster puede no exportar GOMP si bibfor.so ya lo contiene
nm -D "$FAKE_USR/lib/libaster.so" | grep GOMP_parallel || true
```

Resultado esperado:

- `bibfor.so` contiene `GOMP_parallel`.
- `libaster.so` **no** depende de `libomp.so`.
- No hay dos runtimes OpenMP en el mismo proceso.

### 4.2 Prueba funcional

```bash
export LD_LIBRARY_PATH="$FAKE_USR/lib:$FAKE_USR/lib/aster:$HOME/aster-deps/boost/lib:$PREFIX/lib"

# 1 hilo
OMP_NUM_THREADS=1 OPENBLAS_NUM_THREADS=1 <comando_aster> <caso>

# 4 hilos
OMP_NUM_THREADS=4 OPENBLAS_NUM_THREADS=1 <comando_aster> <caso>
```

Comparar:

- tiempo de pared;
- uso de CPU (`top`/`htop`);
- memoria máxima;
- resultados numéricos idénticos.

---

## 5. Alternativa: estilo CalculiX con `--enable-openmp`

Si se prefiere el enfoque nativo de waf:

1. Cambiar `--disable-openmp` por `--enable-openmp` en `waf configure`.
2. Waf probará `gfortran -fopenmp` y añadirá:
   - `FCFLAGS_OPENMP = -fopenmp`
   - `CCFLAGS_OPENMP = -fopenmp`
   - `CXXFLAGS_OPENMP = -fopenmp`
   - flags de enlace equivalentes
3. `bibfor/wscript` añadirá `OPENMP` a `use` cuando `BUILD_OPENMP` esté activo.

Ventaja: es el camino “oficial” de Code_Aster y define `ASTER_HAVE_OPENMP` automáticamente.

Riesgo: en el mismo proceso pueden convivir:

- `libgomp` (objetos Fortran de gfortran),
- `libomp` (enlace de clang/clang++).

Ambos implementan la API OpenMP. Puede funcionar, pero es más frágil. Verificar:

```bash
readelf -d "$FAKE_USR/lib/libaster.so" | grep -E 'libomp|libgomp'
ldd "$FAKE_USR/lib/libaster.so" | grep -E 'libomp|libgomp'
```

Si el enlace con clang falla, aplicar el patrón de CalculiX:

```bash
export CFLAGS="... -fopenmp=libomp -pthread ..."
export CXXFLAGS="... -fopenmp=libomp -pthread ..."
export LDFLAGS="... -fopenmp=libomp -lomp -pthread ..."
```

Pero, insistiendo: en Code_Aster 15.5 el OpenMP útil está solo en Fortran, así que la **Opción 3** es más segura.

---

## 6. Preservar la instalación secuencial actual

No sobrescribir `fake_root` sin copia. Dos formas:

### Opción A: instalar en un `DESTDIR` separado

```bash
export DESTDIR="$HOME/fake_root_openmp"
export FAKE_USR="$DESTDIR/data/data/com.diamon.aster/files/usr"
```

Las dependencias se pueden reutilizar desde `fake_root`; solo se reinstala Code_Aster. Para probar:

```bash
export LD_LIBRARY_PATH="$HOME/fake_root_openmp/data/data/com.diamon.aster/files/usr/lib:$PREFIX/lib"
```

### Opción B: copia de seguridad manual

El script no crea respaldos. Si decides instalar sobre el mismo `fake_root`,
haz la copia tú antes:

```bash
cp -a "$HOME/fake_root" "$HOME/fake_root_backup_sequential"
```

Así se puede volver atrás si la build OpenMP falla.

---

## 7. Ajuste de hilos en ejecución

Con 4 núcleos y ~3.8 GB de RAM:

| Configuración | Uso recomendado |
|---|---|
| `OMP_NUM_THREADS=4` + `OPENBLAS_NUM_THREADS=1` | OpenMP manda; OpenBLAS no compite |
| `OMP_NUM_THREADS=1` + `OPENBLAS_NUM_THREADS=4` | OpenBLAS manda; OpenMP no compite |
| `OMP_NUM_THREADS=2` + `OPENBLAS_NUM_THREADS=2` | reparto mixto |

MUMPS se compiló secuencial (`libseq`), así que no añade hilos MPI. Vigilar RAM: 4 hilos OpenMP pueden aumentar el pico de memoria.

Variables útiles:

```bash
export OMP_NUM_THREADS=4
export OPENBLAS_NUM_THREADS=1
export MUMPS_OOC_TMPDIR="$HOME/tmp_mumps"
```

---

## 8. Si una versión futura usa `use omp_lib`

Code_Aster 15.5 **no** lo usa, pero si una versión posterior lo hace, aplicar el parche de CalculiX:

```bash
sed -i 's/use omp_lib/include "omp_lib.h"/gI' *.f
cat > omp_lib.h <<'EOF'
      integer omp_get_num_threads
      integer omp_get_thread_num
      integer omp_get_max_threads
      external omp_set_num_threads
EOF
```

No aplicarlo en 15.5: no hace falta y añadiría ruido.

---

## 9. Checklist para la nueva compilación

### Resultado de la build (2026-12-06)

- `run_aster --version`: `code_aster 15.5.0 (n/a)`.
- `nm -D libbibfor.so | grep ' T GOMP_parallel$'`: presente.
- `readelf -d libaster.so`: sin `libomp.so` ni `libgomp.so`.
- `smoke/verify_install.sh`: `exit=0`, `DIAGNOSTIC JOB : OK`.
- `smoke_4cpus.export` con `OMP_NUM_THREADS=4`: `exit=0`,
  `DIAGNOSTIC JOB : OK`.
- `smoke.export` con `OMP_NUM_THREADS=1`: `exit=0`,
  `DIAGNOSTIC JOB : OK`.

- [x] Crear `build_codeaster_openmp.sh`.
- [x] Hacer tu propia copia de seguridad de `fake_root` antes de ejecutar (el script no la crea).
- [x] Mantener `--disable-openmp` (Opción 3).
- [x] Añadir `-fopenmp -DASTER_HAVE_OPENMP` a `FCFLAGS`/`FFLAGS`.
- [x] Añadir `gomp` y la ruta de `libgomp.a` en `custom_config_alt.py`.
- [x] No añadir `-fopenmp` a `CFLAGS`/`CXXFLAGS`.
- [x] Compilar con `JOBS=4`.
- [x] Enlazar `libbibfor.so` con gfortran e insertar `-fopenmp`.
- [x] Verificar `nm -D bibfor.so | grep GOMP_parallel`.
- [x] Verificar que `libaster.so` no depende de `libomp.so`.
- [x] Ejecutar la build OpenMP completa.
- [x] Probar un caso con `OMP_NUM_THREADS=1` y otro con `4`.
- [ ] Comparar tiempos, memoria y resultados.
- [x] Conservar la build secuencial como respaldo (`fake_root_code_aster.tar.gz`).

---

## 10. Comandos de referencia

```bash
# Ruta del libgomp estático de gfortran
gfortran -print-file-name=libgomp.a

# libomp estático de clang
ls -lh "$PREFIX/lib/libomp.a"

# Dependencias de la biblioteca principal
readelf -d "$FAKE_USR/lib/aster/libaster.so" | grep NEEDED

# Símbolos OpenMP
nm -D "$FAKE_USR/lib/aster/libbibfor.so" | grep GOMP_

# Resolución en tiempo de ejecución
LD_LIBRARY_PATH="$FAKE_USR/lib/aster:$FAKE_USR/lib:$PREFIX/lib" \
  ldd "$FAKE_USR/lib/aster/libaster.so"
```

---

## 11. Resumen

- **No** hace falta `libomp` para el OpenMP de Code_Aster 15.5: todo el OpenMP está en Fortran.
- **Sí** hace falta `libgomp.a`, que ya viene con gfortran.
- El enfoque más seguro es **OpenMP solo en Fortran** + `libgomp` estático dentro de `bibfor.so`.
- El enfoque CalculiX (`--enable-openmp`, `-fopenmp=libomp`, `-lomp`) también es posible, pero mezcla dos runtimes y es más frágil.
- La build secuencial queda archivada en `~/fake_root_code_aster.tar.gz`; la
  build OpenMP activa está en `fake_root`.

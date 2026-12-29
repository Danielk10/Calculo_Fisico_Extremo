# Aster FEA Studio

Aplicación Android en desarrollo para resolver modelos con Code_Aster, mallar con Gmsh y trabajar con geometría de Open CASCADE. El identificador reservado es `com.diamon.aster`. La distribución prevista es independiente de Google Play.

## Progreso

La migración está en curso. El primer programa de prueba Fortran se ha compilado y enlazado con GNU OpenMP para las cinco ABI. Bajo QEMU la suma de 1 a 100 devuelve 5050 y el programa comprueba que se ejecutaron uno y cuatro hilos. Se usó el enlazador de Android API 24 para ARM y x86 de 32 y 64 bits. Para RISC-V se probó únicamente el ejecutable estático con Bionic del NDK. En ARM64 una biblioteca abrió y escribió en la unidad Fortran 44 y otra leyó 5050 y la cerró. El motor y sus módulos científicos aún necesitan compilación y pruebas.

| ABI | API mínima de compilación nativa | Compilador del NDK |
|---|---:|---|
| arm64-v8a | 24 | aarch64-linux-android24 |
| armeabi-v7a | 24 | armv7a-linux-androideabi24 |
| x86 | 24 | i686-linux-android24 |
| x86_64 | 24 | x86_64-linux-android24 |
| riscv64 | 37 | riscv64-linux-android37 |

El mínimo de la aplicación será API 24 y el destino API 37. Para RISC-V se utiliza la primera API que proporciona el NDK r30 estable.

## Compilar los componentes

En Linux x86_64 con Bash, GCC, Make, patch, curl, tar, dpkg-deb, Ninja, CMake y Android NDK 30.0.16248370, usar un directorio temporal con espacio suficiente. Los paquetes de Debian contienen compiladores para el anfitrión. El ensamblador y el enlazador de destino son los de Android. Las bibliotecas de ejecución se reconstruyen con el NDK.

```bash
export ANDROID_NDK_HOME=/tmp/android-sdk/ndk/30.0.16248370
export CAE_BUILD_ROOT="/tmp/cae-android-$UID"
export JOBS=4
bash tools/ndk/prepare.sh
for abi in arm64-v8a x86_64 armeabi-v7a x86 riscv64; do
    bash tools/ndk/gomp.sh "$abi" || exit 1
    bash tools/ndk/check-fortran.sh "$abi" || exit 1
done
```

Los scripts siguientes están en validación. Cada uno usa un prefijo independiente en `$CAE_BUILD_ROOT/prefix/<abi>` y puede reanudarse sobre sus objetos anteriores.

```bash
bash tools/ndk/libgfortran.sh arm64-v8a
bash tools/ndk/python.sh arm64-v8a
bash tools/ndk/openblas.sh arm64-v8a
bash tools/ndk/hdf5.sh arm64-v8a
bash tools/ndk/occt.sh arm64-v8a
```

Las versiones y sumas de las fuentes están en [sources.lock](tools/ndk/sources.lock). Se evalúan Code_Aster 18.2.2 y la estable 17.6.0. Las pruebas deben cubrir los tamaños de enteros, las bibliotecas numéricas, el intercambio MED, el mallado de geometría STEP y un cálculo de referencia antes de empaquetar una versión.

## Comprobación local con QEMU

En Linux se requieren qemu-user y debugfs. Para las cuatro ABI de API 24 se puede extraer el enlazador de una imagen oficial de Android instalada con el SDK. En x86 también sirve la imagen x86_64 que incluye el enlazador de 32 bits. El directorio de prueba se mantiene fuera del repositorio. No redistribuir las imágenes.

```bash
abi=arm64-v8a
bash tools/ndk/extract-bionic.sh "$abi" "$ANDROID_SDK_ROOT/system-images/android-24/default/$abi/system.img"
probe="$CAE_BUILD_ROOT/build/$abi/probe"
bash tools/ndk/run-android.sh "$abi" "$probe/sum"
bash tools/ndk/check-runtime.sh "$abi"
RUNTIME_LIBS="$probe" bash tools/ndk/run-android.sh "$abi" "$probe/io"
bash tools/ndk/run-android.sh "$abi" "$CAE_BUILD_ROOT/prefix/$abi/bin/python3.11" \
    -c 'import math,ctypes,decimal,struct,json,zlib; assert math.factorial(7) == 5040'
bash tools/ndk/run-android.sh riscv64 "$CAE_BUILD_ROOT/build/riscv64/probe/sum-static"
```

Las pruebas de enlace estático no cubren la carga de bibliotecas compartidas. Las pruebas de proceso con QEMU tampoco verifican la instalación ni las restricciones de una app en un dispositivo.

## Procedencia

- [Code_Aster](https://gitlab.com/codeaster/src) y [prerrequisitos](https://codeaster.readthedocs.io/en/latest/installation.html)
- [Gmsh](https://gmsh.info/) y [Open CASCADE](https://github.com/Open-Cascade-SAS/OCCT/releases)
- [GNU Fortran](https://gcc.gnu.org/fortran/) y [CPython](https://www.python.org/)

## Reanudación y pruebas de Python

Una vez terminada una etapa, se pueden guardar los prefijos Android en el directorio personal. La copia no incluye las fuentes, el SDK ni los objetos intermedios. Al restaurar sobre un directorio de trabajo nuevo, preparar antes las fuentes y usar la misma revisión de herramientas. El script verifica las sumas y rechaza sobrescribir un prefijo existente.

```bash
bash tools/ndk/checkpoint.sh save arm64-v8a x86_64 armeabi-v7a x86 riscv64
# Después de preparar un directorio de trabajo nuevo
bash tools/ndk/checkpoint.sh restore arm64-v8a
```

La ubicación por defecto es `~/.local/share/android-cae/aster`. Con una imagen de Android preparada, `bash tools/ndk/check-python.sh arm64-v8a` valida la biblioteca estándar comprimida y el intérprete en el formato empleado por la app.

Para comprobar los componentes por ABI en una máquina limpia, el flujo de GitHub Actions `Bibliotecas Android` usa una matriz independiente de cinco trabajos. Se ejecuta en `main` cuando cambia el propio archivo del flujo. Las etapas de cálculo y CAD se verifican por separado. Se conservan en caché los prefijos completos de compilaciones satisfactorias. No se generan publicaciones ni se emplean credenciales de firma. La caché no sustituye la copia local.

En Linux se pueden reproducir las etapas con `bash tools/ndk/build-native.sh arm64-v8a` después de ejecutar `prepare.sh`. Para acotar el trabajo se pueden especificar etapas en orden, por ejemplo `bash tools/ndk/build-native.sh x86 gomp check-fortran`. Los registros se guardan en `$CAE_BUILD_ROOT/logs`.

## Caché privada de prefijos base (sin recompilar tras reinicios)

Para evitar recompilar toda la pila compartida (`libgfortran`, `libgomp`, Python `3.11.18`, NumPy, OpenBLAS, HDF5, MED, METIS, SCOTCH, MUMPS, OCCT `8.0.2` + `DRAWEXE -b`, Gmsh `5.0.0`, Tcl `8.6.19`, Eigen `3.4.1`) cuando se limpia `/tmp`, los prefijos completos (`include/`, `lib/`, `bin/`, `share/`) y herramientas de host/Bionic se guardan y restauran desde el repositorio privado `Danielk10/cae-android-ndk-cache` (`ndk30-base-v1`):

```bash
export CAE_BUILD_ROOT=/tmp/cae-android
bash tools/ndk/cache.sh restore-all          # restaura host/bionic y las ABI disponibles
bash tools/ndk/cache.sh save-prefix arm64-v8a # guarda prefijo base actualizado con SHA-256
```

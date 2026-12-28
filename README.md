# Aster FEA Studio

Aplicación Android en desarrollo para resolver modelos con Code_Aster, mallar con Gmsh y trabajar con geometría de Open CASCADE. El identificador reservado es `com.diamon.aster`. La distribución prevista es independiente de Google Play.

## Progreso

La migración está en curso. El primer programa de prueba Fortran se ha compilado y enlazado con GNU OpenMP para las cinco ABI. La suma de 1 a 100 devuelve 5050 con uno y cuatro hilos en ARM64 con las bibliotecas de Android API 24 sobre QEMU. Esto valida el enlace del ejemplo. El motor y sus módulos científicos aún necesitan compilación y pruebas.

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
bash tools/ndk/occt.sh arm64-v8a
```

Las versiones y sumas de las fuentes están en [sources.lock](tools/ndk/sources.lock). Se evalúan Code_Aster 18.2.2 y la estable 17.6.0. Las pruebas deben cubrir los tamaños de enteros, las bibliotecas numéricas, el intercambio MED, el mallado de geometría STEP y un cálculo de referencia antes de empaquetar una versión.

## Procedencia

- [Code_Aster](https://gitlab.com/codeaster/src) y [prerrequisitos](https://codeaster.readthedocs.io/en/latest/installation.html)
- [Gmsh](https://gmsh.info/) y [Open CASCADE](https://github.com/Open-Cascade-SAS/OCCT/releases)
- [GNU Fortran](https://gcc.gnu.org/fortran/) y [CPython](https://www.python.org/)

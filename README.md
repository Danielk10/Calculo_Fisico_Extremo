# Aster FEA Studio

[![Android](https://img.shields.io/badge/Android-7.0%2B%20(API%2024--37)-3DDC84?logo=android&logoColor=white)](https://developer.android.com)
[![ABIs](https://img.shields.io/badge/ABIs-5%20(arm64%20|%20armv7%20|%20x86%20|%20x86__64%20|%20riscv64)-blue?logo=arm&logoColor=white)](https://developer.android.com/ndk)
[![16 KiB Pages](https://img.shields.io/badge/ELF%20Page%20Size-16%20KiB-success)](https://developer.android.com/guide/practices/page-sizes)
[![Code_Aster](https://img.shields.io/badge/Code__Aster-v17.6.0%20(MUMPS%2BMED)-darkblue)](https://gitlab.com/codeaster/src)
[![TFEL/MFront](https://img.shields.io/badge/TFEL%2FMFront-v4.2.6%20%2B%20MGIS%202.2.3-blueviolet)](https://github.com/thelfer/tfel)
[![OpenCASCADE](https://img.shields.io/badge/OpenCASCADE-v8.0.2%20(VTK%2BglTF)-orange)](https://www.opencascade.com)
[![VTK](https://img.shields.io/badge/VTK-v9.7.2%20(GLES%2FEGL)-teal)](https://vtk.org)
[![Gmsh](https://img.shields.io/badge/Gmsh-v5.0.0-red)](https://gmsh.info)
[![Python](https://img.shields.io/badge/Python-3.11.18%20%2B%20NumPy%201.26.4-3776AB?logo=python&logoColor=white)](https://www.python.org)
[![License: GPL v3](https://img.shields.io/badge/License-GPLv3-blue.svg)](https://www.gnu.org/licenses/gpl-3.0)
[![Gradle](https://img.shields.io/badge/Gradle-9.9.1-02303A?logo=gradle&logoColor=white)](https://gradle.org)
[![AGP](https://img.shields.io/badge/AGP-9.5.1-green)](https://developer.android.com/build)

**Aster FEA Studio** (`com.diamon.aster`) es una plataforma nativa de simulación termomecánica y elementos finitos para Android basada en **Code_Aster 17.6.0**, **TFEL/MFront 4.2.6**, **MGIS 2.2.3**, **Gmsh 5.0.0**, **OpenCASCADE 8.0.2 completo** y **VTK 9.7.2 completo (GLES/EGL)**. Toda la cadena se compila desde código fuente verificado por SHA-256 con **Android NDK r30 (`30.0.16248370`)** y **GCC 16.2.0 Fortran** para las **5 arquitecturas Android** con páginas de **16 KiB** y cumplimiento estricto de **Android W^X** (**sin Termux, sin X11 y sin Tk**).

La distribución se realiza exclusivamente mediante **5 APK independientes por ABI en GitHub Releases** (sin Google Play).

---

## 📄 Pila Científica Nativa (NDK r30, 5 ABI, 16 KiB)

Todos los ejecutables (`libpython_bin.so`, `libgmsh_bin.so`, `libmdump_bin.so`, `libmfront_bin.so`, `libDRAWEXE_bin.so`, `libtclsh_bin.so`) y bibliotecas viven en `nativeLibraryDir` con **SONAME plano sin versión**, cero `RPATH`/`RUNPATH`/`TEXTREL`, un único runtime OpenMP (**GNU `libgomp.so`**, cero `libomp.so`), un único runtime Fortran (**`libgfortran.so`**) y **0 ELF en `assets/`**:

| Componente | Versión | Propósito | Licencia |
| :--- | :--- | :--- | :--- |
| **Code_Aster** | **17.6.0** | Solucionador FEA multifísico (`libaster.so`, `libAsterMFrOfficial.so`, catálogo Jeveux `elem.1`) | **GNU GPL v3.0** |
| **TFEL / MFront** | **4.2.6** | Compilador y biblioteca de leyes constitutivas (`libTFEL*.so`, `libmfront_bin.so`) | **GNU GPL v3.0 / CECILL-A** |
| **MGIS** | **2.2.3** | Interfaz genérica MFront (`libMFrontGenericInterface.so`) | **LGPL / CECILL-C** |
| **MUMPS** | **5.7.3** | Solucionador directo disperso (METIS `5.1.0` 64-bit, SCOTCH `7.0.4`, PORD, `mpiseq`) | **CeCILL-C** |
| **OpenBLAS / LAPACK** | **0.3.34** | Álgebra lineal optimizada multihilo (`MAX_THREADS=8`) | **BSD 3-Clause** |
| **HDF5 / MEDfile** | **1.14.6 / 6.0.1** | Formato estándar MED de mallas y campos (`libmedC.so`, `libmed.so`, `libmdump_bin.so`) | **BSD / LGPL-3.0** |
| **Python / NumPy** | **3.11.18 / 1.26.4** | Entorno de ejecución Python de Code_Aster y bindings `med`/`numpy` | **PSF / BSD-3** |
| **OpenCASCADE (OCCT)** | **8.0.2 completo** | Núcleo CAD 3D, STEP/IGES/BREP/glTF (`TKDEGLTF`/`TKXSDRAWGLTF`), puente VTK (`TKIVtk`/`TKIVtkDraw`) y `DRAWEXE -b` headless sin Tk/X11 | **GNU LGPL v2.1** |
| **VTK** | **9.7.2 completo** (`154` `.so` + `proj.db`) | Visualización científica y filtros de mallas con renderizado GLES/EGL (`-DVTK_USE_X=OFF`) | **BSD 3-Clause** |
| **Gmsh** | **5.0.0** | Generador de mallas 1D/2D/3D con salida directa a MED (`libgmsh_bin.so`) | **GNU GPL v2.0+** |
| **oneTBB / Draco / RapidJSON** | **2023.2.0 / 1.5.9 / 1.1.0** | Concurrencia, compresión 3D y glTF para OCCT | **Apache 2.0 / MIT** |
| **FreeType / FreeImage / Tcl** | **2.13.3 / 3.18.0 / 8.6.19** | Fuentes, imágenes y Tcl headless para `DRAWEXE -b` | **FTL / FIPL / BSD** |

---

## 🛠️ Arquitecturas y Especificaciones

| ABI | API nativa | Compilador NDK r30 (`30.0.16248370`) | Validación |
| :--- | :---: | :--- | :--- |
| **`arm64-v8a`** | 24 | `aarch64-linux-android24` | QEMU Android (Gmsh OCCT→MED + MUMPS/METIS 1/4 hilos + SCOTCH 4 hilos + `mdump`) |
| **`armeabi-v7a`** | 24 | `armv7a-linux-androideabi24` | QEMU Android (Gmsh OCCT→MED + MUMPS/METIS 1/4 hilos + SCOTCH 4 hilos + `mdump`) |
| **`x86`** | 24 | `i686-linux-android24` | QEMU Android (Gmsh OCCT→MED + MUMPS/METIS 1/4 hilos + SCOTCH 4 hilos + `mdump`) |
| **`x86_64`** | 24 | `x86_64-linux-android24` | QEMU Android (Gmsh OCCT→MED + MUMPS/METIS 1/4 hilos + SCOTCH 4 hilos + `mdump`) |
| **`riscv64`** | 37 | `riscv64-linux-android37` | Auditoría estática ELF 16 KiB + generación de `elem.1` + paquete APK nativo |

- **SDK:** `compileSdk 37` · `targetSdk 37` · `minSdk 24` (`build-tools 37.0.0`, `cmake 4.1.2`)
- **Gradle / AGP / JDK:** Gradle `9.9.1`, AGP `9.5.1`, JDK 21 (Java 11 fuente)
- **Distribución:** 5 APK independientes por ABI (`AsterFEAStudio-1.0.0-{arm64-v8a,armeabi-v7a,x86,x86_64,riscv64}.apk`), `zipalign -c -P 16 4`, `0` ELF en `assets/`.

---

## 🧱 Compilación Reproducible y Caché Privada (`tools/ndk/`)

Las versiones y sumas SHA-256 de todas las fuentes están fijadas en [tools/ndk/sources.lock](tools/ndk/sources.lock).

```bash
export CAE_BUILD_ROOT=/tmp/cae-android
export ANDROID_SDK_ROOT=/tmp/android-sdk
export ANDROID_NDK_HOME="$ANDROID_SDK_ROOT/ndk/30.0.16248370"
export GRADLE_USER_HOME=/tmp/.gradle

# Opción A: restaurar base común v2 (VTK + OCCT completo) + overlay Code_Aster desde caché privada
CAE_CACHE_TAG=ndk30-base-v2 bash tools/ndk/cache.sh restore-all
bash tools/ndk/cache.sh restore-overlay aster all

# Opción B: compilar TFEL + MGIS + Code_Aster 17.6.0 sobre la base común v2
CAE_SOURCES="tfel mgis aster" bash tools/ndk/prepare.sh
for abi in arm64-v8a x86_64 armeabi-v7a x86 riscv64; do
  bash tools/ndk/build-native.sh "$abi" tfel mgis aster
  bash tools/ndk/verify-aster.sh "$abi"
  bash tools/ndk/cache.sh save-overlay aster "$abi"
done
```

### Generación y auditoría de los 5 APK independientes para GitHub
```bash
bash tools/ndk/build-apks.sh arm64-v8a x86_64 armeabi-v7a x86 riscv64
```
`build-apks.sh` ejecuta `:app:testDebugUnitTest`, `:app:lintDebug`, `:app:lintVitalRelease`, empaqueta vía [tools/ndk/package-aster.py](tools/ndk/package-aster.py), comprueba `zipalign -c -P 16 4`, verifica cada ELF por `e_machine`/16 KiB/grafo cerrado de dependencias y confirma `0` ELF en `assets/`.

---

## 📚 Documentación y Procedencia

- **[AGENTS.md](AGENTS.md)**: arquitectura NDK r30 de 5 ABI, parches y criterios de validación.
- **[RELEASE_NOTES_v1.0.0.md](RELEASE_NOTES_v1.0.0.md)**: notas del pre-lanzamiento vigente (`Aster FEA Studio v1.0.0`).
- **[PLAN_UI_ASTER_FEA_STUDIO.md](PLAN_UI_ASTER_FEA_STUDIO.md)**: guía de diseño de interfaz, módulos multifísica, visor híbrido OpenGL ES 3.0 + SceneView y checklist para Google Play.
- **[tools/ndk/sources.lock](tools/ndk/sources.lock)**: versiones exactas y sumas SHA-256.
- [Code_Aster](https://gitlab.com/codeaster/src) · [TFEL/MFront](https://github.com/thelfer/tfel) · [MGIS](https://github.com/thelfer/MFrontGenericInterfaceSupport) · [Gmsh](https://gmsh.info/) · [OpenCASCADE](https://www.opencascade.com/) · [VTK](https://vtk.org/)

---

## 👤 Autor

**Daniel Diamon**  
Tinaquillo, Cojedes, Venezuela  
Desarrollador independiente

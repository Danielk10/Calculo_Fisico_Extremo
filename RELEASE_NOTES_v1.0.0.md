# Aster FEA Studio — v1.0.0 (`versionCode 1`)

## Español

Primer pre-lanzamiento multi-ABI de **Aster FEA Studio** (`com.diamon.aster`) compilado íntegramente desde código fuente con **Android NDK r30 (`30.0.16248370`)**, **GCC `16.2.0` Fortran**, alineación de páginas **16 KiB** y cumplimiento estricto de **Android W^X** (**sin Termux, sin X11 y sin Tk**).

### Novedades y pila científica incluida

- **5 arquitecturas Android independientes:** `arm64-v8a`, `armeabi-v7a`, `x86`, `x86_64` (API 24–37) y `riscv64` (API 37).
- **Motor multifísica y FEA completo:**
  - **Code_Aster `17.6.0`** (`libaster.so`, `libAsterMFrOfficial.so`, catálogo Jeveux `elem.1`, GNU `libgomp.so` + `libgfortran.so` únicos).
  - **TFEL / MFront `4.2.6`** (`libmfront_bin.so`, `libTFEL*.so`, `libAsterInterface.so`, `libCyranoInterface.so`) y **MGIS `2.2.3`** (`libMFrontGenericInterface.so`).
  - **MUMPS `5.7.3`** (METIS `5.1.0` 64-bit, SCOTCH `7.0.4`, PORD, `mpiseq`) + **OpenBLAS `0.3.34`** (`MAX_THREADS=8`).
  - **Python `3.11.18`** + **NumPy `1.26.4`** + **HDF5 `1.14.6`** + **MED `6.0.1`** (`libmdump_bin.so`).
- **CAD, mallado y visualización científica completos:**
  - **OpenCASCADE `8.0.2` completo:** glTF (`TKDEGLTF`, `TKXSDRAWGLTF`), puente VTK (`TKIVtk`, `TKIVtkDraw`), `oneTBB 2023.2.0`, `Google Draco 1.5.9`, `RapidJSON 1.1.0`, `FreeType 2.13.3`, `FreeImage 3.18.0` y `DRAWEXE -b` headless sobre `Tcl 8.6.19` sin Tk/X11 ni `fdsan_bypass`.
  - **VTK `9.7.2` completo (`154` `.so` GLES/EGL + `proj.db`)** en las 5 ABI.
  - **Gmsh `5.0.0`** con salida directa OCCT → MED (`libgmsh_bin.so`).
- **Auditoría y validación:**
  - **QEMU Android (4 ABI: `arm64-v8a`, `x86_64`, `armeabi-v7a`, `x86`):** `Gmsh 5.0.0` OCCT → MED + `MECA_STATIQUE` con `MUMPS/METIS` (1 y 4 hilos OpenMP, acuerdo `< 1e-12`), `MUMPS/SCOTCH` (4 hilos, error relativo `~3.6e-16` a `7.1e-16`) y `mdump` MED `6.0.1`.
  - **Auditoría de paquetes (5 ABI):** `:app:testDebugUnitTest`, `:app:lintDebug`, `:app:lintVitalRelease` aprobados; `zipalign -c -P 16 4`, `327` ELF verificados por ABI (`16 KiB`, grafo cerrado de dependencias) y `0` ELF en `assets/`.
- **Paquetes independientes por arquitectura:**
  - `AsterFEAStudio-1.0.0-arm64-v8a.apk` (`139 MiB`)
  - `AsterFEAStudio-1.0.0-armeabi-v7a.apk` (`124 MiB`)
  - `AsterFEAStudio-1.0.0-x86_64.apk` (`152 MiB`)
  - `AsterFEAStudio-1.0.0-x86.apk` (`155 MiB`)
  - `AsterFEAStudio-1.0.0-riscv64.apk` (`140 MiB`)

---

## English

First 5-ABI pre-release of **Aster FEA Studio** (`com.diamon.aster`), built 100 % from source with **Android NDK r30 (`30.0.16248370`)**, **GCC `16.2.0` Fortran**, **16 KiB ELF page alignment**, and strict **Android W^X compliance** (**zero Termux, zero X11/Tk**).

### Included Scientific Stack & Verification

- **5 standalone Android ABIs:** `arm64-v8a`, `armeabi-v7a`, `x86`, `x86_64` (API 24–37), and `riscv64` (API 37).
- **Full FEA & multiphysics stack:** **Code_Aster `17.6.0`** (`libaster.so`, `libAsterMFrOfficial.so`, Jeveux catalog `elem.1`), **TFEL / MFront `4.2.6`**, **MGIS `2.2.3`**, **MUMPS `5.7.3`** (64-bit METIS `5.1.0`, SCOTCH `7.0.4`, PORD), **OpenBLAS `0.3.34`**, **Python `3.11.18`**, **NumPy `1.26.4`**, **HDF5 `1.14.6`**, and **MED `6.0.1`** (`mdump`), using a single GNU `libgomp.so` + `libgfortran.so` runtime.
- **Full CAD, meshing & visualization:** complete **OpenCASCADE `8.0.2`** (`TKDEGLTF`, `TKXSDRAWGLTF`, `TKIVtk`, `TKIVtkDraw`, `oneTBB 2023.2.0`, `Draco 1.5.9`, `RapidJSON 1.1.0`, `FreeType 2.13.3`, `FreeImage 3.18.0`, headless `DRAWEXE -b` on `Tcl 8.6.19`), full **VTK `9.7.2`** (`154` GLES/EGL `.so` + `proj.db`), and **Gmsh `5.0.0`**.
- **Verification:** QEMU Android benchmarks (`Gmsh` OCCT → MED, `MUMPS/METIS` 1 & 4 OpenMP threads agreeing within `< 1e-12`, `MUMPS/SCOTCH` 4 threads `rel_err ~3.6e-16`–`7.1e-16`, `mdump` MED `6.0.1`) across `arm64-v8a`, `x86_64`, `armeabi-v7a`, and `x86`; static 16 KiB ELF audit on `riscv64`; `:app:testDebugUnitTest`, `:app:lintDebug`, `:app:lintVitalRelease`, `zipalign -c -P 16 4`, `327` verified ELFs per APK, `0` ELFs in `assets/`.

---

## Licencia / License

GNU General Public License v3.0 (GPLv3). Code_Aster Copyright © EDF R&D.

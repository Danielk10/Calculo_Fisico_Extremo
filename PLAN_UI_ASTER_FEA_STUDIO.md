# Plan de Arquitectura e Interfaz de Usuario — Aster FEA Studio (`com.diamon.aster`)

Guía técnica y de producto para evolucionar **Aster FEA Studio** desde su consola/visor actual hacia una aplicación Android completa de ingeniería multifísica, inspirada en la arquitectura probada de **Structural Analysis FEA 3D** (`Calculo_Estructural`, `com.diamon.civil`) y diseñada para aprovechar al máximo **Code_Aster `17.6.0`**, **TFEL/MFront `4.2.6`**, **MGIS `2.2.3`**, **MUMPS `5.7.3`**, **MED `6.0.1`**, **Gmsh `5.0.0`**, **OpenCASCADE `8.0.2` completo** y **VTK `9.7.2` completo** en las 5 ABI (y publicable en Google Play en AAB de 4 ABI).

---

## 1. ¿A quién se dirige? Posicionamiento frente a `Calculo_Estructural`

Para que ambas aplicaciones **se complementen sin duplicarse ni competir entre sí** en Google Play y GitHub:

| Dimensión | `Calculo_Estructural` (CalculiX `2.24`) | `Aster FEA Studio` (Code_Aster `17.6.0`) |
| :--- | :--- | :--- |
| **Enfoque principal** | Ingeniería **civil/estructural rápida** (pórticos, vigas, cerchas, losas, muros) y sólidos elásticos 3D | Ingeniería **multifísica y mecánica avanzada** (no lineal, termomecánica, modal/pandeo, materiales MFront, sólidos 3D y estructuras avanzadas) |
| **Público objetivo** | Ingenieros civiles, estructuristas y estudiantes de estructuras | Ingenieros mecánicos, civiles avanzados, aeroespaciales, energía, geotécnicos, investigadores y estudiantes de posgrado FEA |
| **Ventaja diferencial del solver** | Flujo directo y ligero `.inp` / `.frd` con SPOOLES MT | **MUMPS `5.7.3` (METIS/SCOTCH)**, formato estándar industrial **MED `6.0.1`**, leyes constitutivas **TFEL/MFront `4.2.6`**, scripting real en **Python `3.11` + NumPy** |
| **Distribución** | 5 APK en GitHub + AAB 4-ABI en Google Play (GPL v3) | 5 APK en GitHub + **viable para AAB 4-ABI en Google Play (GPL v3)** una vez completada la UI |

### Conclusión sobre módulos objetivo
La mejor estrategia es estructurar **Aster FEA Studio** alrededor de **4 módulos bien diferenciados** (con el mismo nivel de claridad que `Calculo_Estructural`, pero explotando lo que solo Code_Aster hace):

1. **🧊 Módulo de Sólidos 3D y Multifísica (módulo estrella):**
   - **Estático Lineal (`MECA_STATIQUE`):** esfuerzos de Von Mises (`SIEQ_NOEU`), esfuerzos principales, desplazamientos (`DEPL`), reacciones nodales.
   - **No Lineal / Plasticidad (`STAT_NON_LINE`):** plasticidad elastoplástica (`VMIS_ISOT_LINE`, `VMIS_ISOT_TRAC`) y leyes constitutivas **TFEL/MFront** con carga incremental y curva carga-desplazamiento.
   - **Termomecánica Acoplada (`THER_LINEAIRE` → `MECA_STATIQUE`):** temperaturas prescritas, convección/flujo de calor, campo térmico `TEMP` y tensiones por dilatación térmica en piezas CAD 3D.
   - **Modal y Pandeo (`CALC_MODES`):** frecuencias naturales (Hz), formas modales animadas y carga crítica de pandeo.
2. **🏗️ Módulo Estructural y Placas/Cáscaras Avanzadas:**
   - Editor 2D/3D con *Snap-to-Grid* (inspirado en `GridEditorView` de `Calculo_Estructural`) generando scripts `code_aster` limpios con elementos `POU_D_T` (vigas Timoshenko), `DKT`/`COQUE_3D` (placas/cáscaras) y análisis estático, modal y sísmico espectral (`COMB_SISM_MODAL`).
   - Plantillas verificadas (viga en voladizo, pórtico sísmico modal, placa empotrada, depósito cilíndrico a presión, pieza termomecánica) con balance real de fuerzas y residuales MUMPS.
3. **📊 Módulo de Post-procesamiento Científico (MED `6.0.1` + VTK `9.7.2`):**
   - Lectura nativa de archivos `.rmed` (de la propia app o importados desde Salome-Meca / Code_Aster de escritorio).
   - Selector de campo (`DEPL`, `SIEQ_NOEU`, `SIEF_NOEU`, `TEMP`, modos propios), factor de deformada, plano de corte (*clip/slice* con VTK), escala cromática, sonda nodal (tocar/consultar nodo máximo y mínimo) y exportación a `.vtu`/`.glb`/PDF.
4. **💻 Módulo de Terminal Nativa NDK (Consola Interactiva de Ingeniería):**
   - Inspirada directamente en el módulo `terminal/` de `Calculo_Estructural` (`TerminalFragment`, `TerminalCommandExecutor`, editor de scripts), ejecutando de forma directa y segura desde `nativeLibraryDir` (W^X) **todos los binarios nativos** del ecosistema:
     - **Intérprete y solvers:** `python3` (`libpython_bin.so` con `code_aster`, `numpy`, `med`, `gmsh`), `mfront` (`libmfront_bin.so`), `gmsh` (`libgmsh_bin.so`), `DRAWEXE -b` (`libDRAWEXE_bin.so` headless con `pload ALL` + `pload VIS` VTK), `tclsh` (`libtclsh_bin.so`) y `mdump` (`libmdump_bin.so` para inspeccionar `.rmed`).
     - **Comandos integrados de consola y archivos:** `ls`, `cd`, `pwd`, `mkdir`, `rm`, `cat`, `cp`, `mv`, `clear`, `help` (ocultando directorios internos del sistema igual que `Calculo_Estructural`) y comandos de autodiagnóstico rápido: `test-aster`, `test-mumps`, `test-med`, `test-mfront`, `test-gmsh`, `test-draw`, `test-vtk`.
     - **Editor de scripts y control de procesos:** edición/ejecución de `.py`, `.comm`, `.geo`, `.mfront` y `.tcl` con `android:saveEnabled="false"` (evitando `TransactionTooLargeException`), historial persistente (▲/▼), botón **Abortar** (`Process.destroyForcibly()`), copiar/compartir log e importar/exportar archivos vía `SafeIntentLauncher`.

---

## 2. Motor Gráfico 3D: ¿SceneView, OpenGL ES 3.0 o Ambos?

**Recomendación: Arquitectura Híbrida (AMBOS — igual que `Calculo_Estructural`), asignando a cada motor exactamente aquello en lo que es superior.**

| Criterio | OpenGL ES 3.0 Nativo (`GLSurfaceView`) | SceneView `4.18.0` / Google Filament |
| :--- | :--- | :--- |
| **Uso óptimo en Aster** | **Post-procesamiento FEA interactivo:** mallas con colores por nodo/elemento, deformada continua con slider a 60 FPS, animación de modos propios, wireframe, ejes, cortes VTK, selección táctil de caras/grupos físicos | **Visualización CAD y presentación PBR/Unlit:** piezas STEP/IGES/BREP convertidas a `.glb` vía OCCT `TKDEGLTF`, exportación de resultados a `.glb` (`KHR_materials_unlit`) con iluminación y cámara orbital suave |
| **Actualización dinámica de vértices/colores** | **Inmediata (VBO/EBO en GPU)** sin regenerar archivos `.glb` en disco al mover sliders o cambiar de paso temporal | Requiere generar o recargar un `.glb` al cambiar de campo/deformada |
| **Compatibilidad de ABI** | **5/5 ABI** (`arm64-v8a`, `armeabi-v7a`, `x86`, `x86_64` y **`riscv64`**) | **4/5 ABI** (Filament solo distribuye `.so` para las 4 ABI de Play; **no incluye `riscv64`**) |
| **Peso adicional en el APK/AAB** | `0 MiB` (API nativa de Android) | `~4–6 MiB` comprimidos por ABI (en las 4 ABI estándar) |
| **Base ya existente** | Ya tienes `StructuralGLSurfaceView` y `Structural3DRenderer` en `com.diamon.aster.renderer` | Patrón ya probado y validado en `Calculo_Estructural` (`INFORME_SCENEVIEW_MIGRACION.md`) |

### Regla práctica de integración híbrida
1. **En el editor de geometría/malla y visor de resultados FEA (sliders de deformada, pasos no lineales, animación modal, mapa térmico, wireframe, selección de caras):** usar **OpenGL ES 3.0 nativo** (evolucionando `Structural3DRenderer` a VBO indexados + shaders GLSL 300 es con paleta Turbo/Viridis/Jet, barra de colores en overlay y gestos táctiles orbit/pan/zoom).
2. **En la vista previa CAD fotorrealista y exportación/vista `.glb`:** usar **SceneView `4.18.0` / Filament** en las 4 ABI estándar (`arm64-v8a`, `armeabi-v7a`, `x86`, `x86_64`), encapsulado tras una interfaz `Viewport3DController` con **detección automática de soporte nativo Filament** y *fallback* transparente a **OpenGL ES 3.0** en `riscv64` (sin duplicar jamás `.so` de otra ABI).
3. **Puente C++ JNI con OCCT `8.0.2` + VTK `9.7.2` (ya compilados en `ndk30-base-v2`):**
   - **OCCT (`OcctPrimitivesJNI` + `OcctBooleanJNI` + `TKDEGLTF`):** portar el módulo C++ de `Calculo_Estructural` para crear primitivas, booleanas y convertir STEP/IGES/BREP a `.glb` y `.brep` directo en JNI.
   - **VTK `9.7.2` (`libvtkFiltersCore-9.7.so`, `libvtkFiltersGeneral-9.7.so`, `libvtkIOXML-9.7.so`, `libvtkIOGeometry-9.7.so`):** calcular cortes (*vtkCutter* / *vtkClipDataSet*), normales suaves, mallas superficiales de sólidos volumétricos (`vtkDataSetSurfaceFilter`) y exportar `.vtu`/`.stl`/`.glb` en milisegundos sin escribir código geométrico manual.

---

## 3. Estructura Recomendada de Paquetes Android (`com.diamon.aster`)

Siguiendo la modularidad limpia de `Calculo_Estructural`:

```text
app/src/main/
├── cpp/
│   ├── CMakeLists.txt                  # -Wl,-z,max-page-size=16384, enlaza OCCT + VTK + MED desde $CAE_PREFIX_ROOT
│   ├── native_bridge.cpp               # JNI principal (versión, diagnósticos)
│   ├── OcctCadJni.cpp                  # Primitivas, booleanas, import/export STEP/IGES/BREP/GLB (TKDEGLTF)
│   └── VtkMedPostJni.cpp               # Conversor MED/VTU -> buffers OpenGL ES 3.0 (vértices/normales/escalares) + GLB unlit + cortes VTK
└── java/com/diamon/aster/
    ├── core/
    │   ├── ui/                         # MainActivity (NavigationBar 4 pestañas + Edge-to-Edge), AboutLicensesActivity (GPL v3)
    │   ├── io/                         # ProjectStore (JSON proyectos), SafeIntentLauncher (SAF con respaldo ACTION_GET_CONTENT)
    │   ├── util/                       # RuntimeManager (extrae python311.zip + aster_data.zip W^X), NativeLoader
    │   └── export/                     # ProjectExporter (ZIP proyecto, PDF, RMED, GLB, VTU)
    ├── viewer/
    │   ├── Viewport3DController.java   # Interfaz común para GLES 3.0 y SceneView
    │   ├── Gles3FeaRenderer.java       # OpenGL ES 3.0 (VBO, shader iluminación + colormap + wireframe + deformada + animación modal)
    │   ├── Gles3FeaSurfaceView.java    # Gestos multitáctiles (orbit, pan, pinch-zoom, reset vista, pick cara)
    │   ├── SceneViewCadFragment.kt     # Visor SceneView 4.18.0 (Compose/View) para GLB/CAD con fallback automático a GLES3 en riscv64
    │   └── ColorBarOverlayView.java    # Leyenda numérica de unidades (MPa, mm, °C, Hz)
    ├── solids/
    │   ├── engine/
    │   │   ├── GmshMedRunner.java      # Gmsh 5.0.0 -> malla MED 6.0.1 con grupos físicos
    │   │   ├── AsterScriptGenerator.java # Genera scripts Python code_aster: MECA_STATIQUE, STAT_NON_LINE (MFront), THER_LINEAIRE, CALC_MODES
    │   │   ├── AsterRunner.java        # Ejecuta libpython_bin.so con OMP_NUM_THREADS, OPENBLAS_NUM_THREADS=1, PROJ_DATA, MUMPS
    │   │   └── MedResultSummary.java   # Lee resumen numérico real (desplazamientos, Von Mises, temp, frecuencias, residuales)
    │   ├── export/
    │   │   └── AsterPdfReportGenerator.java # Memoria de cálculo en PDF (Android PdfDocument / iText 7)
    │   └── ui/                         # SolidMultiphysicsFragment (geometría, malla, física, BCs/cargas, resolver, resultados)
    ├── structural/
    │   ├── engine/                     # Generador code_aster POU_D_T / DKT + plantillas sísmicas/modales
    │   └── ui/                         # StructuralFragment + GridEditorView (heredado de Calculo_Estructural)
    ├── terminal/
    │   ├── engine/                     # NativeTerminalExecutor (despacho W^X: python3, gmsh, DRAWEXE, tclsh, mfront, mdump + ls/cd/cat/mkdir/rm + test-*) + PythonSession
    │   ├── editor/                     # ScriptEditorActivity/Fragment (.py/.comm/.geo/.mfront/.tcl, saveEnabled=false)
    │   ├── export/                     # Exportación/compartición segura de logs y scripts (SafeIntentLauncher)
    │   └── ui/                         # TerminalFragment (barra Copiar/Abortar/Historial ▲▼, salida streaming, botones de prueba rápida)
    └── ads/                            # (Opcional si se monetiza en Play) AdMob + UMP con consentimiento, igual que Calculo_Estructural
```

### Decisiones técnicas críticas heredadas de `Calculo_Estructural` y `Flash-EEPROM-Tool`
- **`android:saveEnabled="false"`** en editores de script y logs extensos (evita `TransactionTooLargeException` al rotar o pasar a segundo plano).
- **`SafeIntentLauncher`** para todos los selectores SAF (`ACTION_OPEN_DOCUMENT` / `ACTION_CREATE_DOCUMENT` con respaldo `ACTION_GET_CONTENT` y aviso localizado si falta el proveedor de documentos).
- **W^X estricto y 16 KiB:** `useLegacyPackaging = true`, `keepDebugSymbols += ['**/*.so']`, `0` ELF en `assets/`, todos los ejecutables como `lib*_bin.so` en `jniLibs/<abi>/`.
- **Concurrencia limpia:** `OPENBLAS_NUM_THREADS=1` + `OMP_NUM_THREADS` acotado (p. ej. `min(cores, 4)`), memoria `--memory` adaptativa (`512 MB` en 32-bit `armeabi-v7a`/`x86`, `1024–2048 MB` en 64-bit según `ActivityManager.MemoryInfo`).
- **Rigor físico (aprendizaje de `Calculo_Estructural v0.4.8`):** separar estrictamente CAD importado de plantillas de ejemplo; reportar solo magnitudes medidas reales del solver (`DEPL`, `SIEQ_NOEU`, reacciones y residuales efectivos) y bloquear la exportación PDF si el cálculo fue abortado o falló.

---

## 4. Hoja de Ruta de Implementación (Paso a Paso)

### Fase 1 — Cimientos de UI y Motor W^X (1–2 semanas)
1. Migrar `app/build.gradle` a AndroidX Material 3 + ViewBinding + (opcional) Jetpack Compose + Kotlin `2.2.10` (misma versión que `Calculo_Estructural`).
2. Reemplazar la `MainActivity` monolítica por una navegación de **4 pestañas**: **Sólidos/Multifísica**, **Estructuras**, **Visor 3D**, **Terminal**.
3. Implementar el **Módulo de Terminal Nativa NDK** (`NativeTerminalExecutor` + `PythonSession` + `TerminalFragment` + editor de scripts) despachando directamente `libpython_bin.so`, `libgmsh_bin.so`, `libDRAWEXE_bin.so`, `libtclsh_bin.so`, `libmfront_bin.so` y `libmdump_bin.so` con cancelación segura (`Process.destroyForcibly()`), historial, `test-*` integrados y variables `PROJ_DATA`, `CASROOT`, `DRAWHOME`, `TCL_LIBRARY`, `ASTER_DATADIR`.
4. Añadir pantalla **Acerca de / Licencias GPL v3.0** (Code_Aster, TFEL/MFront, Gmsh, OCCT, VTK, MUMPS, Python) y gestor de proyectos en `filesDir/projects/`.

### Fase 2 — Visor 3D Híbrido (OpenGL ES 3.0 + SceneView) y Puente C++ JNI (2 semanas)
1. Portar `OcctPrimitivesJNI` + `OcctBooleanJNI` desde `Calculo_Estructural` al módulo `app/src/main/cpp/` de Aster (enlazando directamente `$CAE_PREFIX_ROOT/$abi` con `16 KiB`).
2. Actualizar `Structural3DRenderer` → `Gles3FeaRenderer` (OpenGL ES 3.0 con VBO, iluminación Phong/MatCap, escala de color nodal, wireframe, deformada parametrizable y animación sinusoidal para modos propios).
3. Integrar `SceneView 4.18.0` como modo de vista CAD/GLB en las 4 ABI estándar, con *fallback* automático a `Gles3FeaRenderer` en `riscv64`.
4. Añadir puente ligero en Python (`med` + `numpy`) o C++ (`VTK 9.7.2`) que convierta cualquier `.rmed` a malla superficial + campos escalares/vectoriales listos para GLES 3.0 y `.glb` unlit.

### Fase 3 — Flujos Guiados de Ingeniería (2–3 semanas)
1. **Sólidos 3D & Multifísica:** asistentes de 4 tipos de análisis (`MECA_STATIQUE`, `STAT_NON_LINE` + MFront, `THER_LINEAIRE` acoplado, `CALC_MODES`), biblioteca de materiales (acero, aluminio, titanio, hormigón, ley elastoplástica MFront), importador STEP/IGES/BREP/MED y 6–8 ejemplos offline verificados.
2. **Estructuras:** adaptar `GridEditorView` de `Calculo_Estructural` para generar modelos `POU_D_T` / `DKT` en Code_Aster con análisis estático y modal/sísmico.
3. **Reportes PDF:** memoria de cálculo profesional (resumen del modelo, malla MED, parámetros del solver MUMPS, máximos medidos, equilibrio de reacciones y captura del visor 3D).

### Fase 4 — Validación, Empaquetado y Publicación en Google Play (1 semana)
1. Suite de pruebas unitarias JVM + pruebas analíticas QEMU en 4 ABI (`verify-aster.sh` ampliado con térmico + modal + plasticidad) + `:app:lintDebug :app:lintVitalRelease` con **0 errores**.
2. Generar:
   - **5 APK independientes por ABI** (`arm64-v8a`, `armeabi-v7a`, `x86`, `x86_64`, `riscv64`) para **GitHub Releases** (`--prerelease`).
   - **1 AAB de 4 ABI** (`arm64-v8a`, `armeabi-v7a`, `x86`, `x86_64`) para **Google Play**, auditando tamaño comprimido por ABI **`< 200 MiB`** y alineación **16 KiB**.
3. **Checklist obligatorio de Google Play:**
   - [ ] Firma de producción propia (`keystore.properties` fuera de Git; jamás exponer claves).
   - [ ] Cumplimiento GPL v3 visible en la app y repositorio fuente público actualizado.
   - [ ] Política de privacidad publicada en web y vinculada en la ficha y dentro de la app.
   - [ ] Declaraciones en Play Console: Seguridad de datos, anuncios (si aplica AdMob + UMP), clasificación de contenido y público objetivo.
   - [ ] Icono adaptativo 512×512, gráfico de funciones 1024×500 y capturas reales de los 4 módulos (teléfono y tablet).
   - [ ] Notas de versión traducidas en los **28 idiomas** (≤ 480 caracteres por idioma) + validación en `dry-run`.

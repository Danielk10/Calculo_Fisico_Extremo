# Aster FEA Studio

- Compilar desde las fuentes fijadas en tools/ndk. Mantener separadas las herramientas Linux y las bibliotecas Android. No incorporar instalaciones precompiladas externas.
- Trabajar con API 24 a 37. Compilar las cinco ABI y respetar el mínimo nativo de RISC-V. Validar cada ELF y sus dependencias antes de empaquetar.
- Usar GNU Fortran 16.2.0 con OpenMP y una sola biblioteca de ejecución. Mantener una tabla de unidades de E/S Fortran por proceso. Verificar que no se mezclan libgomp y libomp.
- Probar la última versión compatible del solver y conservar parches de tamaños de enteros, MUMPS y Bionic donde sean necesarios. Contrastar el resultado numérico con una referencia, también con varios hilos.
- Integrar Python, su biblioteca estándar y módulos en la app. Usar un visor y terminal sencillos. No publicar en Google Play.
- Trabajar directamente en `main` (el respaldo anterior queda en `respaldo-pre-ndk-5abi-20261228`). Hacer commits por avance comprobable y subir a `origin/main`. No guardar credenciales, objetos intermedios, SDK, cachés, volcados o archivos de firma en Git.

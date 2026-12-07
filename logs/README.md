# Logs históricos de compilación

## `codeaster_secuencial_logs.tar.gz`

Archivo de diagnóstico de la **compilación secuencial LP64** (la anterior a la
cadena 64-bit). No se usa en tiempo de ejecución ni en ninguna compilación; se
conserva como referencia histórica.

- Fecha: 6 de diciembre de 2026, 21:59
- Tamaño comprimido: 1.6 MB
- Tamaño descomprimido: 29.9 MB
- Contenido: 69 entradas
  - 68 logs de los pasos 01→09 (OpenBLAS, Boost, NumPy, HDF5, METIS, SCOTCH,
    MUMPS, MED y Code_Aster), incluidos los reintentos `b`, `c`, `d`, etc.
  - `codeaster_secuencial/.ca_env.sh` con el entorno usado en esa build.
- SHA-256: en `codeaster_secuencial_logs.tar.gz.sha256`

Comprobar y consultar:

```bash
cd logs
sha256sum -c codeaster_secuencial_logs.tar.gz.sha256
tar -xzf codeaster_secuencial_logs.tar.gz -C /tmp
less /tmp/codeaster_secuencial/logs/09_codeaster.log
```

La cadena 64-bit actual está documentada en `../README_64BIT.md` y no depende de
estos logs.

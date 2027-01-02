#!/usr/bin/env bash
# Compila y audita pruebas Gradle, lint y los 5 APK separados por ABI de Aster FEA Studio.
# Nunca sube ni publica paquetes; los APK quedan fuera del repositorio en $APK_OUT_DIR.
set -euo pipefail
repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
work="${CAE_BUILD_ROOT:-/tmp/cae-android-$UID}"
out_dir="${APK_OUT_DIR:-$work/apks/aster}"
export GRADLE_USER_HOME="${GRADLE_USER_HOME:-/tmp/gradle-home}"
export ASTER_GRADLE_BUILD_DIR="${ASTER_GRADLE_BUILD_DIR:-$work/gradle-build/aster}"
export ANDROID_SDK_ROOT="${ANDROID_SDK_ROOT:-/tmp/android-sdk}"
export ANDROID_NDK_HOME="${ANDROID_NDK_HOME:-$ANDROID_SDK_ROOT/ndk/30.0.16248370}"

mkdir -p "$out_dir" "$GRADLE_USER_HOME"
cd "$repo"

if [[ ! -f local.properties ]]; then
  printf 'sdk.dir=%s\n' "$ANDROID_SDK_ROOT" > local.properties
fi

abis=("$@")
if (( ${#abis[@]} == 0 )); then
  abis=(arm64-v8a x86_64 armeabi-v7a x86 riscv64)
fi

echo "=== 1. Gradle Unit Tests + Lint + Release Check (arm64-v8a) ==="
./gradlew --no-daemon -Pabis=arm64-v8a \
  :app:testDebugUnitTest :app:lintDebug :app:lintVitalRelease :app:assembleRelease

echo "=== 2. Build & Inspect Separate Per-ABI APKs ==="
for abi in "${abis[@]}"; do
  echo "--- Building APK for $abi ---"
  ./gradlew --no-daemon -Pabis="$abi" :app:assembleDebug
  src_apk="$ASTER_GRADLE_BUILD_DIR/app/outputs/apk/debug/app-debug.apk"
  test -s "$src_apk"
  "$ANDROID_SDK_ROOT/build-tools/37.0.0/zipalign" -c -P 16 4 "$src_apk"
  dst_apk="$out_dir/AsterFEAStudio-1.0.0-$abi.apk"
  cp -f "$src_apk" "$dst_apk"
  (cd "$out_dir" && sha256sum "$(basename "$dst_apk")" > "$(basename "$dst_apk").sha256")
  python3 - "$dst_apk" "$abi" <<'PY'
import struct, sys, zipfile

MACHINES = {"arm64-v8a": (2, 183), "armeabi-v7a": (1, 40), "x86_64": (2, 62),
            "x86": (1, 3), "riscv64": (2, 243)}
apk_path, abi = sys.argv[1], sys.argv[2]
with zipfile.ZipFile(apk_path, "r") as zf:
    names = zf.namelist()
    lib_entries = [n for n in names if n.startswith("lib/")]
    abis_in_apk = sorted({n.split("/")[1] for n in lib_entries if len(n.split("/")) >= 3})
    assert abis_in_apk == [abi], f"ABIs inesperadas en {apk_path}: {abis_in_apk}"
    assert len(lib_entries) >= 120, f"Faltan .so en {apk_path}: {len(lib_entries)}"
    for n in lib_entries:
        assert n.endswith(".so"), f"Entrada no-.so en lib/: {n}"
        hdr = zf.read(n)[:20]
        assert hdr[:4] == b"\x7fELF", f"No es ELF: {n}"
        got = (hdr[4], struct.unpack_from("<H", hdr, 18)[0])
        assert got == MACHINES[abi], f"ELF {n} es {got}, esperado {MACHINES[abi]}"
    asset_entries = [n for n in names if n.startswith("assets/")]
    for n in asset_entries:
        assert not n.endswith(".so"), f"No debe haber .so en assets/: {n}"
        head = zf.read(n)[:4]
        assert head != b"\x7fELF", f"ELF prohibido en assets/: {n}"
    assert "assets/aster/python311.zip" in asset_entries
    assert "assets/aster/aster_data.zip" in asset_entries
    assert f"assets/aster/sysconfig_{abi}.zip" in asset_entries
size_mb = __import__("os").path.getsize(apk_path) / (1024 * 1024)
print(f"APK VERIFIED OK: {apk_path} ({size_mb:.1f} MiB, {len(lib_entries)} ELF {abi}, 0 ELF en assets)")
PY
done

ls -lh "$out_dir"/AsterFEAStudio-*.apk

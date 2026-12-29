#!/usr/bin/env bash
# Guarda y restaura la caché privada de prefijos compilados (include/, lib/, bin/, share/)
# y herramientas de host/Bionic en el repositorio privado Danielk10/cae-android-ndk-cache.
# Excluye estrictamente binarios de OpenSees, APK, AAB y claves de firma.
set -euo pipefail

work="${CAE_BUILD_ROOT:-/tmp/cae-android}"
repo="${CAE_CACHE_REPO:-Danielk10/cae-android-ndk-cache}"
tag="${CAE_CACHE_TAG:-ndk30-base-v1}"

usage() {
  cat >&2 <<'EOF'
Uso:
  cache.sh save-prefix <abi>       Empaqueta y sube prefix/<abi> (sin OpenSees ni claves)
  cache.sh save-host               Empaqueta y sube host/py311, host/gcc16 y bionic/
  cache.sh restore-prefix <abi>    Descarga, verifica SHA-256 y extrae prefix/<abi>
  cache.sh restore-host            Descarga, verifica SHA-256 y extrae host/ y bionic/
  cache.sh restore-all             Restaura host/bionic y las 5 ABI disponibles
EOF
  exit 2
}

cmd="${1:-}"
[[ -n "$cmd" ]] || usage
shift

need_zstd() {
  command -v zstd >/dev/null 2>&1 || { echo "Instala zstd primero (sudo apt-get install -y zstd)" >&2; exit 1; }
}

upload_asset() {
  local file="$1"
  local sha="$file.sha256"
  (cd "$(dirname "$file")" && sha256sum "$(basename "$file")" > "$(basename "$sha")")
  gh release upload "$tag" "$file" "$sha" --clobber -R "$repo"
}

download_and_extract() {
  local name="$1" dest="$2"
  local tmpd
  tmpd="$(mktemp -d "${TMPDIR:-/tmp}/cae-cache-XXXXXX")"
  trap 'rm -rf "$tmpd"' RETURN
  gh release download "$tag" -R "$repo" -p "$name" -p "$name.sha256" -D "$tmpd"
  (cd "$tmpd" && sha256sum -c "$name.sha256")
  mkdir -p "$dest"
  tar --zstd -xf "$tmpd/$name" -C "$dest"
}

case "$cmd" in
  save-prefix)
    abi="${1:?Indica la ABI (arm64-v8a|x86_64|armeabi-v7a|x86|riscv64)}"
    need_zstd
    test -d "$work/prefix/$abi" || { echo "No existe $work/prefix/$abi" >&2; exit 1; }
    tmpd="$(mktemp -d "${TMPDIR:-/tmp}/cae-cache-XXXXXX")"
    trap 'rm -rf "$tmpd"' EXIT
    arc="$tmpd/cae-base-ndk30-$abi.tar.zst"
    tar --zstd -cf "$arc" -C "$work/prefix" \
      --exclude='*OpenSees*' \
      --exclude='*opensees*' \
      --exclude='*.apk' \
      --exclude='*.aab' \
      --exclude='*.jks' \
      --exclude='*.keystore' \
      --exclude='__pycache__' \
      "$abi"
    ls -lh "$arc"
    upload_asset "$arc"
    echo "OK cache subida: $(basename "$arc") -> $repo@$tag"
    ;;
  save-host)
    need_zstd
    items=()
    for d in host/py311 host/gcc16 bionic; do
      [[ -d "$work/$d" ]] && items+=("$d")
    done
    (( ${#items[@]} > 0 )) || { echo "No hay host/ ni bionic/ en $work" >&2; exit 1; }
    tmpd="$(mktemp -d "${TMPDIR:-/tmp}/cae-cache-XXXXXX")"
    trap 'rm -rf "$tmpd"' EXIT
    arc="$tmpd/cae-host-bionic-ndk30.tar.zst"
    tar --zstd -cf "$arc" -C "$work" --exclude='__pycache__' "${items[@]}"
    ls -lh "$arc"
    upload_asset "$arc"
    echo "OK cache host subida: $(basename "$arc") -> $repo@$tag"
    ;;
  restore-prefix)
    abi="${1:?Indica la ABI}"
    need_zstd
    download_and_extract "cae-base-ndk30-$abi.tar.zst" "$work/prefix"
    echo "OK prefix restaurado en $work/prefix/$abi"
    ;;
  restore-host)
    need_zstd
    download_and_extract "cae-host-bionic-ndk30.tar.zst" "$work"
    echo "OK host y bionic restaurados en $work"
    ;;
  restore-all)
    need_zstd
    "$0" restore-host
    for abi in arm64-v8a x86_64 armeabi-v7a x86 riscv64; do
      if gh release view "$tag" -R "$repo" --json assets -q ".assets[].name" | grep -Fx "cae-base-ndk30-$abi.tar.zst" >/dev/null; then
        "$0" restore-prefix "$abi"
      fi
    done
    ;;
  *)
    usage
    ;;
esac

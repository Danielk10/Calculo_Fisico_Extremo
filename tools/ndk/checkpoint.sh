#!/usr/bin/env bash
# Uso local. Conservar los prefijos terminados fuera del repositorio y de /tmp.
set -euo pipefail
root="${CAE_BUILD_ROOT:-/tmp/cae-android-$UID}"
here="$(cd "$(dirname "$0")" && pwd)"
dest="${CAE_CHECKPOINTS:-$HOME/.local/share/android-cae/aster}"
umask 077
mkdir -p "$dest"
cd "$dest"
exec 9>.lock
flock 9
for abi in "${@:2}"; do
  case "$abi" in arm64-v8a|armeabi-v7a|x86|x86_64|riscv64) ;; *) exit 2 ;; esac
  name="$abi.tar.gz"
  case "${1:?save o restore}" in
    save)
      test -s "$root/prefix/$abi/lib/libgomp.a"
      tar -czf "$name.part" -C "$root" "prefix/$abi"
      tar -tzf "$name.part" > /dev/null
      mv -f "$name.part" "$name"
      sha256sum "$name" > "$name.sha256"
      (cd "$here"; sha256sum android.sh fortran.sh *.lock patches/*.patch) > "$name.sources"
      du -h "$name"
      ;;
    restore)
      sha256sum -c "$name.sha256"
      (cd "$here"; sha256sum -c "$dest/$name.sources")
      test ! -e "$root/prefix/$abi" || { echo "Ya existe un prefijo para $abi" >&2; exit 1; }
      mkdir -p "$root"
      tar -xzf "$name" -C "$root"
      ;;
    *) echo 'Uso: checkpoint.sh save|restore ABI [ABI ...]' >&2; exit 2 ;;
  esac
done

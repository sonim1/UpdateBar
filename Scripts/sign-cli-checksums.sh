#!/usr/bin/env bash
set +x
set -euo pipefail
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
tag="${1:?expected release tag}"
[[ "$tag" =~ ^v(0|[1-9][0-9]*)[.](0|[1-9][0-9]*)[.](0|[1-9][0-9]*)$ ]] || exit 64
key="${CLI_CHECKSUM_PRIVATE_KEY:?CLI checksum signing key is required}"
unset CLI_CHECKSUM_PRIVATE_KEY
cd "$root/dist"

for platform in macos-arm64 linux-x86_64; do
  archive="updatebar-${tag#v}-$platform.tar.gz"
  checksum="$archive.sha256"
  [[ -f "$archive" && ! -L "$archive" && -f "$checksum" && ! -L "$checksum" ]] || exit 66
  if ! cmp -s <(shasum -a 256 "$archive") "$checksum"; then
    echo "Cannot sign a noncanonical or incorrect checksum for $archive" >&2
    exit 66
  fi
  openssl dgst -sha256 -sign /dev/stdin -out "$checksum.sig" "$checksum" <<<"$key"
  openssl dgst -sha256 -verify <(bash "$root/Scripts/install-release.sh" --print-checksum-key) \
    -signature "$checksum.sig" "$checksum" >/dev/null || {
      echo "CLI signature did not verify against the installer's public key" >&2
      exit 66
    }
done

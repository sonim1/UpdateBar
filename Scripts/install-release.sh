#!/usr/bin/env bash
set -euo pipefail

# This script is also installed directly from stdin, so the trust anchor travels
# with the installer. Release jobs export the same public key for verification.
print_checksum_key() {
  printf '%s\n' '-----BEGIN PUBLIC KEY-----
MIIBojANBgkqhkiG9w0BAQEFAAOCAY8AMIIBigKCAYEAvpZIvwOztV8zauwaRoDF
ZY7J2tsBmcPfv3J9EO7QQFqh3jccWGzSs5bmrqec2+ay7EcnoCbnNmG3jVXmJ61Q
YlPfLTj8WEZIGe0l5tjsXJcRORBXGn7NPCMkFHyZWQmZJBMPH3nf6LScaiWRgvgJ
rDV1YFUX5ktUvKXKytfjYuK8mwaqWVzQqjsGDSzgeQ7LT2zKZ3nhd5nMchN6KSs/
g/foNhMs44CYuGU6h0E6JWDWisXt2Ue3xAw4CqRVlOU0a7yX5dLPH2ERStiQF7FJ
U0HlZ2lS2nmCvxTbUutxvYceU2kC9mSIN8+cbEWBP+y9xfnazo4lyH3vTPNHgZyD
Nycn/Lm6RHrjYp0ygYkUarJ2aQWT6ddiadiREUtvJMTtcfEKcwFNne8R4d6rFX5b
MYEp/goFJowqslpJ+2FdNPPuwzeKTzoy3FWO95pAcgwFWwt4qLmRhtSDIC3ZhDqN
u2Pmz93jKg+ofPqz4Jke35oaCEch3haddbtQGeQksx+5AgMBAAE=
-----END PUBLIC KEY-----'
}

if [[ "${1-}" == "--print-checksum-key" ]]; then
  print_checksum_key
  exit 0
fi

if [[ "${1-}" == "--help" ]]; then
  # shellcheck disable=SC2016 # Show the default path literally.
  printf '%s\n' \
    "Usage: Scripts/install-release.sh [tag]" \
    "" \
    "Download and install the prebuilt UpdateBar CLI archive from GitHub releases." \
    "" \
    "Arguments:" \
    "  [tag]   Release tag to install, e.g. v0.2.0. Defaults to latest." \
    "" \
    "Environment:" \
    "  UPDATEBAR_INSTALL_PREFIX   Directory to install updatebar into." \
    '                           Defaults to "$HOME/.local/bin".' \
    "  UPDATEBAR_GITHUB_REPO      GitHub repo in owner/name form." \
    '                            Defaults to "sonim1/UpdateBar".'
  exit 0
fi

for tool in awk curl grep gzip install mkdir mktemp rm tar uname cmp openssl; do
  if ! command -v "$tool" >/dev/null 2>&1; then
    echo "$tool is required to install release assets" >&2
    exit 1
  fi
done

REPO="${UPDATEBAR_GITHUB_REPO:-sonim1/UpdateBar}"
PLATFORM=""
ARCH=""

case "$(uname -s)" in
  Darwin) PLATFORM=macos ;;
  Linux) PLATFORM=linux ;;
  *) echo "Unsupported OS: $(uname -s)" >&2; exit 1 ;;
esac

case "$(uname -m)" in
  arm64|aarch64) ARCH=arm64 ;;
  x86_64|amd64) ARCH=x86_64 ;;
  *) echo "Unsupported architecture: $(uname -m)" >&2; exit 1 ;;
esac

RELEASE_PATH="${1:-latest}"
VERSION_TAG='^v(0|[1-9][0-9]*)[.](0|[1-9][0-9]*)[.](0|[1-9][0-9]*)$'
if [[ "$RELEASE_PATH" != "latest" && ! "$RELEASE_PATH" =~ $VERSION_TAG ]]; then
  echo 'Expected latest or a tag of the form vX.Y.Z' >&2
  exit 1
fi
if [[ "$RELEASE_PATH" == "latest" ]]; then
  RELEASE_URL="https://api.github.com/repos/${REPO}/releases/latest"
else
  RELEASE_URL="https://api.github.com/repos/${REPO}/releases/tags/${RELEASE_PATH}"
fi

RELEASE_JSON="$(mktemp)"
TMP_DIR="$(mktemp -d)"
PREFIX="${UPDATEBAR_INSTALL_PREFIX:-$HOME/.local/bin}"

cleanup() {
  rm -f "$RELEASE_JSON"
  rm -rf "$TMP_DIR"
}
trap cleanup EXIT

if ! curl -fsSL "$RELEASE_URL" > "$RELEASE_JSON"; then
  echo "Failed to fetch GitHub release metadata: $RELEASE_URL" >&2
  exit 1
fi

RELEASE_ERROR_MESSAGE="$(awk -F'"' '$2 == "message" { print $4; exit }' "$RELEASE_JSON")"
if [[ -n "$RELEASE_ERROR_MESSAGE" ]] && ! grep -Fq '"browser_download_url"' "$RELEASE_JSON"; then
  echo "GitHub release lookup failed for $RELEASE_URL: $RELEASE_ERROR_MESSAGE" >&2
  exit 1
fi

TAG="$(awk -F'"' '$2 == "tag_name" {print $4}' "$RELEASE_JSON")"
if [[ ! "$TAG" =~ $VERSION_TAG || ( "$RELEASE_PATH" != "latest" && "$TAG" != "$RELEASE_PATH" ) ]]; then
  echo 'Release metadata does not match the requested version' >&2
  exit 1
fi
ARCHIVE_NAME="updatebar-${TAG#v}-${PLATFORM}-${ARCH}.tar.gz"
ASSET_URL="https://github.com/${REPO}/releases/download/${TAG}/${ARCHIVE_NAME}"
ASSET_SHA_URL="${ASSET_URL}.sha256"
if ! grep -Fq "\"$ASSET_URL\"" "$RELEASE_JSON"; then
  echo "No prebuilt UpdateBar archive found for ${PLATFORM}/${ARCH} in $RELEASE_URL" >&2
  echo "Available updatebar assets in ${RELEASE_PATH} are:" >&2
  awk -F'"' '$2=="browser_download_url" && $4 ~ "/updatebar-[0-9][^\\\"]*\\.tar\\.gz$" { print $4 }' \
    "$RELEASE_JSON" >&2
  echo "No matching prebuilt asset is published for this platform. Build from source instead:" >&2
  echo "  swift build -c release --product updatebar" >&2
  exit 1
fi

ARCHIVE_PATH="${TMP_DIR}/${ARCHIVE_NAME}"

if ! curl -fsSL -o "$ARCHIVE_PATH" "$ASSET_URL"; then
  echo "Failed to download release archive: $ASSET_URL" >&2
  exit 1
fi
if ! curl -fsSL -o "${ARCHIVE_PATH}.sha256" "$ASSET_SHA_URL"; then
  echo "Failed to download release checksum: $ASSET_SHA_URL" >&2
  exit 1
fi

EXPECTED_SHA="$(awk 'NF > 0 { print $1; exit }' "${ARCHIVE_PATH}.sha256")"
if [[ -z "$EXPECTED_SHA" ]]; then
  echo "Failed to parse SHA from ${ARCHIVE_PATH}.sha256" >&2
  exit 1
fi
if [[ ! "$EXPECTED_SHA" =~ ^[0-9a-f]{64}$ ]]; then
  echo "release checksum file did not contain a 64-character lowercase hex SHA: ${ARCHIVE_PATH}.sha256" >&2
  exit 1
fi

if command -v shasum >/dev/null 2>&1; then
  ACTUAL_SHA="$(shasum -a 256 "$ARCHIVE_PATH" | awk '{print $1}')"
elif command -v sha256sum >/dev/null 2>&1; then
  ACTUAL_SHA="$(sha256sum "$ARCHIVE_PATH" | awk '{print $1}')"
else
  echo "shasum or sha256sum is required to verify release archive checksums" >&2
  exit 1
fi

if [[ "$ACTUAL_SHA" != "$EXPECTED_SHA" ]]; then
  echo "SHA mismatch for ${ARCHIVE_NAME}" >&2
  echo "  expected: $EXPECTED_SHA" >&2
  echo "  actual:   $ACTUAL_SHA" >&2
  exit 1
fi

if ! cmp -s <(printf '%s  %s\n' "$ACTUAL_SHA" "$ARCHIVE_NAME") "${ARCHIVE_PATH}.sha256"; then
  echo 'Release checksum does not identify the requested archive' >&2
  exit 1
fi

# v0.6.37 predates signatures; its two independently verified hashes are pinned.
case "$ARCHIVE_NAME" in
  updatebar-0.6.37-macos-arm64.tar.gz) legacy_sha=8792c2a2fa40ca655d37f573ae54a6bbeb40c01753e2c63b163d456fb3d98052 ;;
  updatebar-0.6.37-linux-x86_64.tar.gz) legacy_sha=c21fffbfc56fe5355d6c31c1d822a0a01b719af40db27697117c99151e435721 ;;
  *) legacy_sha='' ;;
esac
if [[ -n "$legacy_sha" ]]; then
  if [[ "$ACTUAL_SHA" != "$legacy_sha" ]]; then
    echo 'Archive does not match the pinned v0.6.37 release' >&2
    exit 1
  fi
else
  if ! curl -fsSL -o "${ARCHIVE_PATH}.sha256.sig" "${ASSET_SHA_URL}.sig"; then
    echo "No release signature is available for $ARCHIVE_NAME. Build older unsigned versions from source." >&2
    exit 1
  fi
  if ! openssl dgst -sha256 -verify <(print_checksum_key) -signature "${ARCHIVE_PATH}.sha256.sig" "${ARCHIVE_PATH}.sha256" >/dev/null; then
    echo "Invalid release signature for $ARCHIVE_NAME" >&2
    exit 1
  fi
fi

if ! tar -xzf "$ARCHIVE_PATH" -C "$TMP_DIR"; then
  echo "Failed to extract release archive: $ARCHIVE_NAME" >&2
  exit 1
fi
if [[ ! -x "${TMP_DIR}/updatebar" ]]; then
  echo "release archive did not contain executable updatebar: ${ARCHIVE_NAME}" >&2
  exit 1
fi

mkdir -p "$PREFIX"
install -m 755 "${TMP_DIR}/updatebar" "${PREFIX}/updatebar"

printf '%s\n' \
  "Installed updatebar to ${PREFIX}/updatebar" \
  "Make sure this directory is on your PATH:" \
  "  export PATH=\"${PREFIX}:\$PATH\""

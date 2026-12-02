#!/usr/bin/env bash
set -euo pipefail
set +x

TARGET_ENV="release"
ENV_FILE="${UPDATEBAR_RELEASE_ENV_FILE:-.env.release.local}"
EXPECTED_REPO="sonim1/UpdateBar"

REQUIRED_VARS=(
  "DEVELOPER_ID_APPLICATION"
  "SPARKLE_PUBLIC_ED_KEY"
  "CLOUDFLARE_ACCOUNT_ID"
)
REQUIRED_SECRETS=(
  "APPLE_CERTIFICATE_P12_BASE64"
  "APPLE_CERTIFICATE_PASSWORD"
  "APPLE_NOTARY_KEY_P8_BASE64"
  "APPLE_NOTARY_KEY_ID"
  "APPLE_NOTARY_ISSUER_ID"
  "R2_ACCESS_KEY_ID"
  "R2_SECRET_ACCESS_KEY"
  "SPARKLE_PRIVATE_ED_KEY"
)

usage() {
  cat <<'USAGE'
Usage:
  Scripts/setup-release-secrets.sh

Reads the Apple, Sparkle and R2 credentials listed below from the environment, falling back to
.env.release.local (override with UPDATEBAR_RELEASE_ENV_FILE). Exported values
always win over the file, and the file is never committed.

Release environment credentials (protected `release` environment):
Release environment variables (public, readable in logs):
  DEVELOPER_ID_APPLICATION SPARKLE_PUBLIC_ED_KEY CLOUDFLARE_ACCOUNT_ID

Release environment secrets (masked):
  APPLE_CERTIFICATE_P12_BASE64 APPLE_CERTIFICATE_PASSWORD
  APPLE_NOTARY_KEY_P8_BASE64 APPLE_NOTARY_KEY_ID APPLE_NOTARY_ISSUER_ID
  R2_ACCESS_KEY_ID R2_SECRET_ACCESS_KEY SPARKLE_PRIVATE_ED_KEY

Provision the independent CLI checksum signing key and Homebrew App credentials
separately as described in docs/release.md.

Release environment credentials are written under the same names, overwriting
anything already stored there. Nothing is uploaded unless every value is
present and well-formed.
USAGE
}

fail() {
  echo "$1" >&2
  exit 1
}

detect_repo() {
  if [[ -n "${GITHUB_REPOSITORY:-}" ]]; then
    printf '%s' "$GITHUB_REPOSITORY"
    return 0
  fi

  local url=""
  url="$(git remote get-url origin 2>/dev/null || true)"
  [[ -n "$url" ]] || return 0

  url="${url%.git}"
  url="${url#https://github.com/}"
  url="${url#ssh://git@github.com/}"
  url="${url#git@github.com:}"
  printf '%s' "$url"
}

# Populates unset variables from a KEY=VALUE file. Existing exports win so the
# file never silently overrides a deliberate one-off override. Single- and
# double-quoted values may span physical lines; quote delimiters are removed
# without evaluating the content.
load_env_file() {
  local file="$1"
  [[ -f "$file" ]] || return 0

  local line key value quote continuation closed
  while IFS= read -r line || [[ -n "$line" ]]; do
    line="${line%$'\r'}"
    [[ "$line" =~ ^[[:space:]]*(#|$) ]] && continue
    [[ "$line" == *=* ]] || continue

    key="${line%%=*}"
    value="${line#*=}"
    key="${key#"${key%%[![:space:]]*}"}"
    key="${key%"${key##*[![:space:]]}"}"
    [[ "$key" =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]] || continue

    if [[ "$value" == \"* || "$value" == \'* ]]; then
      quote="${value:0:1}"
      if [[ "${#value}" -ge 2 && "${value: -1}" == "$quote" ]]; then
        value="${value:1:${#value}-2}"
      else
        value="${value:1}"
        closed=0
        while IFS= read -r continuation; do
          continuation="${continuation%$'\r'}"
          if [[ "$continuation" == *"$quote" ]]; then
            value+=$'\n'
            value+="${continuation%"$quote"}"
            closed=1
            break
          fi
          value+=$'\n'
          value+="$continuation"
        done
        [[ "$closed" -eq 1 ]] || fail "unterminated quoted value: $key"
      fi
    fi

    [[ "${!key+x}" == x ]] && continue

    printf -v "$key" '%s' "$value"
    export "${key?}"
  done < "$file"
}

trim_whitespace() {
  local value="$1"
  value="${value#"${value%%[![:space:]]*}"}"
  value="${value%"${value##*[![:space:]]}"}"
  printf '%s' "$value"
}

# Rejects the exact malformation that failed the v0.6.3 release: a public key
# that is empty or carries stray whitespace fails app-dmg-smoke-test.sh only
# after signing and notarization have already burned ~40 minutes.
validate_sparkle_public_key() {
  local value="$1"
  if [[ ! "$value" =~ ^[A-Za-z0-9+/]{43}=$ ]]; then
    fail "SPARKLE_PUBLIC_ED_KEY must be canonical Base64 encoding of exactly 32 bytes"
  fi
}

set_repo_variable() {
  local name="$1" value="$2"
  if ! printf '%s' "$value" | gh variable set "$name" \
    --env "$TARGET_ENV" \
    --repo "$REPO" \
    >/dev/null; then
    fail "failed to set variable: $name"
  fi
}

set_repo_secret() {
  local name="$1" value="$2"
  if ! printf '%s' "$value" | gh secret set "$name" \
    --env "$TARGET_ENV" \
    --repo "$REPO" \
    >/dev/null; then
    fail "failed to set secret: $name"
  fi
}

main() {
  if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
    usage
    exit 0
  fi

  command -v gh >/dev/null 2>&1 || fail "required command missing: gh"

  REPO="$(detect_repo)"
  [[ "$REPO" == "$EXPECTED_REPO" ]] || fail "repository must be exactly $EXPECTED_REPO"

  load_env_file "$ENV_FILE"

  # Trim only public variables; secrets are whitespace-significant and must be
  # uploaded byte for byte.
  local name value
  for name in "${REQUIRED_VARS[@]}"; do
    value="$(trim_whitespace "${!name:-}")"
    printf -v "$name" '%s' "$value"
  done

  local missing=()
  for name in \
    "${REQUIRED_VARS[@]}" \
    "${REQUIRED_SECRETS[@]}"; do
    [[ -n "${!name:-}" ]] || missing+=("$name")
  done
  if [[ "${#missing[@]}" -gt 0 ]]; then
    fail "missing values: ${missing[*]} (export them or fill in $ENV_FILE)"
  fi

  validate_sparkle_public_key "$SPARKLE_PUBLIC_ED_KEY"

  for name in "${REQUIRED_VARS[@]}"; do
    set_repo_variable "$name" "${!name}"
    echo "set variable: $name"
  done

  for name in "${REQUIRED_SECRETS[@]}"; do
    set_repo_secret "$name" "${!name}"
    echo "set secret: $name"
  done

  echo "release credentials for env '$TARGET_ENV' updated in $REPO"
}

main "$@"

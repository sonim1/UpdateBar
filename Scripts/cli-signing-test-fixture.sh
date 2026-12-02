#!/usr/bin/env bash
set -euo pipefail
umask 077

# Build an isolated copy of the standalone installer with a disposable trust anchor.
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
dir="${1:?expected a test fixture directory}"
openssl genrsa -out "$dir/fixture-private.pem" 2048 >/dev/null 2>&1
openssl pkey -in "$dir/fixture-private.pem" -pubout -out "$dir/fixture-public.pem"
ruby -e '
  template, public_key, output = ARGV
  installer = File.read(template)
  block = /-----BEGIN PUBLIC KEY-----.*?-----END PUBLIC KEY-----/m
  abort "Expected exactly one installer trust anchor" unless installer.scan(block).size == 1
  File.write(output, installer.sub(block, File.read(public_key).strip))
' "$root/Scripts/install-release.sh" "$dir/fixture-public.pem" "$dir/install-release.sh"

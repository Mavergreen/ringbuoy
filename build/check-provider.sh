#!/bin/sh
# platform: host-agnostic
# spec: docs/HOW-IT-WORKS.md "Building" -- verify the staged installer again before use.
provider_error() { echo "Recaulk: $*" >&2; exit 1; }
read_provider_pin() {
  [ "$(awk 'END {print NR}' "$1")" = 1 ] || provider_error 'expected one pin'
  read -r version digest extra < "$1" || provider_error 'incomplete pin'
  [ -z "$extra" ] && [ "${#digest}" = 64 ] || provider_error 'invalid pin'
  case "$digest" in *[!0123456789abcdef]*) provider_error 'invalid checksum' ;; esac
  printf '%s\n' "$version" | grep -Eq '^20[0-9]{2}[01][0-9][0-3][0-9]\.[1-9][0-9]?$' || provider_error 'invalid version'
}
check_provider() {
  read_provider_pin "$1"
  if command -v sha256sum >/dev/null 2>&1; then actual="$(sha256sum < "$2")"; else actual="$(shasum -a 256 < "$2")"; fi
  [ "${actual%% *}" = "$digest" ] || { echo "Recaulk installer digest mismatch" >&2; exit 1; }
}

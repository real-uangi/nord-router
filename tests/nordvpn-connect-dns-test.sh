#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
source "${SCRIPT_DIR}/../s6-rc.d/nordvpn-connect/connect.sh"

nordvpn() {
  printf 'mock-nordvpn:%s\n' "$*"
}

assert_call() {
  local output="$1"
  local expected="$2"

  [[ "$output" == *"mock-nordvpn:${expected}"* ]] || {
    printf 'expected nordvpn call %q, got output %q\n' "$expected" "$output" >&2
    exit 1
  }
}

expect_valid_dns() {
  local value="$1"
  local expected="$2"
  local output

  NORDVPN_DNS="$value"
  output="$(configure_custom_dns)"
  assert_call "$output" "$expected"
}

expect_invalid_dns() {
  local value="$1"

  if (NORDVPN_DNS="$value"; configure_custom_dns >/dev/null 2>&1); then
    printf 'invalid DNS value unexpectedly succeeded: %q\n' "$value" >&2
    exit 1
  fi
}

expect_valid_dns '1.1.1.1 8.8.8.8' 'set dns 1.1.1.1 8.8.8.8'
expect_valid_dns '1.1.1.1' 'set dns 1.1.1.1'
expect_valid_dns '' 'set dns off'
expect_valid_dns $' \t ' 'set dns off'
expect_invalid_dns '1.1.1.1 8.8.8.8 9.9.9.9'
expect_invalid_dns '1.1.1.256'
expect_invalid_dns 'dns.google'

printf 'nordvpn DNS configuration tests passed\n'

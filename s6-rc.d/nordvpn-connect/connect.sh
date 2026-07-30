#!/usr/bin/env bash
set -euo pipefail

readonly DEFAULT_LOCAL_NETS='10.0.0.0/8,172.16.0.0/12,192.168.0.0/16'
readonly NORDVPN_SOCKET='/run/nordvpn/nordvpnd.sock'
readonly NORDLYNX_INTERFACE='nordlynx'
readonly PROXY_PORT='1080'
readonly DAEMON_WAIT_SECONDS='60'
readonly CONNECTION_WAIT_SECONDS='120'

log() {
  printf '[nordvpn-connect] %s\n' "$*"
}

fail() {
  printf '[nordvpn-connect] ERROR: %s\n' "$*" >&2
  exit 1
}

trim_spaces() {
  local value="$1"
  value="${value#"${value%%[![:space:]]*}"}"
  value="${value%"${value##*[![:space:]]}"}"
  printf '%s' "$value"
}

run_idempotent_setting() {
  local output
  local status

  status=0
  output="$("$@" 2>&1)" || status=$?
  if (( status == 0 )); then
    if [[ -n "$output" ]]; then
      printf '%s\n' "$output"
    fi
    return 0
  fi

  if grep -qi 'already set' <<< "$output"; then
    log "$output"
    return 0
  fi

  if [[ -n "$output" ]]; then
    printf '%s\n' "$output" >&2
  fi
  return "$status"
}

wait_for_daemon() {
  local attempt

  for ((attempt = 1; attempt <= DAEMON_WAIT_SECONDS; attempt++)); do
    if [[ -S "$NORDVPN_SOCKET" ]] && nordvpn status >/dev/null 2>&1; then
      log "NordVPN daemon is ready"
      return 0
    fi
    sleep 1
  done

  fail "NordVPN daemon did not become ready within ${DAEMON_WAIT_SECONDS}s"
}

is_connected() {
  nordvpn status 2>/dev/null | grep -q '^Status: Connected$'
}

has_active_connection() {
  nordvpn status 2>/dev/null | grep -Eq '^Status: (Connected|Connecting)$'
}

login_with_token() {
  local token_value="$1"
  local output
  local status

  status=0
  output="$(nordvpn login --token "$token_value" 2>&1)" || status=$?
  if (( status == 0 )); then
    log "NordVPN token login succeeded"
    return 0
  fi

  if grep -qi 'already logged in' <<< "$output"; then
    log "NordVPN is already logged in"
    return 0
  fi

  printf '[nordvpn-connect] ERROR: NordVPN token login failed (exit %d)\n' "$status" >&2
  return "$status"
}

read_token_file() {
  local token_file="$1"
  local token_value=''

  [[ -f "$token_file" ]] || fail "NordVPN token file not found: ${token_file}"
  [[ -r "$token_file" ]] || fail "NordVPN token file is not readable: ${token_file}"

  IFS= read -r token_value < "$token_file" || [[ -n "$token_value" ]]
  token_value="${token_value%$'\r'}"
  [[ -n "$token_value" ]] || fail "NordVPN token file is empty: ${token_file}"

  printf '%s' "$token_value"
}

resolve_token() {
  if [[ -n "${NORDVPN_TOKEN_FILE:-}" ]]; then
    read_token_file "$NORDVPN_TOKEN_FILE"
  elif [[ -f /run/secrets/nordvpn_token ]]; then
    read_token_file /run/secrets/nordvpn_token
  elif [[ -n "${NORDVPN_TOKEN:-}" ]]; then
    printf '%s' "$NORDVPN_TOKEN"
  else
    fail "NordVPN is not logged in and no token was provided. Set NORDVPN_TOKEN_FILE, mount /run/secrets/nordvpn_token, or set NORDVPN_TOKEN."
  fi
}

configure_allowlist() {
  local effective_local_nets="${LOCAL_NETS:-}"
  local raw_net
  local net
  local -a nets=()

  if [[ -z "${effective_local_nets//[[:space:]]/}" ]]; then
    effective_local_nets="$DEFAULT_LOCAL_NETS"
    log "LOCAL_NETS is empty; using default: ${effective_local_nets}"
  else
    log "LOCAL_NETS: ${effective_local_nets}"
  fi

  nordvpn allowlist remove all
  nordvpn allowlist add port "$PROXY_PORT" protocol TCP

  IFS=',' read -r -a nets <<< "$effective_local_nets"
  for raw_net in "${nets[@]}"; do
    net="$(trim_spaces "$raw_net")"
    [[ -n "$net" ]] || continue
    log "allowlisting subnet ${net}"
    nordvpn allowlist add subnet "$net"
  done
}

parse_connect_args() {
  local connect_value="${NORDVPN_CONNECT:-}"
  CONNECT_ARGS=()

  if [[ -n "${connect_value//[[:space:]]/}" ]]; then
    read -r -a CONNECT_ARGS <<< "$connect_value"
  fi

  if (( ${#CONNECT_ARGS[@]} > 2 )); then
    fail "NORDVPN_CONNECT accepts at most two whitespace-separated location arguments"
  fi

  local arg
  for arg in "${CONNECT_ARGS[@]}"; do
    if [[ "$arg" == -* ]]; then
      fail "NORDVPN_CONNECT only accepts location arguments, not command options"
    fi
  done
}

is_ipv4_address() {
  local address="$1"
  local octet
  local -a octets=()
  local IFS='.'

  read -r -a octets <<< "$address"
  (( ${#octets[@]} == 4 )) || return 1

  for octet in "${octets[@]}"; do
    [[ "$octet" =~ ^[0-9]{1,3}$ ]] || return 1
    (( 10#$octet <= 255 )) || return 1
  done
}

configure_custom_dns() {
  local dns_value="${NORDVPN_DNS:-}"
  local address
  local IFS=$' \t\n'

  DNS_ARGS=()
  if [[ -z "${dns_value//[[:space:]]/}" ]]; then
    log "NORDVPN_DNS is empty; disabling NordVPN custom DNS"
    run_idempotent_setting nordvpn set dns off
    return 0
  fi

  [[ "$dns_value" != *$'\n'* && "$dns_value" != *$'\r'* ]] \
    || fail "NORDVPN_DNS must contain one or two whitespace-separated IPv4 addresses"
  read -r -a DNS_ARGS <<< "$dns_value"

  if (( ${#DNS_ARGS[@]} == 0 || ${#DNS_ARGS[@]} > 2 )); then
    fail "NORDVPN_DNS accepts one or two whitespace-separated IPv4 addresses"
  fi

  for address in "${DNS_ARGS[@]}"; do
    is_ipv4_address "$address" \
      || fail "NORDVPN_DNS contains an invalid IPv4 address"
  done

  log "configuring NordVPN custom DNS"
  run_idempotent_setting nordvpn set dns "${DNS_ARGS[@]}"
}

wait_for_connection() {
  local attempt

  for ((attempt = 1; attempt <= CONNECTION_WAIT_SECONDS; attempt++)); do
    if is_connected && ip link show "$NORDLYNX_INTERFACE" >/dev/null 2>&1; then
      log "NordLynx is connected and ${NORDLYNX_INTERFACE} is ready"
      nordvpn status
      return 0
    fi
    sleep 1
  done

  nordvpn status >&2 || true
  fail "NordLynx did not become ready within ${CONNECTION_WAIT_SECONDS}s"
}

cleanup_failed_startup() {
  local status=$?

  trap - EXIT
  if (( status != 0 )); then
    log "startup failed; releasing any NordVPN connection"
    /etc/s6-overlay/s6-rc.d/nordvpn-connect/disconnect.sh || true
  fi
  exit "$status"
}

main() {
  local token=''

  wait_for_daemon

  # This also records the required consent choice, keeping token login fully
  # non-interactive on a fresh container.
  run_idempotent_setting nordvpn set analytics off

  if nordvpn account >/dev/null 2>&1; then
    log "reusing existing NordVPN login"
  else
    token="$(resolve_token)"
    # The token must be passed as a CLI argument for headless login. Remove the
    # environment-variable copy first so child processes do not inherit an
    # additional copy of it.
    unset NORDVPN_TOKEN
    log "logging in with the configured token"
    login_with_token "$token"
    token=''
  fi

  parse_connect_args

  run_idempotent_setting nordvpn set technology nordlynx
  configure_custom_dns
  run_idempotent_setting nordvpn set lan-discovery disabled
  configure_allowlist
  run_idempotent_setting nordvpn set killswitch enabled

  if (( ${#CONNECT_ARGS[@]} == 0 )); then
    run_idempotent_setting nordvpn set autoconnect enabled
  else
    run_idempotent_setting nordvpn set autoconnect enabled "${CONNECT_ARGS[@]}"
  fi

  if has_active_connection; then
    log "stopping the existing VPN connection before applying the requested target"
    nordvpn disconnect
  fi

  if (( ${#CONNECT_ARGS[@]} == 0 )); then
    log "connecting to the recommended NordVPN server"
    nordvpn connect
  else
    log "connecting to NordVPN target: ${CONNECT_ARGS[*]}"
    nordvpn connect "${CONNECT_ARGS[@]}"
  fi

  wait_for_connection
}

declare -a CONNECT_ARGS=()
declare -a DNS_ARGS=()

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  trap cleanup_failed_startup EXIT
  main "$@"
  trap - EXIT
fi

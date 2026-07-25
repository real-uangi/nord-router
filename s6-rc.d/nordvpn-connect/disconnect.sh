#!/usr/bin/env bash
set -uo pipefail

readonly NORDVPN_SOCKET='/run/nordvpn/nordvpnd.sock'

log() {
  printf '[nordvpn-disconnect] %s\n' "$*"
}

if [[ ! -S "$NORDVPN_SOCKET" ]]; then
  log "NordVPN daemon socket is unavailable; nothing to disconnect"
  exit 0
fi

# Prevent the daemon from racing the shutdown by reconnecting immediately.
if nordvpn set autoconnect disabled >/dev/null 2>&1; then
  log "auto-connect disabled for shutdown"
else
  log "WARNING: unable to disable auto-connect; continuing with disconnect"
fi

if nordvpn disconnect >/dev/null 2>&1; then
  log "VPN connection disconnected"
else
  log "WARNING: NordVPN disconnect failed; continuing container shutdown"
fi

# Cleanup is best-effort; a CLI failure must not fail the remainder of shutdown.
exit 0

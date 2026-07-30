#!/usr/bin/env bash
set -euo pipefail

readonly CONFIG_TEMPLATE='/etc/danted.conf.template'
readonly RUNTIME_CONFIG='/run/danted.conf'

case "${DANTE_LOG_MODE:-errors}" in
  errors)
    readonly DANTE_LOG_EVENTS='error'
    ;;
  connections)
    readonly DANTE_LOG_EVENTS='connect disconnect error'
    ;;
  *)
    printf '[danted] ERROR: DANTE_LOG_MODE must be "errors" or "connections"\n' >&2
    exit 1
    ;;
esac

sed "s/__DANTE_LOG_EVENTS__/${DANTE_LOG_EVENTS}/g" \
  "$CONFIG_TEMPLATE" > "$RUNTIME_CONFIG"

exec /usr/sbin/danted -f "$RUNTIME_CONFIG"

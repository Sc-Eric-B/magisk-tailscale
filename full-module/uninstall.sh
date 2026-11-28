#!/system/bin/sh
MOD=${0%/*}
nsenter -t 1 -m -- /system/bin/sh "$MOD/manager.sh" stop
# Never delete /data/adb/tailscale: it contains private login state.
# Legacy general boot entry and companion remain disabled; no automatic rollback.

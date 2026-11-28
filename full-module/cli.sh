#!/system/bin/sh
MOD=${0%/*}
exec "$MOD/bin/tailscale" --socket=/data/adb/tailscale/tailscaled.sock "$@"

#!/system/bin/sh
MOD=${0%/*}
nsenter -t 1 -m -- /system/bin/sh "$MOD/manager.sh" status
if [ ! -s /data/adb/tailscale/tailscaled.state ]; then
  echo 'First install: reboot, then run in a root terminal:'
  echo "sh $MOD/cli.sh up --accept-dns=false"
fi

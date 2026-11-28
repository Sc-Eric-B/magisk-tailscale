#!/system/bin/sh
MOD=${0%/*}
while [ "$(getprop sys.boot_completed)" != 1 ]; do sleep 2; done
sleep 5
exec nsenter -t 1 -m -- /system/bin/sh "$MOD/manager.sh" run

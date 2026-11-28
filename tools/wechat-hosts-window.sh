#!/system/bin/sh
# Temporary isolation for the inspected bridge. Restores its worker on exit.
umask 077
ADDON=/data/adb/modules/tailscale-hosts
DATA=/data/adb/tailscale-hosts
OLD=/data/adb/modules/magisk-tailscaled
[ "$(id -u)" = 0 ] || { echo 'Root required'; exit 1; }
if [ "$(readlink /proc/self/ns/mnt)" != "$(readlink /proc/1/ns/mnt)" ]; then
  exec nsenter -t 1 -m -- /system/bin/sh "$0"
fi
grep -q '^version=v0.2.0$' "$ADDON/module.prop" || { echo 'Unexpected bridge version'; exit 1; }
for path in "$ADDON/disable" "$ADDON/remove" "$OLD/disable" "$OLD/remove"; do
  [ ! -e "$path" ] || { echo 'Modules must already be enabled; no changes made.'; exit 1; }
done
[ -s "$DATA/run.lock/pid" ] || { echo 'Bridge not running; no changes made.'; exit 1; }
oldpid=$(cat "$DATA/run.lock/pid")
case "$oldpid" in *[!0-9]*|'') exit 1 ;; esac
kill -0 "$oldpid" 2>/dev/null &&
  tr '\000' ' ' < "/proc/$oldpid/cmdline" | grep -Fq "$ADDON/hosts-sync.sh run" || exit 1
restore_worker() {
  trap - EXIT INT TERM HUP
  if [ ! -e "$ADDON/disable" ] && [ ! -e "$ADDON/remove" ] &&
     [ ! -e "$OLD/disable" ] && [ ! -e "$OLD/remove" ]; then
    nohup /system/bin/sh "$ADDON/hosts-sync.sh" run > "$DATA/wechat-restart.log" 2>&1 < /dev/null &
    sleep 3
    echo 'RESTORE requested; bridge uses its normal ownership/lock checks.'
    /system/bin/sh "$ADDON/hosts-sync.sh" status
  else echo 'Modules were disabled during test; worker not restarted.'; fi
}
trap restore_worker EXIT
trap 'exit 0' INT TERM HUP
/system/bin/sh "$ADDON/hosts-sync.sh" stop || exit 1
echo 'TEST WINDOW: hosts worker stopped; tailscaled was NOT stopped.'
echo 'Keep CMFA stopped. Reopen the affected article and test its images now.'
echo 'Automatic bridge restart in 90 seconds. Do not change hosts/modules/settings.'
n=0
while [ "$n" -lt 9 ]; do sleep 10; n=$((n+1)); done

#!/system/bin/sh
umask 077
MOD=${0%/*}
DATA=/data/adb/tailscale-integrated
BASE=/data/adb/tailscale
STATE=$BASE/tailscaled.state
SOCKET=$BASE/tailscaled.sock
. "$MOD/route-guard.sh"
manager_log() {
  [ ! -f "$DATA/manager.log" ] || [ "$(wc -c < "$DATA/manager.log")" -lt 262144 ] ||
    mv "$DATA/manager.log" "$DATA/manager.log.old"
  printf '%s %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$*" >> "$DATA/manager.log"
}
manager_running() {
  [ -s "$DATA/manager.lock/pid" ] || return 1
  mp=$(cat "$DATA/manager.lock/pid")
  case "$mp" in *[!0-9]*|'') return 1 ;; esac
  kill -0 "$mp" 2>/dev/null &&
    tr '\000' ' ' < "/proc/$mp/cmdline" 2>/dev/null | grep -Fq "$MOD/manager.sh run"
}
daemon_alive() {
  [ -n "${DP:-}" ] && kill -0 "$DP" 2>/dev/null &&
    [ "$(readlink /proc/$DP/exe)" = "$MOD/bin/tailscaled" ]
}
foreign_daemon() {
  # Refuse any existing tailscaled rather than signal a process we did not start.
  for proc in /proc/[0-9]*; do
    exe=$(readlink "$proc/exe" 2>/dev/null)
    case "$exe" in */tailscaled|*/tailscaled\ \(deleted\)) return 0 ;; esac
  done
  return 1
}
bounded_cli() {
  "$MOD/cli.sh" "$@" >/dev/null 2>&1 &
  BP=$!; bn=0
  while kill -0 "$BP" 2>/dev/null && [ "$bn" -lt 15 ]; do sleep 1; bn=$((bn+1)); done
  if [ "$bn" -ge 15 ]; then kill "$BP" 2>/dev/null; sleep 1; kill -9 "$BP" 2>/dev/null; fi
  wait "$BP"; br=$?; BP=; return "$br"
}
cleanup() {
  trap - EXIT INT TERM HUP
  [ -z "${BP:-}" ] || { kill "$BP" 2>/dev/null; wait "$BP" 2>/dev/null; }
  /system/bin/sh "$MOD/hosts-sync.sh" stop >> "$DATA/manager.log" 2>&1 || true
  if daemon_alive; then
    kill "$DP" 2>/dev/null
    dn=0
    while daemon_alive && [ "$dn" -lt 10 ]; do sleep 1; dn=$((dn+1)); done
    daemon_alive && kill -9 "$DP" 2>/dev/null
    wait "$DP" 2>/dev/null
  fi
  rm -f "$DATA/daemon.pid" "$DATA/manager.lock/pid"
  route_guard stop
  rmdir "$DATA/manager.lock" 2>/dev/null
  manager_log 'Stopped; login state preserved'
}
[ "$(id -u)" = 0 ] || { echo 'Root required'; exit 1; }
[ "$(readlink /proc/self/ns/mnt)" = "$(readlink /proc/1/ns/mnt)" ] || {
  echo "Use: nsenter -t 1 -m -- sh $MOD/manager.sh COMMAND"; exit 1;
}
mkdir -p "$DATA" "$BASE" || exit 1
# Hosts bind source requires traverse permission; sensitive files retain 0600.
chmod 0755 "$DATA"
chmod 0700 "$BASE"
case "${1:-status}" in
  status)
    if manager_running; then echo "Manager running: $mp"; else echo 'Manager stopped'; fi
    DP=$(cat "$DATA/daemon.pid" 2>/dev/null)
    if daemon_alive; then echo "Daemon running: $DP"; else echo 'Daemon stopped'; fi
    [ ! -s "$STATE" ] || echo 'Login state: present (contents not read)'
    /system/bin/sh "$MOD/hosts-sync.sh" status
    cat "$DATA/route-v4.status" "$DATA/route-v6.status" 2>/dev/null
    tail -n 8 "$DATA/manager.log" 2>/dev/null
    ;;
  stop)
    if manager_running; then
      kill "$mp" || exit 1
      sn=0
      while manager_running && [ "$sn" -lt 50 ]; do sleep 1; sn=$((sn+1)); done
      manager_running && { echo 'Still stopping; inspect manager.log'; exit 1; }
    else
      /system/bin/sh "$MOD/hosts-sync.sh" stop || exit 1
      DP=$(cat "$DATA/daemon.pid" 2>/dev/null)
      if daemon_alive; then echo 'Orphan daemon found; reboot to stop safely'; exit 1; fi
      route_guard stop
    fi
    echo 'Stopped; login retained.'
    ;;
  run)
    [ "$MOD" = /data/adb/modules/magisk-tailscaled ] || exit 1
    if ! mkdir "$DATA/manager.lock" 2>/dev/null; then
      sleep 2
      manager_running && exit 0
      rm -f "$DATA/manager.lock/pid"
      rmdir "$DATA/manager.lock" && mkdir "$DATA/manager.lock" || exit 1
    fi
    printf '%s\n' "$$" > "$DATA/manager.lock/pid"
    trap cleanup EXIT
    trap 'exit 0' INT TERM HUP
    . "$MOD/migrate.sh"
    migrate_bridge || exit 1
    DP=; HP=; configured=0
    while [ ! -e "$MOD/disable" ] && [ ! -e "$MOD/remove" ]; do
      if ! daemon_alive; then
        [ -z "$DP" ] || wait "$DP" 2>/dev/null
        if foreign_daemon; then
          manager_log 'ERROR existing tailscaled found; no second daemon started. Reboot or inspect legacy service.'
          sleep 10; continue
        fi
        [ ! -f "$DATA/daemon.log" ] || mv -f "$DATA/daemon.log" "$DATA/daemon.log.previous"
        # Explicit paths preserve the existing identity; no VPNService/app needed.
        "$MOD/bin/tailscaled" --state="$STATE" --statedir="$BASE" \
          --socket="$SOCKET" --tun=tailscale0 --no-logs-no-support \
          > "$DATA/daemon.log" 2>&1 &
        DP=$!; configured=0
        printf '%s\n' "$DP" > "$DATA/daemon.pid"
        manager_log "Daemon launched: $DP"
      fi
      # Change only accept-dns; keep exit-node, routes and other saved preferences.
      if [ "$configured" = 0 ] && [ -S "$SOCKET" ]; then
        if bounded_cli set --accept-dns=false; then
          configured=1; manager_log 'System DNS takeover disabled; hosts handles node names'
        fi
      fi
      if [ "$configured" = 1 ]; then
        route_guard ensure
        if [ -z "$HP" ] || ! kill -0 "$HP" 2>/dev/null; then
          [ -z "$HP" ] || wait "$HP" 2>/dev/null
          /system/bin/sh "$MOD/hosts-sync.sh" run >> "$DATA/worker-output.log" 2>&1 &
          HP=$!
        fi
      fi
      sleep 5
    done
    ;;
  *) echo 'Commands: run | status | stop'; exit 1 ;;
esac

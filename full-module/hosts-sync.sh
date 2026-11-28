#!/system/bin/sh
# Standalone module name synchronization; daemon lifecycle is in manager.sh.
umask 077
IFS=' 	
'
set -f
MOD=${0%/*}
DATA=/data/adb/tailscale-integrated
OLD=/data/adb/tailscale
OLDMOD=/data/adb/modules/magisk-tailscaled
SETTINGS=$OLD/settings.sh
HOSTS=/system/etc/hosts
CLI=$MOD/cli.sh
JQ=$MOD/bin/jq

log() {
  [ ! -f "$DATA/service.log" ] || [ "$(wc -c < "$DATA/service.log")" -lt 262144 ] ||
    mv "$DATA/service.log" "$DATA/service.log.old"
  printf '%s %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$*" >> "$DATA/service.log"
}
mount_rows() {
  awk '$5 == "/system/etc/hosts" || $5 == "/etc/hosts" {print}' /proc/self/mountinfo
}
same_namespace() {
  [ "$(readlink /proc/self/ns/mnt)" = "$(readlink /proc/1/ns/mnt)" ]
}
owns_mount() {
  [ -f "$DATA/mount.rows" ] && [ -f "$DATA/mount.file" ] || return 1
  [ "$(mount_rows)" = "$(cat "$DATA/mount.rows")" ] || return 1
  file=$(cat "$DATA/mount.file")
  case "$file" in "$DATA"/hosts.*) ;; *) return 1 ;; esac
  [ "$(stat -c '%d:%i' "$HOSTS")" = "$(stat -c '%d:%i' "$file")" ]
}
detach_hosts() {
  [ -f "$DATA/mount.file" ] || return 0
  if ! owns_mount; then log 'ERROR hosts mount changed; refusing unrelated unmount'; return 1; fi
  umount "$HOSTS" || { log 'ERROR hosts unmount failed'; return 1; }
  rm -f "$DATA/mount.file" "$DATA/mount.rows"
  log 'Hosts mount removed'
}
jq_selftest() {
  [ -x "$JQ" ] || { log 'ERROR bundled jq is not executable'; return 1; }
  [ "$("$JQ" -n -r '123' 2>/dev/null)" = 123 ] &&
  [ "$(printf '{"probe":123}\n' | "$JQ" -e -c '.probe' 2>/dev/null)" = 123 ] || {
    log 'ERROR bundled jq produced incorrect or empty self-test output'; return 1;
  }
}
fetch_snapshot() {
  # A zero exit code alone is insufficient: installed mdns15 jq returned
  # success with no output even for --version and a constant expression.
  if ! jq_selftest; then
    : > "$DATA/jq.error"
    : > "$DATA/cli.error"
    return 1
  fi
  # No timeout wrapper or FIFO. The bounded CLI writes public status metadata
  # to a root-only temporary file; never read the daemon's login state file.
  rm -f "$DATA/status.raw"
  : > "$DATA/snapshot.new"
  : > "$DATA/jq.error"
  "$CLI" status --json > "$DATA/status.raw" 2> "$DATA/cli.error" &
  CP=$!
  n=0
  while kill -0 "$CP" 2>/dev/null && [ "$n" -lt 15 ]; do
    sleep 1; n=$((n+1))
  done
  if [ "$n" -ge 15 ]; then
    kill "$CP" 2>/dev/null || true
    sleep 1
    kill -9 "$CP" 2>/dev/null || true
  fi
  wait "$CP"; cr=$?
  CP=
  jr=4
  if [ "$cr" = 0 ] && [ -s "$DATA/status.raw" ]; then
    "$JQ" -e -c -f "$MOD/snapshot.jq" "$DATA/status.raw" \
      > "$DATA/snapshot.new" 2> "$DATA/jq.error"
    jr=$?
  fi
  rm -f "$DATA/status.raw"
  if [ "$cr" != 0 ] || [ "$jr" != 0 ] || [ ! -s "$DATA/snapshot.new" ]; then
    log "Snapshot unavailable: CLI=$cr jq=$jr bytes=$(wc -c < "$DATA/snapshot.new") (keeping previous hosts)"
    return 1
  fi
  return 0
}

publish() {
  # Read base hosts only when it is not our own mount. Existing names win.
  if [ ! -f "$DATA/mount.file" ]; then
    cp "$HOSTS" "$DATA/hosts.base" || return 1
  elif ! owns_mount; then
    log 'ERROR hosts ownership changed; synchronization suspended'; return 1
  fi
  "$JQ" -r -f "$MOD/entries.jq" "$DATA/snapshot.new" > "$DATA/entries.new" || return 1
  [ -s "$DATA/entries.new" ] || return 1
  awk -f "$MOD/merge-hosts.awk" "$DATA/hosts.base" "$DATA/entries.new" > "$DATA/entries.merged" || return 1
  [ -s "$DATA/entries.merged" ] || { log 'ERROR all node names conflict with existing hosts'; return 1; }
  candidate=$DATA/hosts.a
  current=$(cat "$DATA/mount.file" 2>/dev/null)
  [ "$current" != "$candidate" ] || candidate=$DATA/hosts.b
  cat "$DATA/hosts.base" > "$candidate" || return 1
  printf '\n# BEGIN tailscale-hosts managed nodes\n' >> "$candidate"
  cat "$DATA/entries.merged" >> "$candidate"
  printf '# END tailscale-hosts managed nodes\n' >> "$candidate"
  chmod 0644 "$candidate" || return 1
  context=$(ls -Z "$HOSTS" | awk '{print $1}')
  case "$context" in u:object_r:*) ;; *) return 1 ;; esac
  chcon "$context" "$candidate" || return 1
  if [ -n "$current" ] && cmp -s "$candidate" "$current"; then return 0; fi
  # One mount only, no stacking on each sync. A brief base-hosts gap exists
  # while replacing a changed snapshot; restore the previous file on failure.
  [ -z "$current" ] || detach_hosts || return 1
  if ! mount -o bind "$candidate" "$HOSTS"; then
    log 'ERROR new mount failed'
    if [ -n "$current" ] && mount -o bind "$current" "$HOSTS"; then
      printf '%s\n' "$current" > "$DATA/mount.file"
      mount_rows > "$DATA/mount.rows"
      log 'Previous hosts mount restored'
    fi
    return 1
  fi
  printf '%s\n' "$candidate" > "$DATA/mount.file"
  mount_rows > "$DATA/mount.rows"
  log "Hosts published: $(wc -l < "$DATA/entries.merged") address rows"
}

running() {
  [ -s "$DATA/run.lock/pid" ] || return 1
  pid=$(cat "$DATA/run.lock/pid")
  case "$pid" in *[!0-9]*|'') return 1 ;; esac
  kill -0 "$pid" 2>/dev/null &&
    tr '\000' ' ' < "/proc/$pid/cmdline" 2>/dev/null | grep -Fq "$MOD/hosts-sync.sh run"
}
finish() {
  trap - EXIT INT TERM HUP
  [ -z "${CP:-}" ] || { kill "$CP" 2>/dev/null; wait "$CP" 2>/dev/null; }
  if [ "${cmfa_inflight:-0}" = 1 ]; then
    rmdir "$DATA/cmfa/lock" 2>/dev/null || true
    cmfa_inflight=0
  fi
  if command -v cmfa_sync >/dev/null 2>&1 && [ -f "$DATA/cmfa/state.json" ]; then
    cmfa_sync restore || log 'CMFA cleanup deferred; see cmfa/status (system hosts cleanup continues)'
  fi
  detach_hosts
  rm -f "$DATA/status.raw" "$DATA/run.lock/pid"
  rmdir "$DATA/run.lock" 2>/dev/null
  log 'Hosts worker stopped; login untouched'
}

[ "$(id -u)" = 0 ] || { echo 'Root required'; exit 1; }
[ ! -f "$MOD/cmfa-sync.sh" ] || . "$MOD/cmfa-sync.sh"
if [ "${1:-}" = check ]; then
  # Independent diagnostics; never touch a running worker's temporary files.
  DATA=$(mktemp -d /data/local/tmp/tailscale-hosts-check.XXXXXX) || exit 1
  echo "Diagnostic directory: $DATA"
  if fetch_snapshot; then
    printf 'LIVE SNAPSHOT OK; nodes: '
    "$JQ" '.nodes | length' "$DATA/snapshot.new"
    "$JQ" -r -f "$MOD/entries.jq" "$DATA/snapshot.new" | head -n 6
    exit 0
  fi
  echo 'LIVE SNAPSHOT FAILED (no hosts/settings changes)'
  cat "$DATA/service.log" "$DATA/jq.error" "$DATA/cli.error" 2>/dev/null
  exit 1
fi
same_namespace || { echo 'Run with: nsenter -t 1 -m -- sh /path/to/hosts-sync.sh COMMAND'; exit 1; }
mkdir -p "$DATA" || exit 1
chmod 0755 "$DATA"
case "${1:-status}" in
  cmfa-check)
    if cmfa_prepare; then
      cmfa_hosts=$("$JQ" '.hosts // {} | length' "$CMFA_FILE") || exit 1
      cmfa_use=$("$JQ" -r 'if (.dns // {} | has("use-hosts")) then .dns["use-hosts"] else "default" end' "$CMFA_FILE") || exit 1
      echo "CMFA_READY version=$cmfa_version existing_hosts=$cmfa_hosts use_hosts=$cmfa_use"
    else cat "$CMFA_DIR/status"; exit 1; fi
    ;;
  cmfa-restore)
    # Serialize against the worker: stop the bridge to perform full restoration.
    if running; then echo 'Use stop to restore while the worker is active'; exit 1; fi
    rmdir "$CMFA_DIR/lock" 2>/dev/null || true
    cmfa_sync restore
    ;;
  status)
    if running; then echo "Worker running: $pid"; else echo 'Worker stopped'; fi
    if owns_mount; then echo 'Hosts: active'; else echo 'Hosts: inactive or ownership changed'; fi
    [ ! -f "$DATA/last-success" ] || { printf 'Last live sync: '; cat "$DATA/last-success"; }
    [ ! -f "$DATA/cmfa/status" ] || { printf 'CMFA: '; cat "$DATA/cmfa/status"; }
    tail -n 12 "$DATA/service.log" 2>/dev/null
    ;;
  stop)
    if [ -f "$DATA/mount.file" ] &&
       [ "$(cat "$DATA/boot-id" 2>/dev/null)" != "$(cat /proc/sys/kernel/random/boot_id)" ]; then
      rm -f "$DATA/mount.file" "$DATA/mount.rows"
    fi
    if running; then
      kill "$pid" || exit 1
      n=0
      while running && [ "$n" -lt 20 ]; do sleep 1; n=$((n+1)); done
      if running; then echo 'Worker still stopping; no forced unmount performed'; exit 1; fi
    else
      detach_hosts || exit 1
      [ ! -f "$DATA/cmfa/state.json" ] || cmfa_sync restore || exit 1
    fi
    if [ -f "$DATA/mount.file" ]; then
      echo 'Cleanup incomplete; inspect service.log and saved settings before proceeding.'
      exit 1
    fi
    if [ -f "$DATA/cmfa/state.json" ] &&
       [ "$("$JQ" '.managed | length' "$DATA/cmfa/state.json")" != 0 ]; then
      echo 'CMFA restoration still pending; inspect cmfa/status before removal.'; exit 1
    fi
    echo 'Hosts worker stopped.'
    ;;
  run)
    [ "$MOD" = /data/adb/modules/magisk-tailscaled ] || {
      echo 'Install using SuKiSU first; do not run migration from a temporary directory.'; exit 1;
    }
    if ! mkdir "$DATA/run.lock" 2>/dev/null; then
      sleep 2
      if running; then echo "Already running: $pid"; exit 0; fi
      rm -f "$DATA/run.lock/pid"
      rmdir "$DATA/run.lock" 2>/dev/null || exit 1
      mkdir "$DATA/run.lock" || exit 1
    fi
    printf '%s\n' "$$" > "$DATA/run.lock/pid"
    trap finish EXIT
    trap 'exit 0' INT TERM HUP
    log 'Integrated hosts worker started; waiting for live snapshot'
    # Mount records cannot survive a reboot. In this case they are stale files.
    if [ -f "$DATA/mount.file" ] && ! owns_mount; then
      boot=$(cat /proc/sys/kernel/random/boot_id)
      if [ "$(cat "$DATA/boot-id" 2>/dev/null)" != "$boot" ]; then
        rm -f "$DATA/mount.file" "$DATA/mount.rows"
      else
        log 'ERROR unrecognized hosts mount in same boot; refusing takeover'; exit 1
      fi
    fi
    cat /proc/sys/kernel/random/boot_id > "$DATA/boot-id"
    rmdir "$DATA/cmfa/lock" 2>/dev/null || true
    failures=0
    while [ ! -e "$MOD/disable" ] && [ ! -e "$MOD/remove" ] &&
          [ ! -e "$OLDMOD/disable" ] && [ ! -e "$OLDMOD/remove" ]; do
      if fetch_snapshot; then
        if publish; then
          mv "$DATA/snapshot.new" "$DATA/snapshot.json"
          date '+%Y-%m-%d %H:%M:%S' > "$DATA/last-success"
          failures=0
          cmfa_sync apply || true
        else
          log 'ERROR activation/sync failed; stopping and restoring settings'; exit 1
        fi
      else
        failures=$((failures+1))
        # Explicit logout invalidates stale mappings; network failure does not.
        if grep -q 'AUTH_INVALID' "$DATA/jq.error"; then
          cmfa_sync restore || true
          detach_hosts
        fi
      fi
      printf 'consecutive_fetch_failures=%s\n' "$failures" > "$DATA/health"
      n=0
      while [ "$n" -lt 6 ] && [ ! -e "$MOD/disable" ] && [ ! -e "$MOD/remove" ]; do
        sleep 5; n=$((n+1))
      done
    done
    ;;
  *) echo 'Commands: run | status | stop | check | cmfa-check | cmfa-restore'; exit 1 ;;
esac

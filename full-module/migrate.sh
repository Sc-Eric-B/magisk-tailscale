#!/system/bin/sh
# Library: called in init mount namespace, after reboot, before either new worker.
migrate_bridge() {
  [ ! -f "$DATA/migration.done" ] || return 0
  bridge=/data/adb/tailscale-hosts
  addon=/data/adb/modules/tailscale-hosts
  if [ -d "$addon" ] && [ ! -e "$addon/disable" ] && [ ! -e "$addon/remove" ]; then
    manager_log 'ERROR old companion enabled; refusing dual ownership'; return 1
  fi
  if [ -s "$bridge/run.lock/pid" ]; then
    bp=$(cat "$bridge/run.lock/pid")
    case "$bp" in *[!0-9]*|'') ;; *)
      if kill -0 "$bp" 2>/dev/null &&
        tr '\000' ' ' < "/proc/$bp/cmdline" | grep -Fq '/tailscale-hosts/hosts-sync.sh run'; then
        manager_log 'ERROR old companion still running; reboot is required'; return 1
      fi ;;
    esac
  fi
  # Mount records from another boot are inert. A same-boot mount must be stopped
  # by its original owner, never silently stacked or unmounted here.
  if [ -f "$bridge/mount.file" ] &&
     [ "$(cat "$bridge/boot-id" 2>/dev/null)" = "$(cat /proc/sys/kernel/random/boot_id)" ]; then
    manager_log 'ERROR same-boot bridge mount record; reboot required'; return 1
  fi
  # Transfer transaction state atomically: the old uninstaller no longer owns
  # CMFA entries; the new planner can continue or recover an interrupted write.
  if [ -d "$bridge/cmfa" ]; then
    [ ! -e "$DATA/cmfa" ] || { manager_log 'ERROR CMFA migration destination exists'; return 1; }
    mv "$bridge/cmfa" "$DATA/cmfa" || return 1
  fi
  rm -f "$bridge/mount.file" "$bridge/mount.rows"
  touch "$DATA/migration.done" || return 1
  manager_log 'Migration complete; login state retained, companion ownership transferred'
}

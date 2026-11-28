#!/system/bin/sh
# Library: sourced by hosts-sync.sh. Do not execute directly.
CMFA_PACKAGE=com.github.metacubex.clash.meta
CMFA_FILE=/data/user/0/com.github.metacubex.clash.meta/files/clash/override.json
CMFA_DIR=$DATA/cmfa

cmfa_health() {
  printf '%s %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$*" > "$CMFA_DIR/status"
}
cmfa_prepare() {
  mkdir -p "$CMFA_DIR" || return 1
  chmod 0700 "$CMFA_DIR"
  [ -f "$CMFA_FILE" ] && [ ! -L "$CMFA_FILE" ] || {
    cmfa_health 'WAIT override.json absent or unexpected type'; return 1;
  }
  cmfa_real=$(readlink -f "$CMFA_FILE")
  case "$cmfa_real" in
    /data/user/0/com.github.metacubex.clash.meta/files/clash/override.json|\
    /data/data/com.github.metacubex.clash.meta/files/clash/override.json) CMFA_FILE=$cmfa_real ;;
    *) cmfa_health 'ERROR unexpected override path'; return 1 ;;
  esac
  cmfa_version=$(dumpsys package "$CMFA_PACKAGE" 2>/dev/null |
    sed -n 's/^[[:space:]]*versionName=//p')
  [ "$cmfa_version" = 2.11.33.Meta ] || {
    cmfa_health 'WAIT unsupported CMFA version; no app files changed'; return 1;
  }
  cmfa_owner=$(stat -c '%u' "$CMFA_FILE")
  case "$cmfa_owner" in *[!0-9]*|'') return 1 ;; esac
  [ "$cmfa_owner" -ge 10000 ] || { cmfa_health 'ERROR unexpected app file owner'; return 1; }
  cmfa_identity=$(stat -c '%u:%d:%i' "${CMFA_FILE%/*}")
  if [ -f "$CMFA_DIR/app.identity" ] &&
     [ "$(cat "$CMFA_DIR/app.identity")" != "$cmfa_identity" ]; then
    cmfa_health 'ERROR app data identity changed; reattach requires review'; return 1
  fi
  # Do not compete with the override editor's in-memory copy of the file.
  if dumpsys activity activities 2>/dev/null |
     grep 'ActivityRecord{' | grep -F "$CMFA_PACKAGE/" | grep -q OverrideSettingsActivity; then
    cmfa_health 'WAIT override editor open; synchronization deferred'; return 1
  fi
  return 0
}
cmfa_hash() { sha256sum "$1" | awk '{print $1}'; }
cmfa_recover() {
  [ -f "$CMFA_DIR/journal.json" ] || return 0
  cmfa_now=$(cmfa_hash "$CMFA_FILE")
  cmfa_after=$("$JQ" -r '.after' "$CMFA_DIR/journal.json")
  cmfa_before=$("$JQ" -r '.before' "$CMFA_DIR/journal.json")
  if [ "$cmfa_now" = "$cmfa_after" ]; then
    "$JQ" '.state' "$CMFA_DIR/journal.json" > "$CMFA_DIR/state.next" || return 1
    mv "$CMFA_DIR/state.next" "$CMFA_DIR/state.json" || return 1
  elif [ "$cmfa_now" != "$cmfa_before" ]; then
    cmfa_health 'ERROR incomplete transaction and external edit; no overwrite'; return 1
  fi
  rm -f "$CMFA_DIR/journal.json"
}
cmfa_notify() {
  # Registered-only delivery cannot start a stopped CMFA/VPN service.
  cmfa_reload_note=next_start
  if pidof "$CMFA_PACKAGE:background" >/dev/null 2>&1; then
    if am broadcast --user 0 --receiver-registered-only -p "$CMFA_PACKAGE" \
      -a "$CMFA_PACKAGE.intent.action.OVERRIDE_CHANGED" > "$CMFA_DIR/reload.result" 2>&1; then
      date '+%Y-%m-%d %H:%M:%S' > "$CMFA_DIR/reload.requested"
      cmfa_reload_note=requested
    else
      cmfa_health 'SAVED reload request failed; effective on next CMFA start'
      printf 'failed\n' > "$CMFA_DIR/reload.note"
      return 1
    fi
  fi
  printf '%s\n' "$cmfa_reload_note" > "$CMFA_DIR/reload.note"
}
cmfa_commit_plan() {
  # Original owner, mode, and label must survive the atomic replacement.
  cmfa_tmp=$(mktemp "${CMFA_FILE%/*}/.tailscale-hosts.XXXXXX") || return 1
  cp -p "$CMFA_FILE" "$cmfa_tmp" || { rm -f "$cmfa_tmp"; return 1; }
  cmfa_label=$(ls -Z "$CMFA_FILE" | awk '{print $1}')
  if ! "$JQ" -S '.override' "$CMFA_DIR/plan.json" > "$cmfa_tmp" ||
     ! chcon "$cmfa_label" "$cmfa_tmp"; then
    rm -f "$cmfa_tmp"; return 1
  fi
  if [ "$(stat -c '%u:%g:%a' "$CMFA_FILE")" != "$(stat -c '%u:%g:%a' "$cmfa_tmp")" ]; then
    rm -f "$cmfa_tmp"; cmfa_health 'ERROR app permissions not preserved'; return 1
  fi
  cmfa_after=$(cmfa_hash "$cmfa_tmp")
  "$JQ" -n --arg before "$cmfa_before" --arg after "$cmfa_after" \
    --slurpfile plan "$CMFA_DIR/plan.json" \
    '{before:$before, after:$after, state:$plan[0].state}' > "$CMFA_DIR/journal.next" || {
      rm -f "$cmfa_tmp"; return 1;
    }
  mv "$CMFA_DIR/journal.next" "$CMFA_DIR/journal.json" || { rm -f "$cmfa_tmp"; return 1; }
  if [ "$(cmfa_hash "$CMFA_FILE")" != "$cmfa_before" ]; then
    rm -f "$cmfa_tmp" "$CMFA_DIR/journal.json"
    cmfa_health 'WAIT concurrent override edit; retry next cycle'; return 1
  fi
  mv -f "$cmfa_tmp" "$CMFA_FILE" || { rm -f "$cmfa_tmp"; return 1; }
  cmfa_recover || return 1
  cmfa_notify || true
}
cmfa_sync() {
  cmfa_mode=${1:-apply}
  cmfa_prepare || return 1
  mkdir "$CMFA_DIR/lock" 2>/dev/null || return 1
  cmfa_inflight=1
  # No PID file needed: the worker calls synchronously; startup clears stale lock.
  cmfa_result=0
  cmfa_sync_locked "$cmfa_mode" || cmfa_result=$?
  rm -f "$CMFA_DIR/plan.json" "$CMFA_DIR/current.json" "$CMFA_DIR/next-state.json"
  rmdir "$CMFA_DIR/lock" 2>/dev/null
  cmfa_inflight=0
  return "$cmfa_result"
}
cmfa_sync_locked() {
  cmfa_mode=$1
  cmfa_recover || return 1
  if [ "$cmfa_mode" = restore ]; then
    [ -f "$CMFA_DIR/state.json" ] || return 0
    printf '{}\n' > "$CMFA_DIR/desired.json"
  else
    [ -s "$DATA/entries.merged" ] || return 1
    "$JQ" -R -s -f "$MOD/cmfa-hosts.jq" "$DATA/entries.merged" > "$CMFA_DIR/desired.json" || return 1
    "$JQ" -e 'length > 0' "$CMFA_DIR/desired.json" >/dev/null || return 1
  fi
  # Validate without printing the complete override or any controller secrets.
  "$JQ" -e 'type == "object" and (.dns == null or (.dns|type)=="object")' "$CMFA_FILE" >/dev/null 2>&1 || {
    cmfa_health 'ERROR malformed override; unchanged'; return 1;
  }
  if [ "$cmfa_mode" != restore ] &&
     [ "$("$JQ" -r '.dns["use-hosts"]' "$CMFA_FILE")" = false ]; then
    cmfa_health 'WAIT enable Use Hosts in CMFA; unchanged'; return 1
  fi
  cmfa_before=$(cmfa_hash "$CMFA_FILE")
  cp "$CMFA_FILE" "$CMFA_DIR/current.json" || return 1
  [ -f "$CMFA_DIR/state.json" ] || printf 'null\n' > "$CMFA_DIR/state.json"
  "$JQ" -n --slurpfile current "$CMFA_DIR/current.json" \
    --slurpfile previous "$CMFA_DIR/state.json" --slurpfile desired "$CMFA_DIR/desired.json" \
    -f "$MOD/cmfa-plan.jq" > "$CMFA_DIR/plan.json" 2> "$CMFA_DIR/plan.error" || {
      cmfa_health 'ERROR invalid override/state; unchanged'; return 1;
    }
  printf '%s\n' "$cmfa_identity" > "$CMFA_DIR/app.identity"
  if [ "$("$JQ" -r '.changed' "$CMFA_DIR/plan.json")" = true ]; then
    cmfa_commit_plan || return 1
    log 'CMFA managed hosts updated; reload requested only if service already running'
  else
    "$JQ" '.state' "$CMFA_DIR/plan.json" > "$CMFA_DIR/next-state.json" || return 1
    if ! cmp -s "$CMFA_DIR/next-state.json" "$CMFA_DIR/state.json"; then
      mv "$CMFA_DIR/next-state.json" "$CMFA_DIR/state.json" || return 1
    fi
  fi
  cmfa_count=$("$JQ" '.managed | length' "$CMFA_DIR/state.json")
  cmfa_blocked=$("$JQ" '.blocked | length' "$CMFA_DIR/state.json")
  cmfa_note=$(cat "$CMFA_DIR/reload.note" 2>/dev/null)
  cmfa_health "SAVED hosts=$cmfa_count conflicts=$cmfa_blocked reload=${cmfa_note:-unchanged} mode=$cmfa_mode"
}

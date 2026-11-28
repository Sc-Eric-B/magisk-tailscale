#!/system/bin/sh
# Sourced by manager.sh. Destination-only fallback for the Android CLI fork.
# Never installs a catch-all rule, copies subnet routes, or changes DNS.
route_guard_one() {
  rg_family=$1
  rg_prefix=$2
  rg_owned=$DATA/route-owned-$rg_family
  rg_boot=$(cat /proc/sys/kernel/random/boot_id) || return 1
  if [ -f "$rg_owned" ] && [ "$(cat "$rg_owned")" != "$rg_boot" ]; then
    rm -f "$rg_owned"
  fi
  rg_rules=$(ip -"$rg_family" rule show 2>/dev/null) || return 1
  rg_exact=$(printf '%s\n' "$rg_rules" | awk -v p="$rg_prefix" '
    $1=="12500:" && $2=="from" && $3=="all" && $4=="to" &&
    $5==p && $6=="lookup" && $7=="52" && NF==7 {print}')
  if [ "$rg_mode" = stop ]; then
    if [ -f "$rg_owned" ] && [ -n "$rg_exact" ]; then
      ip -"$rg_family" rule del priority 12500 to "$rg_prefix" lookup 52 || return 1
    fi
    rm -f "$rg_owned"
    return 0
  fi
  # Do not direct traffic to an empty/stale table after logout or daemon exit.
  rg_routes=$(ip -"$rg_family" route show table 52 2>/dev/null) || return 1
  if ! printf '%s\n' "$rg_routes" | awk '
    / dev tailscale0( |$)/ {found=1} END {exit !found}'; then
    if [ -f "$rg_owned" ] && [ -n "$rg_exact" ]; then
      ip -"$rg_family" rule del priority 12500 to "$rg_prefix" lookup 52 || return 1
      rm -f "$rg_owned"
    fi
    echo "IPv$rg_family: waiting for table 52"
    return 0
  fi
  if [ -n "$rg_exact" ]; then
    echo "IPv$rg_family: destination rule present"
    return 0
  fi
  if printf '%s\n' "$rg_rules" | awk '$1=="12500:" {found=1} END {exit !found}'; then
    echo "IPv$rg_family: priority 12500 conflict; unchanged"
    return 1
  fi
  # Marker precedes add for recovery after interruption; delete always matches
  # the full selector, never just priority/table. Startup drops old-boot markers.
  printf '%s\n' "$rg_boot" > "$rg_owned" || return 1
  if ! ip -"$rg_family" rule add priority 12500 to "$rg_prefix" lookup 52; then
    rm -f "$rg_owned"
    echo "IPv$rg_family: rule add failed"
    return 1
  fi
  manager_log "Restored IPv$rg_family destination rule: $rg_prefix -> table 52"
  echo "IPv$rg_family: destination rule restored"
}
route_guard() {
  rg_mode=${1:-ensure}
  route_guard_one 4 100.64.0.0/10 > "$DATA/route-v4.status" 2>&1
  route_guard_one 6 fd7a:115c:a1e0::/48 > "$DATA/route-v6.status" 2>&1
}

#!/system/bin/sh
# Read-only network diagnostics. Never reads tailscaled.state or app contents.
umask 077
HERE=${0%/*}
MOD=/data/adb/modules/magisk-tailscaled
[ "$(id -u)" = 0 ] || { echo 'Run this script in your phone root terminal.'; exit 1; }
if [ "$(readlink /proc/self/ns/mnt)" != "$(readlink /proc/1/ns/mnt)" ]; then
  exec nsenter -t 1 -m -- /system/bin/sh "$0"
fi
JQ=$HERE/ts-check-jq
[ "$("$JQ" -n -r 123 2>/dev/null)" = 123 ] || { echo 'Diagnostic jq self-test failed'; exit 1; }
PRIVATE=$(mktemp -d /data/local/tmp/ts-wechat-private.XXXXXX) || exit 1
REPORT=/data/local/tmp/ts-wechat-report.txt
cleanup() { rm -f "$PRIVATE/prefs" "$PRIVATE/status" "$PRIVATE/error"; rmdir "$PRIVATE"; }
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
bounded() {
  "$@" &
  check_pid=$!; check_n=0
  while kill -0 "$check_pid" 2>/dev/null && [ "$check_n" -lt 12 ]; do sleep 1; check_n=$((check_n+1)); done
  if [ "$check_n" -ge 12 ]; then
    kill "$check_pid" 2>/dev/null; sleep 1; kill -9 "$check_pid" 2>/dev/null
  fi
  wait "$check_pid"
}
main() {
  echo 'WECHAT NETWORK CHECK v1 (no network/settings changes)'
  date
  echo '--- Installed module versions / flags ---'
  for dir in "$MOD" /data/adb/modules/tailscale-hosts; do
    if [ -f "$dir/module.prop" ]; then
      grep -E '^(id|version|versionCode)=' "$dir/module.prop"
      [ ! -e "$dir/disable" ] || echo 'DISABLED'
      [ ! -e "$dir/remove" ] || echo 'REMOVE_PENDING'
    fi
  done
  echo '--- Daemon processes (executable only) ---'
  for proc in /proc/[0-9]*; do
    exe=$(readlink "$proc/exe" 2>/dev/null)
    case "$exe" in */tailscaled|*/tailscaled\ \(deleted\)|*/smartdns|*/inotifyd)
      echo "${proc##*/}: $exe" ;; esac
  done
  if [ -f "$MOD/cli.sh" ]; then
    CLI=$MOD/cli.sh
  else CLI=/data/adb/tailscale/bin/tailscale; fi
  echo '--- Selected preferences ONLY (no keys / account / state file) ---'
  if bounded "$CLI" debug prefs > "$PRIVATE/prefs" 2> "$PRIVATE/error"; then
    "$JQ" '{WantRunning,CorpDNS,RouteAll,
      ExitNodeConfigured: (((.ExitNodeID // "") != "") or ((.ExitNodeIP // "") != "")),
      ExitNodeIP,ExitNodeAllowLANAccess,NetfilterMode}' "$PRIVATE/prefs" || echo 'Cannot parse preferences'
  else echo 'Preferences command unavailable'; fi
  echo '--- Selected daemon status ---'
  if bounded "$CLI" status --json > "$PRIVATE/status" 2> "$PRIVATE/error"; then
    "$JQ" '{BackendState,Health,ExitNodeStatus,
      Peers:(.Peer // {} | length)}' "$PRIVATE/status" || echo 'Cannot parse status'
  else echo 'Status command unavailable'; fi
  echo '--- DNS interception candidates (read-only) ---'
  iptables -t nat -S OUTPUT 2>/dev/null | grep -Ei '53|tailscale|smartdns' || true
  iptables -t nat -S 2>/dev/null | grep -Ei 'tailscale|smartdns|15353' || true
  ip6tables -t nat -S OUTPUT 2>/dev/null | grep -Ei '53|tailscale|smartdns' || true
  echo '--- DNS private mode ---'
  settings get global private_dns_mode
  echo '--- hosts public-domain matches (should be empty) ---'
  grep -Ei 'qpic|qlogo|weixin|wechat|qq\.com' /system/etc/hosts || true
  ls -lZ /system/etc/hosts
  echo '--- netd hosts label / visibility ---'
  netdpid=$(pidof netd)
  case "$netdpid" in *[!0-9]*|'') ;; *) ls -lZ "/proc/$netdpid/root/system/etc/hosts" ;; esac
  echo '--- Route policy IPv4 / IPv6 ---'
  ip -4 rule
  ip -6 rule
  ip -4 route show table 52
  ip -6 route show table 52
  echo '--- Relevant recent daemon errors (if integrated) ---'
  if [ -f /data/adb/tailscale-integrated/daemon.log ]; then
    tail -n 150 /data/adb/tailscale-integrated/daemon.log |
      grep -Ei 'dns|router|route|error|fail|netfilter|iptables|mtu' | tail -n 20
  fi
  echo 'END: no routes, hosts, DNS or firewall rules changed.'
}
main > "$REPORT" 2>&1
# Only the filtered report is exposed to adb shell; raw prefs stay 0700/0600.
chmod 0644 "$REPORT"
cat "$REPORT"
echo "Report: $REPORT"

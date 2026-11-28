#!/system/bin/sh
[ "$BOOTMODE" = true ] || abort 'Install in the root manager, not recovery.'
[ "$ARCH" = arm64 ] || abort 'This build supports arm64 only.'
BASE=/data/adb/tailscale
DATA=/data/adb/tailscale-integrated
LEGACY=/data/adb/service.d/tailscaled_service.sh
PREVIOUS=/data/adb/modules/magisk-tailscaled
ADDON=/data/adb/modules/tailscale-hosts
# All checks precede changes to the installed service or companion.
if [ -f "$PREVIOUS/module.prop" ] && [ ! -f "$PREVIOUS/standalone" ]; then
  grep -q '^version=v2.0.0.1+ts1.98.8+mdns15$' "$PREVIOUS/module.prop" ||
    abort 'Unrecognized legacy version; migration refused.'
  [ -s "$BASE/tailscaled.state" ] && [ ! -L "$BASE/tailscaled.state" ] ||
    abort 'Existing login state not found at the inspected path; migration refused.'
fi
if [ -e "$LEGACY" ]; then
  [ ! -L "$LEGACY" ] && cmp -s "$LEGACY" "$MODPATH/legacy-service.expected" ||
    abort 'General boot script differs from the inspected version; no changes made.'
fi
set_perm_recursive "$MODPATH" 0 0 0755 0644
for file in "$MODPATH"/*.sh "$MODPATH/bin/"*; do
  set_perm "$file" 0 0 0755
done
[ "$(sha256sum "$MODPATH/bin/jq" | awk '{print $1}')" = 100d88b043eb9286eb71f1a28fd3f7f92adca98f78796af82a738c930e57f87b ] || abort 'jq checksum mismatch.'
[ "$(sha256sum "$MODPATH/bin/tailscaled" | awk '{print $1}')" = 7e7fd38b44fa128dc15e9b387b0c3350ec87c6f553ce40ab373df8fa2bd6dcda ] || abort 'Daemon checksum mismatch.'
[ "$("$MODPATH/bin/jq" -n -r '123')" = 123 ] || abort 'jq self-test failed.'
ln -s tailscaled "$MODPATH/bin/tailscale" || abort 'CLI symlink failed.'
"$MODPATH/bin/tailscaled" --version >/dev/null 2>&1 || abort 'Daemon version self-test failed.'
for cmd in nsenter mount umount stat chcon sha256sum readlink awk sed; do
  command -v "$cmd" >/dev/null 2>&1 || abort "Required command missing: $cmd"
done
nsenter -t 1 -m -- /system/bin/sh -c 'exit 0' || abort 'Cannot enter init mount namespace; this root environment is unsupported.'
mkdir -p "$BASE" "$DATA/install-backup" || abort 'Cannot create persistent directories.'
chmod 0700 "$BASE" "$DATA/install-backup"
# Keep the current mesh running until reboot. Never touch the private state file.
if [ -e "$LEGACY" ]; then
  backup="$DATA/install-backup/tailscaled_service.$(date +%s).sh"
  mv "$LEGACY" "$backup" || abort 'Cannot archive legacy boot entry.'
  chmod 0600 "$backup"
fi
if [ -d "$ADDON" ]; then
  [ -e "$ADDON/disable" ] || {
    touch "$ADDON/disable" || abort 'Cannot disable old companion.'
    touch "$DATA/install-backup/companion-was-enabled"
  }
fi
ui_print 'Standalone arm64 module installed. REBOOT before using it.'
if [ -s "$BASE/tailscaled.state" ]; then
  ui_print 'Existing local login state retained; never copied into this package.'
else
  ui_print 'First install: after reboot open a root terminal and run:'
  ui_print 'sh /data/adb/modules/magisk-tailscaled/cli.sh up --accept-dns=false'
  ui_print 'Open the displayed URL to authorize THIS phone in your own tailnet.'
fi
[ ! -d "$ADDON" ] || ui_print 'Old companion disabled. Remove it only after verification.'
ui_print 'CMFA is optional; automatic overrides support primary user 2.11.33.Meta.'

"""Exercise installer staging with Android-only commands mocked, in a fake /data."""
from pathlib import Path
import os
import shutil
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
MODULE = ROOT / 'full-module'
GIT_USR = Path(shutil.which('git')).parent.parent / 'usr/bin'
ENV = dict(os.environ, PATH=str(GIT_USR) + os.pathsep + os.environ['PATH'])


class InstallerTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory(dir=ROOT)
        self.root = Path(self.tmp.name)
        self.adb = self.root / 'adb'; self.adb.mkdir()
        self.stage = self.root / 'stage'; self.stage.mkdir()
        (self.stage / 'bin').mkdir()
        (self.stage / 'bin/jq').write_text('#!/bin/sh\necho 123\n', newline='\n')
        (self.stage / 'bin/tailscaled').write_text('#!/bin/sh\nexit 0\n', newline='\n')
        shutil.copyfile(MODULE / 'legacy-service.expected', self.stage / 'legacy-service.expected')
        self.old = self.adb / 'modules/magisk-tailscaled'; self.old.mkdir(parents=True)
        (self.old / 'module.prop').write_text('version=v2.0.0.1+ts1.98.8+mdns15\n')
        self.addon = self.adb / 'modules/tailscale-hosts'; self.addon.mkdir()
        self.base = self.adb / 'tailscale'; self.base.mkdir()
        self.state = self.base / 'tailscaled.state'; self.state.write_bytes(b'PRIVATE-IDENTITY')
        self.legacy = self.adb / 'service.d/tailscaled_service.sh'
        self.legacy.parent.mkdir()
        shutil.copyfile(MODULE / 'legacy-service.expected', self.legacy)

    def tearDown(self):
        self.tmp.cleanup()

    def run_installer(self):
        script = self.root / 'install.sh'
        production = (MODULE / 'customize.sh').read_text().replace('/data/adb', self.adb.as_posix())
        header = f'''MODPATH="{self.stage.as_posix()}"
BOOTMODE=true
ARCH=arm64
abort() {{ echo "$*"; exit 7; }}
ui_print() {{ echo "$*"; }}
set_perm_recursive() {{ :; }}
set_perm() {{ :; }}
chmod() {{ :; }}
chcon() {{ :; }}
iptables() {{ :; }}
nsenter() {{ :; }}
mount() {{ :; }}
umount() {{ :; }}
stat() {{ :; }}
ln() {{ :; }} # Windows test shell lacks ln; Android creates the real CLI symlink.
sha256sum() {{
  case "$1" in
    */jq) echo '100d88b043eb9286eb71f1a28fd3f7f92adca98f78796af82a738c930e57f87b  jq' ;;
    */tailscaled) echo '7e7fd38b44fa128dc15e9b387b0c3350ec87c6f553ce40ab373df8fa2bd6dcda  tailscaled' ;;
  esac
}}
'''
        script.write_text(header + production, newline='\n')
        return subprocess.run([str(GIT_USR / 'sh.exe'), str(script)],
                              capture_output=True, text=True, env=ENV)

    def assert_identity_untouched(self):
        self.assertEqual(self.state.read_bytes(), b'PRIVATE-IDENTITY')

    def test_upgrade_archives_exact_legacy_and_disables_companion(self):
        expected = self.legacy.read_bytes()
        result = self.run_installer()
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertFalse(self.legacy.exists())
        backups = list((self.adb / 'tailscale-integrated/install-backup').glob('tailscaled_service.*.sh'))
        self.assertEqual(len(backups), 1)
        self.assertEqual(backups[0].read_bytes(), expected)
        self.assertTrue((self.addon / 'disable').exists())
        self.assert_identity_untouched()

    def test_changed_general_script_aborts_without_changes(self):
        self.legacy.write_text('unrelated-service\n')
        result = self.run_installer()
        self.assertNotEqual(result.returncode, 0)
        self.assertTrue(self.legacy.exists())
        self.assertFalse((self.addon / 'disable').exists())
        self.assert_identity_untouched()

    def test_missing_login_state_refuses_legacy_migration(self):
        self.state.unlink()
        result = self.run_installer()
        self.assertNotEqual(result.returncode, 0)
        self.assertTrue(self.legacy.exists())
        self.assertFalse((self.addon / 'disable').exists())

    def test_unknown_old_version_refuses(self):
        (self.old / 'module.prop').write_text('version=unknown\n')
        self.assertNotEqual(self.run_installer().returncode, 0)
        self.assertTrue(self.legacy.exists())
        self.assert_identity_untouched()

    def test_fresh_phone_installs_without_old_module_or_login(self):
        shutil.rmtree(self.old)
        shutil.rmtree(self.addon)
        self.state.unlink()
        self.legacy.unlink()
        result = self.run_installer()
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn('up --accept-dns=false', result.stdout)
        self.assertFalse(self.state.exists())
        self.assertFalse((self.addon / 'disable').exists())

    def test_no_cmfa_app_is_required(self):
        # The fake /data contains no application data; installer must still succeed.
        result = self.run_installer()
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn('CMFA is optional', result.stdout)


if __name__ == '__main__':
    unittest.main(verbosity=2)

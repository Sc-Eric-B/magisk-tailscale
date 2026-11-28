"""Run the shipped migration library against isolated directories."""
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


class MigrationTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory(dir=ROOT)
        self.base = Path(self.tmp.name)
        self.bridge = self.base / 'bridge'; self.bridge.mkdir()
        self.addon = self.base / 'addon'; self.addon.mkdir()
        (self.addon / 'disable').touch()
        self.data = self.base / 'new'; self.data.mkdir()
        self.script = self.base / 'run.sh'
        self.boot = self.base / 'boot-id'; self.boot.write_text('new-boot')
        production = (MODULE / 'migrate.sh').read_text().replace(
            '/data/adb/tailscale-hosts', self.bridge.as_posix()).replace(
            '/data/adb/modules/tailscale-hosts', self.addon.as_posix()).replace(
            '/proc/sys/kernel/random/boot_id', self.boot.as_posix())
        self.script.write_text('DATA="' + self.data.as_posix() + '"\n'
                               'manager_log() { echo "$*"; }\n' + production +
                               '\nmigrate_bridge\n', newline='\n')

    def tearDown(self):
        self.tmp.cleanup()

    def run_migration(self):
        return subprocess.run([str(GIT_USR / 'sh.exe'), str(self.script)],
                              capture_output=True, text=True, env=ENV)

    def test_moves_transaction_state_then_is_idempotent(self):
        cmfa = self.bridge / 'cmfa'; cmfa.mkdir()
        for name in ['state.json', 'journal.json', 'app.identity']:
            (cmfa / name).write_text('preserved-' + name)
        (self.bridge / 'mount.file').write_text('stale boot mount')
        result = self.run_migration()
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertFalse(cmfa.exists())
        self.assertFalse((self.bridge / 'mount.file').exists())
        self.assertEqual((self.data / 'cmfa/journal.json').read_text(), 'preserved-journal.json')
        self.assertEqual(self.run_migration().returncode, 0)

    def test_enabled_companion_refuses_before_changes(self):
        (self.addon / 'disable').unlink()
        result = self.run_migration()
        self.assertNotEqual(result.returncode, 0)
        self.assertFalse((self.data / 'migration.done').exists())

    def test_conflicting_destination_keeps_both_owners(self):
        (self.bridge / 'cmfa').mkdir(); (self.data / 'cmfa').mkdir()
        result = self.run_migration()
        self.assertNotEqual(result.returncode, 0)
        self.assertTrue((self.bridge / 'cmfa').exists())
        self.assertFalse((self.data / 'migration.done').exists())

    def test_clean_install(self):
        shutil.rmtree(self.addon)
        self.assertEqual(self.run_migration().returncode, 0)
        self.assertTrue((self.data / 'migration.done').exists())

    def test_same_boot_mount_is_not_taken_over(self):
        (self.bridge / 'mount.file').write_text('mounted')
        (self.bridge / 'boot-id').write_text('new-boot')
        result = self.run_migration()
        self.assertNotEqual(result.returncode, 0)
        self.assertTrue((self.bridge / 'mount.file').exists())
        self.assertFalse((self.data / 'migration.done').exists())

    def test_all_shipped_scripts_parse(self):
        for path in MODULE.rglob('*'):
            if path.suffix == '.sh' or path.name == 'update-binary':
                result = subprocess.run([str(GIT_USR / 'sh.exe'), '-n', str(path)],
                                        capture_output=True, text=True, env=ENV)
                self.assertEqual(result.returncode, 0, str(path) + result.stderr)


if __name__ == '__main__':
    unittest.main(verbosity=2)

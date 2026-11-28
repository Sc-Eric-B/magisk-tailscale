"""Production file transaction tests in a temporary fake app directory."""
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
MOD = ROOT / os.environ.get('TS_TEST_MODULE', 'full-module')
GIT_USR = Path(shutil.which('git')).parent.parent / 'usr/bin'
ENV = dict(os.environ, PATH=str(GIT_USR) + os.pathsep + os.environ['PATH'])

class CmfaFsTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory(dir=ROOT)
        self.root = Path(self.tmp.name)
        self.app = self.root / 'app'; self.app.mkdir()
        self.state = self.root / 'cmfa'; self.state.mkdir()
        self.file = self.app / 'override.json'
        self.original = {'hosts': {'manual': '192.168.1.2'}, 'secret': 'PRIVATE',
                         'dns': {'use-hosts': True, 'nameserver': ['keep']}}
        self.file.write_text(json.dumps(self.original), newline='\n')
        (self.root / 'entries.merged').write_text(
            '100.64.0.1 node.tail.ts.net node\n', newline='\n')
        self.jq = self.root / 'jq-test.sh'
        self.jq.write_text('#!/bin/sh\nexec python "' +
            (ROOT / 'tests/jq_cli_adapter.py').as_posix() + '" "$@"\n', newline='\n')
        self.header = '''#!/bin/sh
PATH="/c/Users/sceric/AppData/Local/Programs/Git/usr/bin:$PATH"
export PATH
DATA="$1"
MOD="$2"
. "$MOD/cmfa-sync.sh"
CMFA_FILE="$DATA/app/override.json"
JQ="$DATA/jq-test.sh"
chmod +x "$JQ"
cmfa_prepare() { cmfa_identity=test-app; return 0; }
chcon() { return 0; }
chmod() { return 0; } # Windows has no Android ownership/label enforcement.
sha256sum() { python -c 'import hashlib,sys; print(hashlib.sha256(open(sys.argv[1],"rb").read()).hexdigest(), " ", sys.argv[1])' "$1"; }
mktemp() { python -c 'from pathlib import Path; import tempfile,os,sys; p=Path(sys.argv[1]); f,n=tempfile.mkstemp(prefix=p.name.rstrip("X"),dir=p.parent); os.close(f); print(Path(n).as_posix())' "$1"; }
log() { printf '%s\n' "$*" >> "$DATA/log"; }
cmfa_notify() { echo reload >> "$DATA/notifications"; }
'''

    def tearDown(self):
        self.tmp.cleanup()

    def run_shell(self, body):
        script = self.root / 'run.sh'
        script.write_text(self.header + body, newline='\n')
        return subprocess.run([str(GIT_USR / 'sh.exe'), str(script),
                               self.root.as_posix(), MOD.as_posix()],
                              capture_output=True, text=True, env=ENV)

    def test_apply_then_restore_preserves_nonhosts_fields(self):
        result = self.run_shell('cmfa_sync apply || exit 7\ncmfa_sync restore\n')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(json.loads(self.file.read_text()), self.original)
        self.assertFalse((self.state / 'journal.json').exists())
        self.assertFalse((self.state / 'plan.json').exists())
        self.assertFalse((self.state / 'current.json').exists())

    def test_no_extra_reload_when_unchanged(self):
        result = self.run_shell('cmfa_sync apply || exit 7\ncmfa_sync apply\n')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual((self.root / 'notifications').read_text().splitlines(), ['reload'])

    def test_malformed_input_does_not_modify_app_file(self):
        self.file.write_text('{broken', newline='\n')
        result = self.run_shell('cmfa_sync apply\n')
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(self.file.read_text(), '{broken')

    def test_user_disabled_use_hosts_does_not_modify_app_file(self):
        self.original['dns']['use-hosts'] = False
        self.file.write_text(json.dumps(self.original))
        result = self.run_shell('cmfa_sync apply\n')
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(json.loads(self.file.read_text()), self.original)

    def test_user_changes_after_apply_are_preserved(self):
        first = self.run_shell('cmfa_sync apply\n')
        self.assertEqual(first.returncode, 0, first.stderr)
        current = json.loads(self.file.read_text())
        current['hosts']['node'] = '192.168.1.99'
        current['dns']['nameserver'] = ['user-edit']
        self.file.write_text(json.dumps(current))
        result = self.run_shell('cmfa_sync restore\n')
        self.assertEqual(result.returncode, 0, result.stderr)
        restored = json.loads(self.file.read_text())
        self.assertEqual(restored['hosts']['node'], '192.168.1.99')
        self.assertEqual(restored['dns']['nameserver'], ['user-edit'])
        self.assertNotIn('node.tail.ts.net', restored['hosts'])

    def test_journal_recovers_state_after_app_rename(self):
        digest = hashlib.sha256(self.file.read_bytes()).hexdigest()
        expected = {'schema': 1, 'managed': {}, 'original': {}, 'blocked': {}, 'hostsKind': 'object'}
        (self.state / 'journal.json').write_text(json.dumps(
            {'before': 'old-hash', 'after': digest, 'state': expected}))
        result = self.run_shell('cmfa_recover\n')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(json.loads((self.state / 'state.json').read_text()), expected)
        self.assertFalse((self.state / 'journal.json').exists())

    def test_journal_refuses_external_change(self):
        (self.state / 'journal.json').write_text(json.dumps(
            {'before': 'a', 'after': 'b', 'state': {}}))
        result = self.run_shell('cmfa_recover\n')
        self.assertNotEqual(result.returncode, 0)
        self.assertTrue((self.state / 'journal.json').exists())
        self.assertEqual(json.loads(self.file.read_text()), self.original)

if __name__ == '__main__':
    unittest.main(verbosity=2)

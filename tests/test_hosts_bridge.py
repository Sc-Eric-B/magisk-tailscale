"""Exercise production jq filters and awk merge, not a Python reimplementation."""
from pathlib import Path
import copy
import os
import subprocess
import sys
import tempfile
import unittest
import shutil

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / '.test-deps'))
import jq

MOD = ROOT / os.environ.get('TS_TEST_MODULE', 'full-module')
SNAPSHOT = jq.compile((MOD / 'snapshot.jq').read_text())
ENTRIES = jq.compile((MOD / 'entries.jq').read_text())
GIT_USR = Path(shutil.which('git')).parent.parent / 'usr/bin'
SHELL_ENV = dict(os.environ, PATH=str(GIT_USR) + os.pathsep + os.environ['PATH'])

def fixture():
    return {
        'BackendState': 'Running', 'MagicDNSSuffix': 'tail.test.ts.net',
        'Self': {'ID': 'self-id', 'DNSName': 'phone.tail.test.ts.net.',
                 'TailscaleIPs': ['100.64.0.1', 'fd7a:115c:a1e0::1']},
        'Peer': {'nas': {'DNSName': 'sc-nas.tail.test.ts.net.',
                        'TailscaleIPs': ['100.69.121.85', 'fd7a:115c:a1e0::2'],
                        'PublicKey': 'MUST_NOT_EXPORT', 'UserID': 123}},
        'User': {'123': {'LoginName': 'MUST_NOT_EXPORT'}},
    }

def snapshot(data):
    return SNAPSHOT.input_value(data).first()

def entries(data):
    return ENTRIES.input_value(snapshot(data)).all()

class BridgeTests(unittest.TestCase):
    def test_silent_success_jq_is_rejected(self):
        def setup(data):
            (data / 'old').mkdir()
            (data / 'old/settings.sh').write_text('original\n')
            (data / 'silent-jq.sh').write_text('#!/bin/sh\nexit 0\n', newline='\n')
        result, _ = self.shell_test(
            'JQ="$DATA/silent-jq.sh"\nchmod +x "$JQ"\njq_selftest\n', setup)
        self.assertNotEqual(result.returncode, 0)

    def shell_test(self, body, setup):
        with tempfile.TemporaryDirectory(dir=ROOT) as tmp:
            data = Path(tmp)
            setup(data)
            # Load the exact production functions without executing root checks.
            functions = (MOD / 'hosts-sync.sh').read_text().split('[ "$(id -u)" = 0 ]')[0]
            runner = data / 'test.sh'
            runner.write_text(functions + '\nDATA="$1"\nOLD="$DATA/old"\n'
                'SETTINGS="$OLD/settings.sh"\nchcon() { return 0; }\n' + body, newline='\n')
            result = subprocess.run([str(GIT_USR / 'sh.exe'), str(runner), data.as_posix()],
                capture_output=True, text=True, env=SHELL_ENV)
            return result, (data / 'old/settings.sh').read_text()

    def test_full_names_and_short_names_both_families(self):
        rows = entries(fixture())
        self.assertEqual(len(rows), 4)
        self.assertIn('100.69.121.85 sc-nas.tail.test.ts.net sc-nas', rows)
        self.assertIn('fd7a:115c:a1e0::2 sc-nas.tail.test.ts.net sc-nas', rows)

    def test_does_not_export_user_profiles_or_keys(self):
        self.assertNotIn('MUST_NOT_EXPORT', str(snapshot(fixture())))
        self.assertEqual(set(snapshot(fixture())), {'suffix', 'self', 'nodes'})

    def test_empty_status_rejected(self):
        with self.assertRaises(ValueError): snapshot({})

    def test_logged_out_rejected_with_distinct_reason(self):
        for state in ['Stopped', 'NeedsLogin']:
            obj = fixture(); obj['BackendState'] = state
            with self.assertRaisesRegex(ValueError, 'AUTH_INVALID'): snapshot(obj)

    def test_transient_state_does_not_look_like_logout(self):
        obj = fixture(); obj['BackendState'] = 'Starting'
        with self.assertRaisesRegex(ValueError, 'daemon not Running'): snapshot(obj)

    def test_missing_identity_rejected(self):
        obj = fixture(); del obj['Self']['ID']
        with self.assertRaisesRegex(ValueError, 'identity'): snapshot(obj)

    def test_missing_suffix_rejected(self):
        obj = fixture(); del obj['MagicDNSSuffix']
        with self.assertRaisesRegex(ValueError, 'suffix'): snapshot(obj)

    def test_tailnet_suffix_fallback(self):
        obj = fixture(); obj['CurrentTailnet'] = {'MagicDNSSuffix': obj.pop('MagicDNSSuffix')}
        self.assertEqual(len(entries(obj)), 4)

    def test_nodes_without_dns_names_skipped(self):
        obj = fixture(); obj['Peer']['unnamed'] = {'TailscaleIPs': ['100.64.0.3']}
        self.assertEqual(len(entries(obj)), 4)

    def test_unsafe_names_rejected(self):
        for name in ['bad\nname.ts.net.', '-bad.ts.net.', 'bad..ts.net.', 'bad name.ts.net.']:
            obj = fixture(); obj['Peer']['nas']['DNSName'] = name
            with self.assertRaises(ValueError): snapshot(obj)

    def test_shared_other_tailnet_gets_fqdn_only(self):
        obj = fixture(); obj['Peer']['shared'] = {
            'DNSName': 'sc-nas.other.ts.net.', 'TailscaleIPs': ['100.64.0.3']}
        self.assertIn('100.64.0.3 sc-nas.other.ts.net', entries(obj))

    def test_duplicate_fqdn_rejected(self):
        obj = fixture(); obj['Peer']['duplicate'] = copy.deepcopy(obj['Peer']['nas'])
        with self.assertRaisesRegex(ValueError, 'duplicate'): snapshot(obj)

    def test_empty_node_table_rejected(self):
        obj = fixture(); obj['Self']['TailscaleIPs'] = []; obj['Peer'] = {}
        with self.assertRaisesRegex(ValueError, 'empty'): snapshot(obj)

    def test_rename_removes_old_alias_in_new_snapshot(self):
        obj = fixture(); obj['Peer']['nas']['DNSName'] = 'renamed.tail.test.ts.net.'
        self.assertFalse(any('sc-nas' in row for row in entries(obj)))

    def test_case_normalized(self):
        obj = fixture(); obj['Peer']['nas']['DNSName'] = 'SC-NAS.TAIL.TEST.TS.NET.'
        self.assertIn('100.69.121.85 sc-nas.tail.test.ts.net sc-nas', entries(obj))

    def test_existing_hosts_alias_wins(self):
        with tempfile.TemporaryDirectory(dir=ROOT) as tmp:
            base = Path(tmp) / 'base'; new = Path(tmp) / 'new'
            base.write_text('127.0.0.1 localhost\n192.168.1.5 SC-NAS # local alias\n')
            new.write_text('\n'.join(entries(fixture())) + '\n')
            result = subprocess.run([str(GIT_USR / 'awk.exe'), '-f',
                str(MOD / 'merge-hosts.awk'), str(base), str(new)],
                capture_output=True, text=True, check=True)
            self.assertIn('100.69.121.85 sc-nas.tail.test.ts.net\n', result.stdout)
            self.assertNotIn(' sc-nas\n', result.stdout)
            self.assertIn('phone.tail.test.ts.net phone', result.stdout)

    def test_all_shell_scripts_parse(self):
        for script in MOD.glob('*.sh'):
            subprocess.run([str(GIT_USR / 'sh.exe'), '-n', str(script)], check=True)

if __name__ == '__main__':
    unittest.main(verbosity=2)

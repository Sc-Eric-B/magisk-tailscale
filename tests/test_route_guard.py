"""Execute production rule recovery against a simulated kernel rule table."""
from pathlib import Path
import os
import shutil
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
GIT_USR = Path(shutil.which('git')).parent.parent / 'usr/bin'
ENV = dict(os.environ, PATH=str(GIT_USR) + os.pathsep + os.environ['PATH'])


class RouteGuardTests(unittest.TestCase):
    def run_case(self, rules='', routes='100.69.121.85 dev tailscale0\n',
                 owned=None, mode='ensure', twice=False, failure=False, family=4):
        with tempfile.TemporaryDirectory(dir=ROOT) as tmp:
            data = Path(tmp)
            (data / 'boot').write_text('current-boot\n')
            (data / 'rules').write_text(rules)
            (data / 'routes').write_text(routes)
            if owned:
                (data / f'route-owned-{family}').write_text(owned)
            source = (ROOT / 'full-module/route-guard.sh').read_text().replace(
                '/proc/sys/kernel/random/boot_id', (data / 'boot').as_posix())
            harness = r'''
DATA="$1"
manager_log() { echo "$*" >> "$DATA/log"; }
ip() {
  case "$2 $3" in
    'rule show') cat "$DATA/rules" ;;
    'route show') cat "$DATA/routes" ;;
    'rule add')
      echo "$*" >> "$DATA/changes"
      [ "$FAIL_ADD" != yes ] || return 1
      echo "12500: from all to $rg_prefix lookup 52" >> "$DATA/rules" ;;
    'rule del')
      echo "$*" >> "$DATA/changes"
      grep -Fxv "12500: from all to $rg_prefix lookup 52" "$DATA/rules" > "$DATA/next"
      mv "$DATA/next" "$DATA/rules" ;;
    *) return 9 ;;
  esac
}
'''
            prefix = '100.64.0.0/10' if family == 4 else 'fd7a:115c:a1e0::/48'
            call = f'route_guard_one {family} {prefix}\n'
            body = f'\nrg_mode={mode}\nFAIL_ADD={"yes" if failure else "no"}\n' + call
            if twice:
                body += call
            script = data / 'run.sh'
            script.write_text(source + harness + body, newline='\n')
            result = subprocess.run([str(GIT_USR / 'sh.exe'), str(script), data.as_posix()],
                                    capture_output=True, text=True, env=ENV)
            return result, {p.name: p.read_text() for p in data.iterdir() if p.is_file()}

    def test_missing_rule_recovered_once_without_default_route(self):
        result, files = self.run_case(rules='0: from all lookup local\n', twice=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(files['changes'].splitlines(),
                         ['-4 rule add priority 12500 to 100.64.0.0/10 lookup 52'])

    def test_existing_native_rule_not_adopted_or_deleted(self):
        rules = '12500: from all to 100.64.0.0/10 lookup 52\n'
        for mode in ['ensure', 'stop']:
            result, files = self.run_case(rules=rules, mode=mode)
            self.assertEqual(result.returncode, 0)
            self.assertNotIn('changes', files)
            self.assertNotIn('route-owned-4', files)

    def test_priority_conflict_preserved(self):
        result, files = self.run_case(rules='12500: from all lookup 100\n')
        self.assertNotEqual(result.returncode, 0)
        self.assertNotIn('changes', files)

    def test_no_tun_routes_waits(self):
        result, files = self.run_case(routes='default dev wlan0\n')
        self.assertEqual(result.returncode, 0)
        self.assertNotIn('changes', files)

    def test_owned_rule_removed_when_stopped_or_table_empty(self):
        for mode in ['ensure', 'stop']:
            result, files = self.run_case(
                rules='12500: from all to 100.64.0.0/10 lookup 52\n',
                routes='', owned='current-boot\n', mode=mode)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertIn('rule del priority 12500 to 100.64.0.0/10 lookup 52', files['changes'])
            self.assertNotIn('route-owned-4', files)

    def test_old_boot_marker_does_not_delete_native_rule(self):
        result, files = self.run_case(
            rules='12500: from all to 100.64.0.0/10 lookup 52\n', owned='old-boot\n', mode='stop')
        self.assertEqual(result.returncode, 0)
        self.assertNotIn('changes', files)

    def test_failed_add_does_not_claim_ownership(self):
        result, files = self.run_case(failure=True)
        self.assertNotEqual(result.returncode, 0)
        self.assertNotIn('route-owned-4', files)

    def test_ipv6_recovery_is_scoped_and_idempotent(self):
        result, files = self.run_case(family=6, routes='fd7a:115c:a1e0::/48 dev tailscale0 metric 1024\n', twice=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(files['changes'].splitlines(),
                         ['-6 rule add priority 12500 to fd7a:115c:a1e0::/48 lookup 52'])


if __name__ == '__main__':
    unittest.main()

from pathlib import Path
import copy
import sys
import os
import unittest

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / '.test-deps'))
import jq

MODULE = ROOT / os.environ.get('TS_TEST_MODULE', 'full-module')
PLAN = (MODULE / 'cmfa-plan.jq').read_text()
HOSTS = jq.compile((MODULE / 'cmfa-hosts.jq').read_text())

def plan(current, desired, previous=None):
    return jq.compile(PLAN, args={
        'current': [current], 'desired': [desired], 'previous': [previous]
    }).input_value(None).first()

def base():
    return {'hosts': {'sc-nas': '100.69.121.85', 'printer': '192.168.1.9'},
            'dns': {'use-hosts': True, 'fake-ip-filter-mode': 'whitelist',
                    'fake-ip-filter': ['existing.example']},
            'secret': 'DO_NOT_CHANGE', 'mixed-port': 7890,
            'unknown_future_key': {'keep': [1, 2, 3]}}

class CmfaTests(unittest.TestCase):
    def test_mapping_prefers_ipv4_but_handles_v6_only(self):
        text = ('fd7a:115c:a1e0::2 nas.tail.ts.net nas\n'
                '100.64.0.2 nas.tail.ts.net nas\n'
                'fd7a:115c:a1e0::3 v6.tail.ts.net v6\n')
        out = HOSTS.input_value(text).first()
        self.assertEqual(out['nas'], '100.64.0.2')
        self.assertEqual(out['v6'], 'fd7a:115c:a1e0::3')

    def test_all_unrelated_override_fields_preserved(self):
        before = base()
        out = plan(before, {'sc-nas': '100.69.121.85', 'phone': '100.64.0.1'})
        for key in before.keys() - {'hosts'}:
            self.assertEqual(out['override'][key], before[key])
        self.assertEqual(out['override']['hosts']['printer'], '192.168.1.9')

    def test_existing_conflict_wins(self):
        out = plan(base(), {'printer': '100.64.0.9'})
        self.assertEqual(out['override']['hosts']['printer'], '192.168.1.9')
        self.assertEqual(out['blockedCount'], 1)
        self.assertEqual(out['managedCount'], 0)

    def test_matching_manual_entry_restored_on_detach(self):
        attach = plan(base(), {'sc-nas': '100.69.121.85', 'phone': '100.64.0.1'})
        detach = plan(attach['override'], {}, attach['state'])
        self.assertEqual(detach['override'], base())
        self.assertEqual(detach['managedCount'], 0)

    def test_address_change_updates_owned_key(self):
        a = plan(base(), {'phone': '100.64.0.1'})
        b = plan(a['override'], {'phone': '100.64.0.2'}, a['state'])
        self.assertEqual(b['override']['hosts']['phone'], '100.64.0.2')

    def test_rename_and_delete_remove_only_managed_keys(self):
        a = plan(base(), {'phone': '100.64.0.1', 'old-name': '100.64.0.3'})
        b = plan(a['override'], {'new-name': '100.64.0.3'}, a['state'])
        self.assertNotIn('phone', b['override']['hosts'])
        self.assertNotIn('old-name', b['override']['hosts'])
        self.assertIn('new-name', b['override']['hosts'])
        self.assertIn('printer', b['override']['hosts'])

    def test_user_edit_is_not_overwritten_or_restored(self):
        a = plan(base(), {'phone': '100.64.0.1'})
        edited = copy.deepcopy(a['override']); edited['hosts']['phone'] = '192.168.1.3'
        b = plan(edited, {'phone': '100.64.0.2'}, a['state'])
        self.assertEqual(b['override']['hosts']['phone'], '192.168.1.3')
        c = plan(b['override'], {}, b['state'])
        self.assertEqual(c['override']['hosts']['phone'], '192.168.1.3')

    def test_user_deletion_is_respected(self):
        a = plan(base(), {'phone': '100.64.0.1'})
        edited = copy.deepcopy(a['override']); del edited['hosts']['phone']
        b = plan(edited, {'phone': '100.64.0.1'}, a['state'])
        self.assertNotIn('phone', b['override']['hosts'])
        self.assertEqual(b['blockedCount'], 1)

    def test_idempotent_second_sync(self):
        a = plan(base(), {'phone': '100.64.0.1'})
        b = plan(a['override'], {'phone': '100.64.0.1'}, a['state'])
        self.assertFalse(b['changed'])
        self.assertEqual(a['state'], b['state'])

    def test_restore_absent_hosts_field(self):
        before = {'dns': {'use-hosts': True}}
        a = plan(before, {'phone': '100.64.0.1'})
        b = plan(a['override'], {}, a['state'])
        self.assertEqual(b['override'], before)

    def test_restore_null_hosts_field(self):
        before = {'hosts': None}
        a = plan(before, {'phone': '100.64.0.1'})
        b = plan(a['override'], {}, a['state'])
        self.assertEqual(b['override'], before)

    def test_malformed_override_state_and_desired_rejected(self):
        for current, desired, previous in [([], {}, None),
              ({'hosts': 'bad'}, {}, None), ({}, {'nas': 123}, None),
              ({}, {}, {'schema': 99})]:
            with self.assertRaises(ValueError): plan(current, desired, previous)

if __name__ == '__main__':
    unittest.main(verbosity=2)

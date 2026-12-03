"""Offline source-contract checks; these do not execute Apex or read an org."""
import json
from pathlib import Path
import re
import unittest
import xml.etree.ElementTree as ET

ROOT = Path(__file__).resolve().parents[1]
POST = ROOT / 'force-app/scripts/post'
UAT = POST / 'environments/uat'
NS = {'m': 'http://soap.sforce.com/2006/04/metadata'}


class UatTargetKeyGate(unittest.TestCase):
    def setUp(self):
        self.manifest = json.loads((UAT / 'orchard-run.json').read_text())
        self.actions = {a['id']: a for a in self.manifest['actions']}
        self.gate = self.actions['sales-target-preflight']
        self.source = (UAT / self.gate['file']).read_text()

    def test_enabled_read_only_override_and_disabled_activation(self):
        common = json.loads((POST / 'common/orchard-run.json').read_text())
        self.assertTrue(set(self.actions) <= {a['id'] for a in common['actions']})
        self.assertEqual(1, self.manifest['version'])
        self.assertEqual(len(self.actions), len(self.manifest['actions']))
        self.assertNotIn('disabled', self.gate)
        self.assertEqual('apex', self.gate['type'])
        self.assertEqual('none', self.gate['deploymentEffect'])
        self.assertEqual('selected_delivery', self.gate['scopeMode'])
        self.assertNotIn('releaseInputs', self.gate)
        self.assertEqual({'id': 'sales-target-activate', 'disabled': True},
                         self.actions['sales-target-activate'])
        self.assertNotIn('..', self.gate['file'].split('/'))

    def test_gate_before_active_flow_and_protection(self):
        common = json.loads((POST / 'common/orchard-run.json').read_text())
        gate = next(a for a in common['actions'] if a['id'] == self.gate['id'])
        self.assertEqual(gate['metadataBoundary'], self.gate['metadataBoundary'])
        for paths in self.gate['metadataBoundary'].values():
            for path in paths:
                self.assertTrue((ROOT / path).is_file(), path)
                ET.parse(ROOT / path)
        before = self.gate['metadataBoundary']['before']
        self.assertTrue(any('System_Fields_Protected.' in p for p in before))
        flow = ET.parse(ROOT / next(p for p in before if '/flows/' in p))
        self.assertEqual('Active', flow.findtext('m:status', namespaces=NS))
        self.assertEqual('RecordBeforeSave', flow.findtext('m:start/m:triggerType', namespaces=NS))

    def test_verifier_matches_existing_qa_logic(self):
        qa = (POST / 'environments/qa/verify-existing-target-keys.apex').read_text()
        expected = qa.replace('QA activation prerequisite (AC-12).', 'UAT activation prerequisite.')
        expected = expected.replace('QaExistingTargetKeys', 'UatExistingTargetKeys')
        expected = expected.replace('QA activation', 'UAT activation')
        self.assertEqual(expected, self.source)

    def test_null_and_key_guards_are_fail_closed(self):
        self.assertIn('rep != null && year != null && !String.isBlank(quarter)', self.source)
        self.assertIn("String.isBlank(product) ? 'ALL' : product", self.source)
        self.assertIn("expected.equals((String)target.get('Target_Key__c'))", self.source)
        self.assertIn('keyField.getDescribe().isUnique()', self.source)
        self.assertIn('!keyField.getDescribe().isCaseSensitive()', self.source)
        self.assertNotIn('catch', self.source)

    def test_full_visibility_without_writes_or_disclosure(self):
        self.assertIn('without sharing class UatExistingTargetKeys', self.source)
        self.assertIn('AccessLevel.SYSTEM_MODE', self.source)
        code = re.sub(r'//[^\n]*', '', self.source)
        self.assertIsNone(re.search(r'\b(insert|update|upsert|delete|undelete|merge)\b', code, re.I))
        self.assertNotIn('System.debug', code)
        self.assertNotIn('System.schedule', code)

    def test_paging_and_units_preserved(self):
        self.assertIn('ORDER BY Id LIMIT 1000', self.source)
        self.assertIn('WHERE Id > :lastId', self.source)
        self.assertIn("lastId = (Id)target.get('Id')", self.source)
        self.assertIn('if (page.size() < 1000) break;', self.source)
        self.assertEqual(1, self.source.count('Database.queryWithBinds'))
        self.assertIn("String.valueOf(rep) + '-' + year.intValue() + '-' + quarter", self.source)
        year = ET.parse(ROOT / 'force-app/main/default/objects/Sales_Target__c/fields/Fiscal_Year__c.field-meta.xml')
        self.assertEqual('0', year.findtext('m:scale', namespaces=NS))


if __name__ == '__main__':
    unittest.main(verbosity=2)

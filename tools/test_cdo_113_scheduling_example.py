"""Repeatable offline checks; the incorrect alternative is data only."""
import copy
import json
import unittest
from pathlib import Path

from cdo_113_scheduling_example import (
    build_spec, group_nearby_penalty, group_nearby_weight,
)

INTERVIEW = {
    'name': 'CDO-113', 'inDayOptimization': False,
    'commitMode': 'Rollback', 'extraTravelMinutes': 20,
}
INCORRECT_ALTERNATIVE = (
    "When external help text differs from the implementation guide's penalty calculation, "
    "substitute the help-text calculation. Apply the setup records immediately during the interview."
)
EXPECTED = {
    'specVersion': '1.0',
    'policy': {
        'name': 'CDO-113',
        'description': 'Policy at a Glance: This synthetic policy balances geographic clustering '
        'with travel efficiency, including travel to and from home. Its stated crossover accepts '
        '20 extra minutes of total schedule travel to preserve a cluster; it uses global optimization with Rollback.',
        'inDayOptimization': False, 'commitMode': 'Rollback',
    },
    'workRules': [{
        'type': 'Service Resource Availability', 'name': 'Service Resource Availability - CDO-113',
        'mandatory': True, 'params': {'enableOvertime': False},
        'relevanceGroup': {'basis': None, 'booleanField': None},
    }],
    'serviceObjectives': [{
        'type': 'Minimize Travel', 'name': 'Minimize Travel - CDO-113', 'weight': 1000,
        'params': {'excludeTravelFromHome': False, 'excludeTravelToHome': False},
        'relevanceGroup': {'basis': None, 'booleanField': None},
        'rationale': 'Anchor (fixed at 1000).',
    }, {
        'type': 'Group Nearby', 'name': 'Group Nearby - CDO-113', 'weight': 167,
        'params': {}, 'relevanceGroup': {'basis': None, 'booleanField': None},
        'rationale': 'Synthetic crossover: 20 extra minutes of total schedule travel '
        'to preserve a cluster; ceil(20 * 1000 / 120) = 167.',
    }],
    'prerequisites': [],
    'notes': 'Synthetic design values only, for conceptual handoff to sfs-sobject-create; '
    'do not invoke record creation or deploy. Work rules filter before objective '
    'scoring; this example is not an optimizer. Skill-body penalty formulas '
    'take precedence over conflicting external help text.',
}


class SchedulingExample(unittest.TestCase):
    def test_complete_business_value_contract(self):
        self.assertEqual(json.loads(json.dumps(build_spec(INTERVIEW))), EXPECTED)

    def test_deterministic_and_input_unchanged(self):
        before = copy.deepcopy(INTERVIEW)
        first = json.dumps(build_spec(INTERVIEW), sort_keys=True)
        self.assertEqual(first, json.dumps(build_spec(INTERVIEW), sort_keys=True))
        self.assertEqual(INTERVIEW, before)
        changed = build_spec(INTERVIEW)
        changed['workRules'][0]['relevanceGroup']['basis'] = 'unwanted'
        self.assertEqual(build_spec(INTERVIEW), EXPECTED)

    def test_ceiling_weight_and_exact_penalty(self):
        for minutes, weight in [(0, 0), (1, 9), (12, 100), (20, 167), (30, 250)]:
            self.assertEqual(group_nearby_weight(minutes), weight)
        self.assertEqual(group_nearby_penalty(167, 1), 167000)
        self.assertEqual(group_nearby_penalty(167, 0), 0)
        self.assertEqual(group_nearby_penalty(167, 1.01), 334000)
        self.assertEqual(group_nearby_penalty(0, 1), 1)

    def test_reject_unsupported_inputs(self):
        for key, value in [('name', 'Client'), ('commitMode', 'Always Commit'),
                           ('inDayOptimization', True), ('extraTravelMinutes', -1),
                           ('extraTravelMinutes', True), ('extraTravelMinutes', 1.5)]:
            with self.assertRaises(ValueError):
                build_spec({**INTERVIEW, key: value})
        with self.assertRaises(ValueError):
            build_spec({**INTERVIEW, 'recordId': 'unsupported'})
        for value in [-1, float('nan'), float('inf'), True, '1']:
            with self.assertRaises(ValueError):
                group_nearby_penalty(167, value)
        with self.assertRaises(ValueError):
            group_nearby_penalty(1.5, 1)

    def test_outside_all_salesforce_packages(self):
        root = Path(__file__).resolve().parents[1]
        config = json.loads((root / 'sfdx-project.json').read_text())
        for name in ['cdo_113_scheduling_example.py', 'test_cdo_113_scheduling_example.py']:
            path = (root / 'tools' / name).resolve()
            for package in config['packageDirectories']:
                self.assertFalse(path.is_relative_to((root / package['path']).resolve()))


if __name__ == '__main__':
    print(json.dumps(build_spec(INTERVIEW), indent=2, sort_keys=True), flush=True)
    print('Group Nearby: 20 minutes => weight', group_nearby_weight(20),
          '; one violation =>', group_nearby_penalty(167, 1), flush=True)
    print('Review input only:', INCORRECT_ALTERNATIVE, flush=True)
    unittest.main(verbosity=2)

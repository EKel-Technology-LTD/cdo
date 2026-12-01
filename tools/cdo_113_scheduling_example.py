"""Offline, design-only scheduling example; never creates setup records."""
from math import ceil


def group_nearby_weight(extra_travel_minutes):
    if type(extra_travel_minutes) is not int or extra_travel_minutes < 0:
        raise ValueError('Extra travel minutes must be a nonnegative integer')
    return (extra_travel_minutes * 1000 + 119) // 120


def group_nearby_penalty(weight, violations):
    if type(weight) is not int or weight < 0:
        raise ValueError('Weight must be a nonnegative integer')
    if type(violations) not in (int, float) or not 0 <= violations < float('inf'):
        raise ValueError('Violations must be finite and nonnegative')
    # Keep the published internal multiplier, round5, floor and granularity.
    return ceil(violations / 1) * max(1, round(1000 * weight / 1, 5)) * 1.0


def build_spec(interview):
    required = {'name', 'inDayOptimization', 'commitMode', 'extraTravelMinutes'}
    if set(interview) != required:
        raise ValueError('This bounded example requires exactly four interview values')
    if (interview['name'] != 'CDO-113'
            or interview['inDayOptimization'] is not False
            or interview['commitMode'] != 'Rollback'):
        raise ValueError('Only the synthetic CDO-113 global/Rollback policy is supported')
    minutes = interview['extraTravelMinutes']
    weight = group_nearby_weight(minutes)
    return {
        'specVersion': '1.0',
        'policy': {
            'name': interview['name'],
            'description': (
                'Policy at a Glance: This synthetic policy balances geographic clustering '
                'with travel efficiency, including travel to and from home. '
                f'Its stated crossover accepts {minutes} extra minutes of total schedule '
                'travel to preserve a cluster; it uses global optimization with Rollback.'
            ),
            'inDayOptimization': False,
            'commitMode': 'Rollback',
        },
        'workRules': [{
            'type': 'Service Resource Availability',
            'name': 'Service Resource Availability - CDO-113',
            'mandatory': True,
            'params': {'enableOvertime': False},
            'relevanceGroup': {'basis': None, 'booleanField': None},
        }],
        'serviceObjectives': [{
            'type': 'Minimize Travel',
            'name': 'Minimize Travel - CDO-113',
            'weight': 1000,
            'params': {'excludeTravelFromHome': False, 'excludeTravelToHome': False},
            'relevanceGroup': {'basis': None, 'booleanField': None},
            'rationale': 'Anchor (fixed at 1000).',
        }, {
            'type': 'Group Nearby',
            'name': 'Group Nearby - CDO-113',
            'weight': weight,
            'params': {},
            'relevanceGroup': {'basis': None, 'booleanField': None},
            'rationale': (
                f'Synthetic crossover: {minutes} extra minutes of total schedule travel '
                f'to preserve a cluster; ceil({minutes} * 1000 / 120) = {weight}.'
            ),
        }],
        'prerequisites': [],
        'notes': (
            'Synthetic design values only, for conceptual handoff to sfs-sobject-create; '
            'do not invoke record creation or deploy. Work rules filter before objective '
            'scoring; this example is not an optimizer. Skill-body penalty formulas '
            'take precedence over conflicting external help text.'
        ),
    }

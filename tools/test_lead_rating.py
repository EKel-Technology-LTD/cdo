"""Guard Flow paths that platform DML validation can prevent Apex from reaching."""
from pathlib import Path
import unittest
import xml.etree.ElementTree as ET


FLOW = (Path(__file__).resolve().parents[1] / 'force-app/main/default/flows'
        / 'Lead_Set_Rating_From_Size.flow-meta.xml')
NS = {'': 'http://soap.sforce.com/2006/04/metadata'}


class LeadRatingTest(unittest.TestCase):
    def setUp(self):
        self.flow = ET.parse(FLOW).getroot()

    def test_converted_leads_excluded_even_on_size_change(self):
        self.assertEqual(
            'AND(NOT({!$Record.IsConverted}), OR(ISNEW(), ISCHANGED({!$Record.AnnualRevenue}), '
            'ISCHANGED({!$Record.NumberOfEmployees})))',
            self.flow.findtext('start/filterFormula', namespaces=NS))

    def test_bad_rate_blocks_save_before_hot_or_warm(self):
        formula = self.flow.find("formulas[name='InvalidRate']", NS)
        self.assertEqual(
            'AND(NOT(ISBLANK({!$Record.AnnualRevenue})), OR(ISBLANK(TEXT({!$Record.CurrencyIsoCode})), '
            'BLANKVALUE(CURRENCYRATE(TEXT({!$Record.CurrencyIsoCode})), 0) <= 0))',
            formula.findtext('expression', namespaces=NS))
        decision = self.flow.findtext('start/connector/targetReference', namespaces=NS)
        rules = self.flow.findall(f"decisions[name='{decision}']/rules", NS)
        self.assertEqual(['InvalidRate', 'IsHot', 'IsWarm'], [
            rule.findtext('conditions/leftValueReference', namespaces=NS) for rule in rules])
        condition, = rules[0].findall('conditions', NS)
        self.assertEqual('EqualTo', condition.findtext('operator', namespaces=NS))
        self.assertEqual('true', condition.findtext('rightValue/booleanValue', namespaces=NS))
        self.assertEqual('Currency_Error', rules[0].findtext('connector/targetReference', namespaces=NS))
        message = self.flow.find("customErrors[name='Currency_Error']/customErrorMessages", NS)
        self.assertEqual('false', message.findtext('isFieldError', namespaces=NS))
        self.assertEqual(
            'Cannot rate this lead. Select a lead currency with a valid exchange rate '
            'or ask your administrator to check the rate.',
            message.findtext('errorMessage', namespaces=NS))

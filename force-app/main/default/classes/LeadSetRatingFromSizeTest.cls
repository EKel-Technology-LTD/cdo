/** Exercises Lead_Set_Rating_From_Size through Lead saves. */
@IsTest
private with sharing class LeadSetRatingFromSizeTest {
    private static final String CORPORATE_ISO = [
        SELECT IsoCode FROM CurrencyType WHERE IsCorporate = true WITH SYSTEM_MODE LIMIT 1
    ].IsoCode;

    private static Lead prospect(String key, Decimal revenue, Integer employees) {
        return new Lead(
            LastName = 'Rating ' + key, Company = 'Size Test ' + key,
            CurrencyIsoCode = CORPORATE_ISO, AnnualRevenue = revenue,
            NumberOfEmployees = employees, Rating = 'Warm'
        );
    }

    private static Lead saved(Id leadId) {
        return [
            SELECT Rating, IsConverted, AnnualRevenue, NumberOfEmployees
            FROM Lead WHERE Id = :leadId WITH USER_MODE
        ];
    }

    private static List<String> savedRatings(List<Lead> leads) {
        Map<Id, Lead> byId = new Map<Id, Lead>([
            SELECT Id, Rating FROM Lead WHERE Id IN :leads WITH USER_MODE
        ]);
        List<String> actual = new List<String>();
        for (Lead row : leads) {
            actual.add(byId.get(row.Id)?.Rating);
        }
        return actual;
    }

    @IsTest
    static void shouldRateAtCorporateRevenueBoundaries() {
        List<Lead> leads = new List<Lead>{
            prospect('below warm', 9999999, null), prospect('warm', 10000000, null),
            prospect('below hot', 49999999, null), prospect('hot', 50000000, 100)
        };
        leads[1].Rating = 'Cold';
        leads[2].Rating = 'Hot';
        Test.startTest();
        insert as user leads;
        Test.stopTest();
        Assert.areEqual(new List<String>{'Cold', 'Warm', 'Warm', 'Hot'}, savedRatings(leads),
            'Revenue thresholds are inclusive in corporate currency');
    }

    @IsTest
    static void shouldRecalculateWhenEitherInputIsCleared() {
        Lead row = prospect('clear', 10000000, 500);
        insert as user row;
        Assert.areEqual('Hot', saved(row.Id).Rating, 'Headcount beats Warm revenue');
        Test.startTest();
        update as user new Lead(Id = row.Id, NumberOfEmployees = null);
        Assert.areEqual('Warm', saved(row.Id).Rating, 'Revenue still qualifies');
        update as user new Lead(Id = row.Id, AnnualRevenue = null);
        Test.stopTest();
        Assert.areEqual('Cold', saved(row.Id).Rating, 'Both size inputs cleared');
    }

    @IsTest
    static void shouldKeepManualRatingUntilSizeChanges() {
        Lead row = prospect('manual', null, null);
        insert as user row;
        Assert.areEqual('Cold', saved(row.Id).Rating, 'Blank size on insert');
        Test.startTest();
        row.Rating = 'Hot';
        update as user row;
        update as user new Lead(Id = row.Id, Description = 'Follow up');
        Assert.areEqual('Hot', saved(row.Id).Rating, 'Unrelated edit preserves manual rating');
        row.AnnualRevenue = 10000000;
        update as user row;
        Test.stopTest();
        Assert.areEqual('Warm', saved(row.Id).Rating, 'Revenue change overrides manual rating');
    }

    @IsTest
    static void shouldKeepManualRatingAfterConversion() {
        Lead row = prospect('conversion', null, 99);
        insert as user row;
        row.Rating = 'Warm';
        update as user row;
        Database.LeadConvert request = new Database.LeadConvert();
        request.setLeadId(row.Id);
        request.setDoNotCreateOpportunity(true);
        request.setConvertedStatus([
            SELECT MasterLabel FROM LeadStatus WHERE IsConverted = true WITH SYSTEM_MODE
            ORDER BY SortOrder LIMIT 1
        ].MasterLabel);
        Test.startTest();
        Database.LeadConvertResult conversion = Database.convertLead(request);
        Assert.isTrue(conversion.isSuccess(), 'Lead conversion must succeed');
        Database.SaveResult edit = Database.update(
            new Lead(Id = row.Id, NumberOfEmployees = 500), false, AccessLevel.USER_MODE
        );
        Test.stopTest();
        Lead result = saved(row.Id);
        Assert.isTrue(result.IsConverted, 'Expected a converted lead');
        if (!edit.isSuccess()) {
            Assert.areEqual('CANNOT_UPDATE_CONVERTED_LEAD', String.valueOf(edit.getErrors()[0].getStatusCode()),
                'Only the platform converted-lead lock may prevent the edit');
        }
        Assert.areEqual(edit.isSuccess() ? 500 : 99, result.NumberOfEmployees, 'Check edit outcome');
        Assert.areEqual('Warm', result.Rating, 'Converted lead must not be rerated');
    }

    @IsTest
    static void shouldRateEveryLeadAcrossBulkChunks() {
        List<Integer> counts = new List<Integer>{99, 100, 499, 500};
        List<String> ratings = new List<String>{'Cold', 'Warm', 'Warm', 'Hot'};
        List<Lead> leads = new List<Lead>();
        List<String> expected = new List<String>();
        for (Integer i = 0; i < 252; i++) {
            Integer position = Math.mod(i, counts.size());
            Lead row = prospect('bulk ' + i, null, counts[position]);
            row.Rating = ratings[position] == 'Hot' ? 'Cold' : 'Hot';
            leads.add(row);
            expected.add(ratings[position]);
        }
        Test.startTest();
        insert as user leads;
        Assert.areEqual(expected, savedRatings(leads), 'Bulk insert ratings by lead');
        for (Integer i = 0; i < leads.size(); i++) {
            leads[i] = new Lead(Id = leads[i].Id, NumberOfEmployees = expected[i] == 'Hot' ? 99 : 500);
            expected[i] = expected[i] == 'Hot' ? 'Cold' : 'Hot';
        }
        update as user leads;
        Test.stopTest();
        Assert.areEqual(expected, savedRatings(leads), 'Bulk update ratings by lead');
    }

    @IsTest
    static void shouldRejectUnusableCurrencyBeforeRating() {
        Lead row = prospect('currency', null, 100);
        insert as user row;
        Test.startTest();
        Database.SaveResult change = Database.update(
            new Lead(Id = row.Id, CurrencyIsoCode = 'ZZZ', AnnualRevenue = 50000000),
            false, AccessLevel.USER_MODE
        );
        Test.stopTest();
        Assert.isFalse(change.isSuccess(), 'Unconfigured currency must block the save');
        Database.Error error = change.getErrors()[0];
        // Salesforce can reject an unknown ISO code before the before-save Flow runs.
        if (error.getStatusCode() == StatusCode.FIELD_CUSTOM_VALIDATION_EXCEPTION) {
            Assert.isTrue(error.getMessage().contains(
                'Cannot rate this lead. Select a lead currency with a valid exchange rate or ask your administrator to check the rate.'
            ), 'Expected Currency_Error');
        } else {
            Assert.isTrue(error.getFields().contains('CurrencyIsoCode') ||
                String.valueOf(error.getStatusCode()) == 'INVALID_CURRENCY_ISO_CODE', error.getMessage());
        }
        Lead result = saved(row.Id);
        Assert.isNull(result.AnnualRevenue, 'Rejected revenue must not persist');
        Assert.areEqual('Warm', result.Rating, 'Failed update must preserve rating');
    }
}

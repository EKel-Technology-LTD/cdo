@IsTest(testFor='ApexClass:CdoRunReportProbeTest')
private with sharing class CdoRunReportProbeTest {
  @IsTest
  static void shouldTrimPaddedString() {
    String padded = '  Orchard  ';

    Test.startTest();
    String trimmed = padded.trim();
    Test.stopTest();

    Assert.areEqual('Orchard', trimmed, 'Leading and trailing spaces are removed');
  }

  @IsTest
  static void shouldDeduplicateRepeatedStrings() {
    List<String> repeated = new List<String>{ 'alpha', 'beta', 'alpha', 'beta' };

    Test.startTest();
    Set<String> uniqueValues = new Set<String>(repeated);
    Test.stopTest();

    Assert.areEqual(2, uniqueValues.size(), 'Repeated strings count only once');
  }
}

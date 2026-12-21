@IsTest(testFor='ApexClass:CheckWeather,ApexClass:WeatherService' SeeAllData=false)
private with sharing class CheckWeatherTest {
  private static Integer calls;
  private static List<String> observedDates;
  private static final Date FORECAST_DATE = Date.newInstance(2026, 12, 12);
  private with sharing class ForecastMock implements HttpCalloutMock {
    private String mode;
    ForecastMock(String mode) { this.mode = mode; }
    public HttpResponse respond(HttpRequest request) {
      calls++;
      Assert.areEqual('GET', request.getMethod(), 'Read-only HTTP method');
      Assert.isNull(request.getHeader('Authorization'), 'No authorization header');
      Assert.isTrue(request.getEndpoint().startsWith('callout:Weather_Endpoint/v1/forecast?latitude=37.789782764570425&longitude=-122.39723702244089&daily=temperature_2m_min,temperature_2m_max&timezone=America%2FLos_Angeles&start_date='), 'Fixed endpoint, coordinates and timezone');
      String day = request.getEndpoint().substringAfter('start_date=').substringBefore('&');
      observedDates.add(day);
      Assert.isTrue(request.getEndpoint().endsWith('&end_date=' + day), 'Same start/end day');
      if (mode == 'timeout') { throw new CalloutException('test timeout'); }
      HttpResponse response = new HttpResponse();
      response.setStatusCode(200);
      String body = '{"daily_units":{"temperature_2m_min":"°C","temperature_2m_max":"°C"},"daily":{"time":["' + day + '"],"temperature_2m_min":[8.8],"temperature_2m_max":[14.5]}}';
      if (mode == '400') { response.setStatusCode(400); body = '{"reason":"Date <bad> is unavailable"}'; }
      if (mode == '429') { response.setStatusCode(429); }
      if (mode == '500') { response.setStatusCode(500); }
      if (mode == 'mixed' && day == String.valueOf(FORECAST_DATE.addDays(1))) { response.setStatusCode(500); }
      if (mode == 'malformed') { body = '{'; }
      if (mode == 'null') { body = 'null'; }
      if (mode == 'nullValue') { body = body.replace('[8.8]', '[null]'); }
      if (mode == 'misaligned') { body = body.replace('[14.5]', '[14.5,15]'); }
      if (mode == 'mismatch') { body = body.replace(day, '1900-01-01'); }
      if (mode == 'units') { body = body.replace('°C', '°F'); }
      if (mode == 'reversed') { body = body.replace('[8.8]', '[99]'); }
      if (mode == 'stringNumber') { body = body.replace('[8.8]', '["8.8"]'); }
      if (mode == 'missing') { body = '{}'; }
      response.setBody(body);
      return response;
    }
  }
  private static CheckWeather.WeatherRequest input(Date day) {
    CheckWeather.WeatherRequest request = new CheckWeather.WeatherRequest();
    request.dateToCheck = day;
    return request;
  }
  private static void mock(String mode) {
    calls = 0; observedDates = new List<String>();
    Test.setMock(HttpCalloutMock.class, new ForecastMock(mode));
  }
  private static void unavailable(CheckWeather.WeatherResponse response) {
    Assert.isFalse(response.isSuccess, 'Unavailable weather must not signal success');
    Assert.areEqual('WEATHER_UNAVAILABLE', response.errorType, 'Stable failure category');
    Assert.areEqual(response.temperatureDescription, response.errorMessage, 'Return only the safe explanation');
    Assert.isNull(response.minTemperature, 'No fabricated minimum');
    Assert.isNull(response.maxTemperature, 'No fabricated maximum');
    Assert.isTrue(response.temperatureDescription.startsWith('Weather unavailable:'), 'Explicit safe error');
  }
  private static void failedProvider(String mode) {
    mock(mode);
    Test.startTest();
    List<CheckWeather.WeatherResponse> results = CheckWeather.getWeather(new List<CheckWeather.WeatherRequest>{input(FORECAST_DATE)});
    Test.stopTest();
    Assert.areEqual(1, results.size(), 'One result');
    unavailable(results[0]);
    Assert.areEqual(1, calls, 'No automatic retry');
  }
  @IsTest static void successfulForecast() {
    mock('ok');
    Test.startTest();
    CheckWeather.WeatherResponse result = CheckWeather.getWeather(new List<CheckWeather.WeatherRequest>{input(FORECAST_DATE)})[0];
    Test.stopTest();
    Assert.isTrue(result.isSuccess, 'Complete forecast');
    Assert.isNull(result.errorMessage, 'No error on success');
    Assert.isNull(result.errorType, 'No failure category on success');
    Assert.areEqual(8.8, result.minTemperature, 'Minimum C');
    Assert.areEqual(14.5, result.maxTemperature, 'Maximum C');
    Assert.areEqual('Temperatures will be between 8.8°C (47.8°F) and 14.5°C (58.1°F) at Coral Cloud.', result.temperatureDescription, 'Exact sentence and conversion');
    Assert.areEqual(1, calls, 'One real boundary request');
  }
  @IsTest static void nullCollection() {
    Test.startTest();
    List<CheckWeather.WeatherResponse> results = CheckWeather.getWeather(null);
    Test.stopTest();
    Assert.areEqual(0, results.size(), 'Null collection');
  }
  @IsTest static void emptyCollection() {
    Test.startTest();
    List<CheckWeather.WeatherResponse> results = CheckWeather.getWeather(new List<CheckWeather.WeatherRequest>());
    Test.stopTest();
    Assert.areEqual(0, results.size(), 'Empty collection');
  }
  @IsTest static void nullRequest() {
    Test.startTest();
    List<CheckWeather.WeatherResponse> results = CheckWeather.getWeather(new List<CheckWeather.WeatherRequest>{null});
    Test.stopTest();
    Assert.areEqual(1, results.size(), 'Retain invalid entry'); unavailable(results[0]);
  }
  @IsTest static void nullDate() {
    Test.startTest();
    List<CheckWeather.WeatherResponse> results = CheckWeather.getWeather(new List<CheckWeather.WeatherRequest>{input(null)});
    Test.stopTest();
    unavailable(results[0]);
  }
  @IsTest static void nullServiceDate() {
    Test.startTest();
    WeatherService.Weather result = WeatherService.getResortWeather(null);
    Test.stopTest();
    Assert.isNull(result.minTemperatureC, 'Null date cannot produce weather');
    Assert.isTrue(result.description.startsWith('Weather unavailable:'), 'Safe error');
  }
  @IsTest static void bulkOrderedMixed() {
    mock('mixed');
    List<CheckWeather.WeatherRequest> requests = new List<CheckWeather.WeatherRequest>();
    for (Integer i=0; i<251; i++) { requests.add(input(FORECAST_DATE.addDays(Math.mod(i, 3)))); }
    Test.startTest();
    List<CheckWeather.WeatherResponse> results = CheckWeather.getWeather(requests);
    Test.stopTest();
    Assert.areEqual(251, results.size(), 'Every input retained');
    Assert.areEqual(3, calls, 'Deduplicate dates including failures');
    for (Integer i=0; i<251; i++) {
      if (Math.mod(i, 3)==1) { unavailable(results[i]); }
      else { Assert.areEqual(8.8, results[i].minTemperature, 'Order preserved'); }
    }
  }
  @IsTest static void tenDateCap() {
    mock('ok');
    List<CheckWeather.WeatherRequest> requests = new List<CheckWeather.WeatherRequest>();
    for (Integer i=0; i<12; i++) { requests.add(input(FORECAST_DATE.addDays(i))); }
    Test.startTest();
    List<CheckWeather.WeatherResponse> results = CheckWeather.getWeather(requests);
    Test.stopTest();
    Assert.areEqual(12, results.size(), 'Excess inputs retained');
    Assert.areEqual(10, calls, 'Ten-call cap');
    unavailable(results[10]); unavailable(results[11]);
  }
  @IsTest static void exhaustedTimeBudget() {
    mock('ok'); WeatherService.deadlineOverride = 0;
    Test.startTest();
    List<CheckWeather.WeatherResponse> results = CheckWeather.getWeather(new List<CheckWeather.WeatherRequest>{input(FORECAST_DATE)});
    Test.stopTest();
    unavailable(results[0]); Assert.areEqual(0, calls, 'No call without timeout headroom');
  }
  @IsTest static void serviceExhaustedTimeBudget() {
    mock('ok'); WeatherService.deadlineOverride = 0;
    Test.startTest();
    WeatherService.Weather result = WeatherService.getResortWeather(Datetime.newInstanceGmt(FORECAST_DATE, Time.newInstance(0,0,0,0)));
    Test.stopTest();
    Assert.isNull(result.minTemperatureC, 'No result after deadline'); Assert.areEqual(0, calls, 'No HTTP after deadline');
  }
  @IsTest static void noCrossInvocationCache() {
    mock('ok');
    Test.startTest();
    CheckWeather.getWeather(new List<CheckWeather.WeatherRequest>{input(FORECAST_DATE)});
    CheckWeather.getWeather(new List<CheckWeather.WeatherRequest>{input(FORECAST_DATE)});
    Test.stopTest();
    Assert.areEqual(2, calls, 'Fresh result in each invocation');
  }
  @IsTest static void leapDayCarrier() {
    mock('ok');
    Test.startTest();
    WeatherService.Weather result = WeatherService.getResortWeather(Datetime.newInstanceGmt(2028,2,29,0,0,0));
    Test.stopTest();
    Assert.areEqual(8.8, result.minTemperatureC, 'Leap-day data retained');
    Assert.areEqual(new List<String>{'2028-02-29'}, observedDates, 'No leap-day or year shift');
  }
  @IsTest static void provider_400() { failedProvider('400'); }
  @IsTest static void provider_429() { failedProvider('429'); }
  @IsTest static void provider_500() { failedProvider('500'); }
  @IsTest static void provider_timeout() { failedProvider('timeout'); }
  @IsTest static void provider_malformed() { failedProvider('malformed'); }
  @IsTest static void provider_null() { failedProvider('null'); }
  @IsTest static void provider_nullValue() { failedProvider('nullValue'); }
  @IsTest static void provider_misaligned() { failedProvider('misaligned'); }
  @IsTest static void provider_mismatch() { failedProvider('mismatch'); }
  @IsTest static void provider_units() { failedProvider('units'); }
  @IsTest static void provider_reversed() { failedProvider('reversed'); }
  @IsTest static void provider_stringNumber() { failedProvider('stringNumber'); }
  @IsTest static void provider_missing() { failedProvider('missing'); }

  @IsTest static void crossYearCarrier() {
    mock('ok');
    Test.startTest();
    List<CheckWeather.WeatherResponse> results = CheckWeather.getWeather(new List<CheckWeather.WeatherRequest>{input(Date.newInstance(2027,1,1)), input(Date.newInstance(2025,12,31))});
    Test.stopTest();
    Assert.areEqual(new List<String>{'2027-01-01','2025-12-31'}, observedDates, 'No current-year substitution');
    Assert.areEqual(2, results.size(), 'Both dates returned');
  }
  @IsTest static void boundedSafeReason() {
    mock('400');
    Test.startTest();
    CheckWeather.WeatherResponse result = CheckWeather.getWeather(new List<CheckWeather.WeatherRequest>{input(FORECAST_DATE)})[0];
    Test.stopTest();
    unavailable(result);
    Assert.areEqual('Weather unavailable: Provider reports: Date bad is unavailable', result.temperatureDescription, 'Provider reason sanitized');
  }

  @IsTest static void exhaustedCalloutBudget() {
    Test.startTest();
    Boolean exhausted = WeatherService.budgetFits(100, 100, 100, 20000L, 5000);
    Boolean remaining = WeatherService.budgetFits(99, 100, 99, 20000L, 5000);
    Boolean unknownPrior = WeatherService.budgetFits(1, 100, 0, 20000L, 5000);
    Test.stopTest();
    Assert.isFalse(exhausted, 'No call beyond governor count');
    Assert.isTrue(remaining, 'Remaining count and time permit a call');
    Assert.isFalse(unknownPrior, 'Unknown prior callout time cannot be assumed available');
  }
  @IsTest static void insufficientTimeOrCpu() {
    Test.startTest();
    Boolean shortTime = WeatherService.budgetFits(0, 100, 0, 10000L, 5000);
    Boolean shortCpu = WeatherService.budgetFits(0, 100, 0, 20000L, 500);
    Test.stopTest();
    Assert.isFalse(shortTime, 'Reserve complete HTTP timeout');
    Assert.isFalse(shortCpu, 'Reserve response-processing CPU');
  }
}

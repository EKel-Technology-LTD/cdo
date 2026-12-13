/** Retrieves and validates the resort's daily forecast without changing business data. */
public with sharing class WeatherService {
  private static final Integer TIMEOUT_MS = 10000;
  private static final Integer MAX_BODY = 65536;
  private static final Long DEADLINE = Datetime.now().getTime() + 110000;
  private static Integer ownedCallouts = 0;
  @TestVisible private static Long deadlineOverride;

  /** Daily extrema and the guest-facing result. */
  public with sharing class Weather {
    public Decimal minTemperatureC;
    public Decimal minTemperatureF;
    public Decimal maxTemperatureC;
    public Decimal maxTemperatureF;
    public String description;
  }

  /** @param dateToCheck UTC date carrier. @return Validated forecast or unavailable result. */
  public static Weather getResortWeather(Datetime dateToCheck) {
    if (dateToCheck == null) {
      return unavailable('Please provide an exact date.');
    }
    if (!hasCalloutBudget()) {
      return unavailable('The request budget is exhausted. Please try again later.');
    }
    String day = String.valueOf(dateToCheck.dateGmt());
    HttpRequest request = new HttpRequest();
    request.setMethod('GET');
    request.setTimeout(TIMEOUT_MS);
    request.setEndpoint('callout:Weather_Endpoint/v1/forecast?latitude=37.789782764570425' +
      '&longitude=-122.39723702244089&daily=temperature_2m_min,temperature_2m_max' +
      '&timezone=America%2FLos_Angeles&start_date=' + day + '&end_date=' + day);
    HttpResponse response;
    try {
      ownedCallouts++;
      response = new Http().send(request);
    } catch (CalloutException failure) {
      return unavailable('The weather provider could not be reached. Please try again later.');
    }
    if (response.getStatusCode() == 400) {
      return unavailable(safeReason(response.getBody()));
    }
    if (response.getStatusCode() != 200) {
      return unavailable('The weather provider is temporarily unavailable.');
    }
    return parseWeather(response.getBody(), day);
  }

  /** @return Whether another bounded request fits this transaction. */
  public static Boolean hasCalloutBudget() {
    // Apex exposes no elapsed-callout timer; decline when another caller has spent an unknown budget.
    Long deadline = DEADLINE;
    if (Test.isRunningTest() && deadlineOverride != null) {
      deadline = deadlineOverride;
    }
    return budgetFits(Limits.getCallouts(), Limits.getLimitCallouts(), ownedCallouts,
      deadline - Datetime.now().getTime(), Limits.getLimitCpuTime() - Limits.getCpuTime());
  }

  @TestVisible
  private static Boolean budgetFits(Integer usedCalls, Integer limitCalls, Integer knownCalls, Long remainingMs, Integer remainingCpu) {
    return usedCalls <= knownCalls && usedCalls < limitCalls && remainingMs > TIMEOUT_MS && remainingCpu > 500;
  }

  /** @param reason Safe explanation. @return Unavailable result with no temperatures. */
  public static Weather unavailable(String reason) {
    Weather result = new Weather();
    result.description = 'Weather unavailable: ' + reason;
    return result;
  }

  private static Weather parseWeather(String body, String day) {
    if (String.isBlank(body) || body.length() > MAX_BODY) {
      return unavailable('The weather provider returned invalid data.');
    }
    try {
      Map<String, Object> root = (Map<String, Object>) JSON.deserializeUntyped(body);
      Map<String, Object> daily = (Map<String, Object>) root.get('daily');
      Map<String, Object> units = (Map<String, Object>) root.get('daily_units');
      if (daily == null || units == null || units.get('temperature_2m_min') != '°C' ||
          units.get('temperature_2m_max') != '°C') {
        return unavailable('The weather provider returned invalid temperature units.');
      }
      List<Object> dates = (List<Object>) daily.get('time');
      List<Object> minima = (List<Object>) daily.get('temperature_2m_min');
      List<Object> maxima = (List<Object>) daily.get('temperature_2m_max');
      if (dates == null || minima == null || maxima == null || dates.size() != 1 ||
          minima.size() != 1 || maxima.size() != 1 || dates[0] != day ||
          !isNumber(minima[0]) || !isNumber(maxima[0])) {
        return unavailable('The requested day has no complete weather data.');
      }
      Decimal minC = Decimal.valueOf(String.valueOf(minima[0]));
      Decimal maxC = Decimal.valueOf(String.valueOf(maxima[0]));
      if (minC > maxC) {
        return unavailable('The weather provider returned inconsistent temperatures.');
      }
      return temperatures(minC, maxC);
    } catch (JSONException failure) {
      return unavailable('The weather provider returned invalid data.');
    } catch (TypeException failure) {
      return unavailable('The weather provider returned invalid data.');
    } catch (NullPointerException failure) {
      return unavailable('The weather provider returned incomplete data.');
    }
  }

  private static Boolean isNumber(Object value) {
    return value instanceof Decimal || value instanceof Integer || value instanceof Long || value instanceof Double;
  }

  private static Weather temperatures(Decimal minC, Decimal maxC) {
    Weather result = new Weather();
    result.minTemperatureC = minC;
    result.maxTemperatureC = maxC;
    result.minTemperatureF = (minC * 9 / 5 + 32).setScale(1);
    result.maxTemperatureF = (maxC * 9 / 5 + 32).setScale(1);
    result.description = 'Temperatures will be between ' + minC + '°C (' + result.minTemperatureF +
      '°F) and ' + maxC + '°C (' + result.maxTemperatureF + '°F) at Coral Cloud.';
    return result;
  }

  private static String safeReason(String body) {
    String fallback = 'The requested date is outside the provider range or is not available.';
    if (String.isBlank(body) || body.length() > MAX_BODY) {
      return fallback;
    }
    try {
      Map<String, Object> error = (Map<String, Object>) JSON.deserializeUntyped(body);
      Object raw = error.get('reason');
      if (!(raw instanceof String)) {
        return fallback;
      }
      String reason = ((String) raw).replaceAll('[^A-Za-z0-9 .,():_/-]', '').trim();
      return String.isBlank(reason) ? fallback : 'Provider reports: ' + reason.left(200);
    } catch (JSONException failure) {
      return fallback;
    } catch (TypeException failure) {
      return fallback;
    } catch (NullPointerException failure) {
      return fallback;
    }
  }
}

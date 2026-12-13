/** Collection-safe invocable weather action for Coral Cloud Resorts. */
public with sharing class CheckWeather {
  private static final Integer MAX_DATES = 10;
  public with sharing class WeatherRequest {
    @InvocableVariable(required=true description='Date for which we want to check the temperature. The variable needs to be an Apex Date type with format yyyy-MM-dd.')
    public Date dateToCheck;
  }
  public with sharing class WeatherResponse {
    @InvocableVariable(description='Minimum temperature in Celsius at Coral Cloud Resorts location for the provided date')
    public Decimal minTemperature;
    @InvocableVariable(description='Maximum temperature in Celsius at Coral Cloud Resorts location for the provided date')
    public Decimal maxTemperature;
    @InvocableVariable(description='Description of temperatures at Coral Cloud Resorts location for the provided date')
    public String temperatureDescription;
  }

  /** @param requests Dates in caller order. @return One result for each input. */
  @InvocableMethod(label='Check Weather' description='Check weather at Coral Cloud Resorts at a specific date' callout=true)
  public static List<WeatherResponse> getWeather(List<WeatherRequest> requests) {
    List<WeatherResponse> responses = new List<WeatherResponse>();
    if (requests == null || requests.isEmpty()) {
      return responses;
    }
    Map<Date, WeatherService.Weather> resultsByDate = new Map<Date, WeatherService.Weather>();
    Integer attempted = 0;
    for (WeatherRequest request : requests) {
      WeatherService.Weather weather;
      if (request == null || request.dateToCheck == null) {
        weather = WeatherService.unavailable('Please provide an exact date.');
      } else if (resultsByDate.containsKey(request.dateToCheck)) {
        weather = resultsByDate.get(request.dateToCheck);
      } else {
        if (attempted >= MAX_DATES || !WeatherService.hasCalloutBudget()) {
          weather = WeatherService.unavailable('The request budget is exhausted. Please try again later.');
        } else {
          attempted++;
          weather = WeatherService.getResortWeather(Datetime.newInstanceGmt(request.dateToCheck, Time.newInstance(0, 0, 0, 0)));
        }
        resultsByDate.put(request.dateToCheck, weather);
      }
      WeatherResponse response = new WeatherResponse();
      response.minTemperature = weather.minTemperatureC;
      response.maxTemperature = weather.maxTemperatureC;
      response.temperatureDescription = weather.description;
      responses.add(response);
    }
    return responses;
  }
}

/** Collection-safe invocable weather action for Coral Cloud Resorts. */
public with sharing class CheckWeather {
  private static final Integer MAX_DATES = 10;
  /** One resort-local calendar day. */
  public with sharing class WeatherRequest {
    @InvocableVariable(label='Date to Check' required=true description='Date for which we want to check the temperature. The variable needs to be an Apex Date type with format yyyy-MM-dd.')
    public Date dateToCheck;
  }
  /** Unavailable results carry an error instead of temperatures. */
  public with sharing class WeatherResponse {
    @InvocableVariable(label='Success' description='Both daily temperatures are available.')
    public Boolean isSuccess;
    @InvocableVariable(label='Error Message' description='Safe explanation when weather is unavailable.')
    public String errorMessage;
    @InvocableVariable(label='Error Type' description='Failure category for branching in Flow.')
    public String errorType;
    @InvocableVariable(label='Minimum Temperature (Celsius)' description='Minimum temperature in Celsius at Coral Cloud Resorts location for the provided date')
    public Decimal minTemperature;
    @InvocableVariable(label='Maximum Temperature (Celsius)' description='Maximum temperature in Celsius at Coral Cloud Resorts location for the provided date')
    public Decimal maxTemperature;
    @InvocableVariable(label='Temperature Description' description='Description of temperatures at Coral Cloud Resorts location for the provided date')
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
      response.isSuccess = response.minTemperature != null && response.maxTemperature != null;
      response.errorMessage = response.isSuccess ? null : weather.description;
      response.errorType = response.isSuccess ? null : 'WEATHER_UNAVAILABLE';
      responses.add(response);
    }
    return responses;
  }
}

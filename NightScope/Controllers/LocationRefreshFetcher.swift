import Foundation

/// 観測地変更時に並行して取得した計算結果と外部データ。星空指数はまだ含まない。
struct LocationRefreshResults {
    let nightSummary: NightSummary
    let upcomingNights: [NightSummary]
    let weatherResult: WeatherFetchResult
    let lightPollutionResult: LightPollutionService.FetchResult
}

/// 観測地変更時の取得結果のうち、通信を伴わない分。
struct LocalLocationRefreshResults {
    let nightSummary: NightSummary
    let upcomingNights: [NightSummary]
    let lightPollutionResult: LightPollutionService.FetchResult
}

/// 観測地変更時に、当夜・予報の計算と天気・光害の取得を並行して行う。
/// 取得だけを担い、画面状態への反映は AppController が行う。
@MainActor
final class LocationRefreshFetcher {
    private let calculationService: NightCalculating
    private let weatherService: any WeatherProviding
    private let lightPollutionService: LightPollutionService

    init(
        calculationService: NightCalculating,
        weatherService: any WeatherProviding,
        lightPollutionService: LightPollutionService
    ) {
        self.calculationService = calculationService
        self.weatherService = weatherService
        self.lightPollutionService = lightPollutionService
    }

    func fetch(
        for request: AppController.LocationRefreshRequest,
        timeZone: TimeZone
    ) async -> LocationRefreshResults {
        async let localTask = fetchLocal(for: request, timeZone: timeZone)
        async let weatherTask = fetchWeather(for: request, timeZone: timeZone)
        let (local, weather) = await (localTask, weatherTask)
        return LocationRefreshResults(
            nightSummary: local.nightSummary,
            upcomingNights: local.upcomingNights,
            weatherResult: weather,
            lightPollutionResult: local.lightPollutionResult
        )
    }

    /// 通信を伴わない分（当夜・予報の計算と光害）だけを取得する。天気を待たずに先に表示へ出すために使う。
    func fetchLocal(
        for request: AppController.LocationRefreshRequest,
        timeZone: TimeZone
    ) async -> LocalLocationRefreshResults {
        async let summaryTask = calculationService.calculateNightSummary(
            date: request.selectedDate,
            location: request.coordinate,
            timeZone: timeZone
        )
        async let upcomingTask = calculationService.calculateUpcomingNights(
            from: request.upcomingStartDate ?? ObservationTimeZone.startOfDay(for: Date(), timeZone: timeZone),
            location: request.coordinate,
            timeZone: timeZone,
            days: ForecastConfiguration.upcomingNightCount
        )
        async let lightPollutionTask = lightPollutionService.fetchSnapshot(
            latitude: request.coordinate.latitude,
            longitude: request.coordinate.longitude
        )

        return await LocalLocationRefreshResults(
            nightSummary: summaryTask,
            upcomingNights: upcomingTask,
            lightPollutionResult: lightPollutionTask
        )
    }

    func fetchWeather(
        for request: AppController.LocationRefreshRequest,
        timeZone: TimeZone
    ) async -> WeatherFetchResult {
        await weatherService.fetchWeatherSnapshot(
            latitude: request.coordinate.latitude,
            longitude: request.coordinate.longitude,
            timeZone: timeZone
        )
    }
}

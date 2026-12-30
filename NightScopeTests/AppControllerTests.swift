import XCTest
import CoreLocation
import MapKit
@testable import NightScope

@MainActor
final class AppControllerTests: XCTestCase {
    final class InMemoryLocationStorage: LocationStorage {
        var latitude: Double?
        var longitude: Double?
        var name: String?
        var timeZoneIdentifier: String?
    }

    struct NoopLocationSearchService: LocationSearchServicing {
        func search(query: String) async throws -> [MKMapItem] { [] }
    }

    actor FixedLocationNameResolver: LocationNameResolving {
        let details: ResolvedLocationDetails

        init(details: ResolvedLocationDetails) {
            self.details = details
        }

        func resolveDetails(for coordinate: CLLocationCoordinate2D) async -> ResolvedLocationDetails {
            details
        }
    }

    final class CalculationInvocationRecorder: @unchecked Sendable {
        private let lock = NSLock()
        private var invokedDates: [Date] = []

        /// 記録後の呼び出し回数を返す。
        @discardableResult
        func record(_ date: Date) -> Int {
            lock.lock()
            defer { lock.unlock() }
            invokedDates.append(date)
            return invokedDates.count
        }

        var count: Int {
            lock.lock()
            defer { lock.unlock() }
            return invokedDates.count
        }

        var dates: [Date] {
            lock.lock()
            defer { lock.unlock() }
            return invokedDates
        }
    }

    /// 計算の途中から外側のタスクを取り消すための入れ物。スレッドを止めずに取り消しの順序を固定する。
    final class TaskCancellationBox: @unchecked Sendable {
        private let lock = NSLock()
        private var task: Task<[NightSummary], Never>?

        func set(_ task: Task<[NightSummary], Never>) {
            lock.lock()
            self.task = task
            lock.unlock()
        }

        func cancel() {
            lock.lock()
            let task = task
            lock.unlock()
            task?.cancel()
        }
    }

    /// ジョブを 1 本のキューで順に実行するタスクエグゼキュータ。
    /// タスクグループが子タスクをすべて登録し終えてから、最初の子タスクが走る順序を固定するために使う。
    final class SerialTaskExecutor: TaskExecutor, @unchecked Sendable {
        private let queue = DispatchQueue(label: "AppControllerTests.SerialTaskExecutor")

        func enqueue(_ job: consuming ExecutorJob) {
            let job = UnownedJob(job)
            queue.async {
                job.runSynchronously(on: self.asUnownedTaskExecutor())
            }
        }
    }

    /// 呼ばれた計算を再開するまで保留するサービス。スレッドは止めず、continuation で待たせる。
    final class ControlledNightCalculationService: NightCalculating, @unchecked Sendable {
        struct Request {
            let date: Date
            let location: CLLocationCoordinate2D
            let timeZone: TimeZone
        }

        private let lock = NSLock()
        private var pendingSummaries: [(Request, CheckedContinuation<NightSummary, Never>)] = []
        private var pendingUpcoming: [(Request, CheckedContinuation<[NightSummary], Never>)] = []

        var pendingSummaryRequests: [Request] {
            lock.lock()
            defer { lock.unlock() }
            return pendingSummaries.map(\.0)
        }

        var pendingUpcomingRequests: [Request] {
            lock.lock()
            defer { lock.unlock() }
            return pendingUpcoming.map(\.0)
        }

        func calculateNightSummary(
            date: Date,
            location: CLLocationCoordinate2D,
            timeZone: TimeZone
        ) async -> NightSummary {
            await withCheckedContinuation { continuation in
                lock.lock()
                pendingSummaries.append((Request(date: date, location: location, timeZone: timeZone), continuation))
                lock.unlock()
            }
        }

        func calculateUpcomingNights(
            from date: Date,
            location: CLLocationCoordinate2D,
            timeZone: TimeZone,
            days: Int
        ) async -> [NightSummary] {
            await withCheckedContinuation { continuation in
                lock.lock()
                pendingUpcoming.append((Request(date: date, location: location, timeZone: timeZone), continuation))
                lock.unlock()
            }
        }

        /// 保留中の計算をすべて、依頼された観測地・タイムゾーンの結果で再開する。
        func resumeAll() {
            lock.lock()
            let summaries = pendingSummaries
            let upcoming = pendingUpcoming
            pendingSummaries = []
            pendingUpcoming = []
            lock.unlock()
            for (request, continuation) in summaries {
                continuation.resume(returning: Self.makeNightSummary(for: request))
            }
            for (request, continuation) in upcoming {
                continuation.resume(returning: [Self.makeNightSummary(for: request)])
            }
        }

        private static func makeNightSummary(for request: Request) -> NightSummary {
            NightSummary(
                date: ObservationTimeZone.startOfDay(for: request.date, timeZone: request.timeZone),
                location: request.location,
                events: [],
                viewingWindows: [],
                moonPhaseAtMidnight: 0,
                timeZoneIdentifier: request.timeZone.identifier
            )
        }
    }

    actor RequestedDaysNightCalculationService: NightCalculating {
        private var requestedUpcomingDays: [Int] = []

        func calculateNightSummary(
            date: Date,
            location: CLLocationCoordinate2D,
            timeZone: TimeZone
        ) async -> NightSummary {
            Self.makeNightSummary(date: date, location: location, timeZone: timeZone)
        }

        func calculateUpcomingNights(
            from date: Date,
            location: CLLocationCoordinate2D,
            timeZone: TimeZone,
            days: Int
        ) async -> [NightSummary] {
            requestedUpcomingDays.append(days)
            let calendar = ObservationTimeZone.gregorianCalendar(timeZone: timeZone)
            let startDate = calendar.startOfDay(for: date)
            return (0..<days).map { offset in
                let targetDate = calendar.date(byAdding: .day, value: offset, to: startDate) ?? startDate
                return Self.makeNightSummary(date: targetDate, location: location, timeZone: timeZone)
            }
        }

        func lastRequestedUpcomingDays() -> Int? {
            requestedUpcomingDays.last
        }

        private static func makeNightSummary(
            date: Date,
            location: CLLocationCoordinate2D,
            timeZone: TimeZone
        ) -> NightSummary {
            let eventDate = ObservationTimeZone.gregorianCalendar(timeZone: timeZone).date(
                byAdding: .hour,
                value: 21,
                to: date
            ) ?? date
            let event = AstroEvent(
                date: eventDate,
                galacticCenterAltitude: 28,
                galacticCenterAzimuth: 190,
                sunAltitude: -22,
                moonAltitude: -8,
                moonPhase: 0.12
            )
            let window = ViewingWindow(
                start: eventDate,
                end: eventDate.addingTimeInterval(90 * 60),
                peakTime: eventDate.addingTimeInterval(45 * 60),
                peakAltitude: 32,
                peakAzimuth: 200
            )
            return NightSummary(
                date: date,
                location: location,
                events: [event],
                viewingWindows: [window],
                moonPhaseAtMidnight: 0.12,
                timeZoneIdentifier: timeZone.identifier
            )
        }
    }

    override func tearDown() {
        super.tearDown()
    }

    func test_init_usesLaunchDateAndIgnoresPersistedSelectedDate() {
        let key = "selectedDate"
        let userDefaults = UserDefaults.standard
        let originalValue = userDefaults.object(forKey: key)
        let sentinelDate = Date(timeIntervalSince1970: 123_456_789)
        userDefaults.set(sentinelDate.timeIntervalSince1970, forKey: key)
        defer {
            if let originalValue {
                userDefaults.set(originalValue, forKey: key)
            } else {
                userDefaults.removeObject(forKey: key)
            }
        }

        let storage = InMemoryLocationStorage()
        storage.timeZoneIdentifier = TimeZone.current.identifier
        let locationController = LocationController(
            storage: storage,
            searchService: NoopLocationSearchService(),
            locationNameResolver: FixedLocationNameResolver(
                details: ResolvedLocationDetails(name: "東京", timeZoneIdentifier: TimeZone.current.identifier)
            )
        )
        let selectedTimeZone = locationController.selectedTimeZone
        // 深夜〜明け方は前夜が「今日」になるため、夜が始まった後の時刻に固定して暦日と観測日を一致させる。
        let launchDate = ObservationTimeZone.gregorianCalendar(timeZone: selectedTimeZone).date(
            from: DateComponents(year: 2026, month: 8, day: 12, hour: 21)
        )!
        let appController = AppController(
            locationController: locationController,
            calculationService: MockNightCalculationService(),
            now: { launchDate }
        )

        XCTAssertTrue(ObservationTimeZone.isDateInToday(
            appController.selectedDate,
            timeZone: selectedTimeZone,
            referenceDate: launchDate
        ))
        XCTAssertFalse(ObservationTimeZone.isDate(
            appController.selectedDate,
            inSameDayAs: sentinelDate,
            timeZone: selectedTimeZone
        ))
        XCTAssertEqual(userDefaults.double(forKey: key), sentinelDate.timeIntervalSince1970)
    }

    private func makeNightSummary(
        date: Date,
        timeZoneIdentifier: String = TimeZone.current.identifier
    ) -> NightSummary {
        let location = CLLocationCoordinate2D(latitude: 35.6762, longitude: 139.6503)
        let eventDate = Calendar.current.date(byAdding: .hour, value: 21, to: date) ?? date
        let event = AstroEvent(
            date: eventDate,
            galacticCenterAltitude: 28,
            galacticCenterAzimuth: 190,
            sunAltitude: -22,
            moonAltitude: -8,
            moonPhase: 0.12
        )
        let window = ViewingWindow(
            start: eventDate,
            end: eventDate.addingTimeInterval(90 * 60),
            peakTime: eventDate.addingTimeInterval(45 * 60),
            peakAltitude: 32,
            peakAzimuth: 200
        )
        return NightSummary(
            date: date,
            location: location,
            events: [event],
            viewingWindows: [window],
            moonPhaseAtMidnight: 0.12,
            timeZoneIdentifier: timeZoneIdentifier
        )
    }

    private func makeWeatherSummary(date: Date) -> DayWeatherSummary {
        let eventDate = Calendar.current.date(byAdding: .hour, value: 21, to: date) ?? date
        let hourStart = Calendar.current.dateInterval(of: .hour, for: eventDate)?.start ?? eventDate
        let hourly = HourlyWeather(
            date: hourStart,
            temperatureCelsius: 12,
            cloudCoverPercent: 15,
            precipitationMM: 0,
            windSpeedKmh: 5,
            humidityPercent: 40,
            dewpointCelsius: 2,
            weatherCode: 0,
            visibilityMeters: 20000,
            windGustsKmh: 10,
            windSpeedKmh500hpa: 20
        )
        return DayWeatherSummary(date: date, nighttimeHours: [hourly])
    }

    private func waitUntil(
        timeout: TimeInterval = 1.0,
        file: StaticString = #filePath,
        line: UInt = #line,
        condition: @escaping @MainActor () -> Bool
    ) async {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() {
                return
            }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTFail("条件を満たすまでにタイムアウトしました", file: file, line: line)
    }

    private func makeMockWeatherService(
        handler: @escaping (URLRequest) throws -> (HTTPURLResponse, Data)
    ) -> WeatherKitService {
        // WeatherKitService は WeatherKit フレームワークを使用するため URLSession モックは不要。
        // テスト環境では WeatherKit API 呼び出しはエラーになるが、天気以外の挙動をテストするため問題ない。
        return WeatherKitService()
    }

    private func makeTwoByTwoLightPollutionGrid(
        southWestBrightness: Double = 0.001,
        southEastBrightness: Double = 0.001,
        northWestBrightness: Double,
        northEastBrightness: Double
    ) -> BortleGridData? {
        var data = Data()
        data.append(contentsOf: [0x42, 0x4F, 0x52, 0x54])

        var version = Int32(1).littleEndian
        data.append(contentsOf: withUnsafeBytes(of: &version) { Array($0) })

        var latCells = Int32(2).littleEndian
        data.append(contentsOf: withUnsafeBytes(of: &latCells) { Array($0) })

        var lonCells = Int32(2).littleEndian
        data.append(contentsOf: withUnsafeBytes(of: &lonCells) { Array($0) })

        for brightness in [
            Float(southWestBrightness),
            Float(southEastBrightness),
            Float(northWestBrightness),
            Float(northEastBrightness)
        ] {
            var value = brightness.bitPattern.littleEndian
            data.append(contentsOf: withUnsafeBytes(of: &value) { Array($0) })
        }

        return BortleGridData(data: data)
    }

    func test_recalculate_latestTaskWinsAfterCancellation() async {
        let calendar = Calendar.current
        let firstDate = calendar.startOfDay(for: Date())
        let secondDate = calendar.date(byAdding: .day, value: 1, to: firstDate) ?? firstDate

        let mockCalculationService = MockNightCalculationService()
        await mockCalculationService.enqueueNightSummary(makeNightSummary(date: firstDate), delayMilliseconds: 250)
        await mockCalculationService.enqueueNightSummary(makeNightSummary(date: secondDate), delayMilliseconds: 0)

        let appController = AppController(locationController: makeTokyoLocationController(), calculationService: mockCalculationService)

        appController.selectedDate = firstDate
        appController.recalculate()

        appController.selectedDate = secondDate
        appController.recalculate()

        await waitUntil {
            appController.nightSummary?.date == secondDate && appController.isCalculating == false
        }

        // 先行タスクが遅れて戻ってきても上書きされないことを確認
        try? await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertEqual(appController.nightSummary?.date, secondDate)
    }

    func test_recalculateUpcoming_buildsIndexesForAllNights() async {
        let mockCalculationService = MockNightCalculationService()
        let appController = AppController(locationController: makeTokyoLocationController(), calculationService: mockCalculationService)
        let timeZone = appController.locationController.selectedTimeZone
        let calendar = ObservationTimeZone.gregorianCalendar(timeZone: timeZone)
        let baseDate = calendar.startOfDay(for: Date())
        let nextDate = calendar.date(byAdding: .day, value: 1, to: baseDate) ?? baseDate
        await mockCalculationService.enqueueUpcomingNights([
            makeNightSummary(date: baseDate, timeZoneIdentifier: timeZone.identifier),
            makeNightSummary(date: nextDate, timeZoneIdentifier: timeZone.identifier)
        ])

        appController.recalculateUpcoming()

        await waitUntil {
            appController.upcomingNights.count == 2 && appController.upcomingIndexes.count == 2
        }

        XCTAssertEqual(appController.upcomingIndexes.count, 2)
    }

    func test_weatherPublisherUpdate_recomputesUpcomingIndexes() async {
        let mockCalculationService = MockNightCalculationService()
        let weatherService = WeatherKitService()
        let appController = AppController(locationController: makeTokyoLocationController(), weatherService: weatherService, calculationService: mockCalculationService)
        let selectedTimeZone = appController.locationController.selectedTimeZone
        let baseDate = ObservationTimeZone.startOfDay(for: Date(), timeZone: selectedTimeZone)
        let night = makeNightSummary(date: baseDate, timeZoneIdentifier: selectedTimeZone.identifier)

        appController.upcomingNights = [night]
        appController.recomputeUpcomingIndexes()

        let dayKey = ObservationTimeZone.startOfDay(for: night.date, timeZone: selectedTimeZone)
        XCTAssertEqual(appController.upcomingIndexes[dayKey]?.hasWeatherData, false)

        let weatherSummary = makeWeatherSummary(date: night.date)
        weatherService.weatherByDate = [
            appController.weatherService.dateKey(night.date, timeZone: selectedTimeZone): weatherSummary
        ]

        await waitUntil {
            appController.upcomingIndexes[dayKey]?.hasWeatherData == true
        }

        XCTAssertEqual(appController.upcomingIndexes[dayKey]?.hasWeatherData, true)
    }

    // NOTE: test_refreshExternalData_skipsStaleLightPollutionAfterLocationChangesMidRefresh was removed.
    // That test relied on a URLSession mock with a 0.2 s Thread.sleep to hold the weather fetch in-flight
    // while the location was changed 50 ms later.  WeatherKitService does not use URLSession, so the
    // handler is ignored; WeatherKit fails immediately in the test environment (no entitlement), and the
    // race window no longer exists.  Weather and light pollution are now fetched concurrently; stale results
    // are discarded by each service's generation counter, bumped in prepareForLocationChange().

    func test_locationChange_keepsNineUpcomingNights() async {
        let tokyo = CLLocationCoordinate2D(latitude: 35.6762, longitude: 139.6503)
        let losAngeles = CLLocationCoordinate2D(latitude: 34.0522, longitude: -118.2437)
        let tokyoTimeZone = TestTimeZones.tokyo
        let losAngelesTimeZone = TimeZone(identifier: "America/Los_Angeles")!
        let storage = InMemoryLocationStorage()
        storage.latitude = tokyo.latitude
        storage.longitude = tokyo.longitude
        storage.name = "東京"
        storage.timeZoneIdentifier = tokyoTimeZone.identifier

        let locationController = LocationController(
            storage: storage,
            searchService: NoopLocationSearchService(),
            locationNameResolver: FixedLocationNameResolver(
                details: ResolvedLocationDetails(name: "ロサンゼルス", timeZoneIdentifier: losAngelesTimeZone.identifier)
            )
        )
        let calculationService = RequestedDaysNightCalculationService()
        let weatherService = makeMockWeatherService { request in
            let url = try XCTUnwrap(request.url)
            let response = try XCTUnwrap(
                HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)
            )
            return (response, Data(#"{"properties":{"timeseries":[]}}"#.utf8))
        }
        let lightPollutionService = LightPollutionService(
            gridData: makeTwoByTwoLightPollutionGrid(
                northWestBrightness: 0.0172,
                northEastBrightness: 0.172
            )
        )
        let appController = AppController(
            locationController: locationController,
            weatherService: weatherService,
            lightPollutionService: lightPollutionService,
            calculationService: calculationService
        )

        locationController.selectCoordinate(losAngeles)

        await waitUntil(timeout: 2.0) {
            locationController.selectedTimeZone.identifier == losAngelesTimeZone.identifier
                && appController.isUpcomingLoading == false
                && appController.upcomingNights.count == 9
        }

        let requestedUpcomingDays = await calculationService.lastRequestedUpcomingDays()
        XCTAssertEqual(requestedUpcomingDays, 9)
        XCTAssertEqual(appController.upcomingNights.count, 9)
        XCTAssertEqual(appController.upcomingIndexes.count, 9)
    }

    func test_makeStarGazingIndex_usesProvidedWeatherSnapshotAndTimeZone() {
        let appController = AppController(locationController: makeTokyoLocationController(), calculationService: MockNightCalculationService())
        let tokyo = TestTimeZones.tokyo
        let losAngeles = TimeZone(identifier: "America/Los_Angeles")!
        var utcCalendar = Calendar(identifier: .gregorian)
        utcCalendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let selectedDate = utcCalendar.date(from: DateComponents(
            year: 2024,
            month: 3,
            day: 10,
            hour: 7,
            minute: 30
        ))!
        let night = makeNightSummary(date: selectedDate, timeZoneIdentifier: losAngeles.identifier)
        let weather = makeWeatherSummary(date: selectedDate)
        let snapshot = [
            appController.weatherService.dateKey(selectedDate, timeZone: losAngeles): weather
        ]

        (appController.weatherService as? WeatherKitService)?.weatherByDate = [:]

        let index = appController.makeStarGazingIndex(
            nightSummary: night,
            weatherByDate: snapshot,
            bortleClass: 4
        )

        XCTAssertTrue(index.hasWeatherData)
        XCTAssertGreaterThan(index.score, 0)
        XCTAssertNil(appController.weatherService.summary(for: selectedDate, from: snapshot, timeZone: tokyo))
    }

    func test_makeUpcomingIndexes_usesProvidedWeatherSnapshotAndTimeZone() {
        let appController = AppController(locationController: makeTokyoLocationController(), calculationService: MockNightCalculationService())
        let losAngeles = TimeZone(identifier: "America/Los_Angeles")!
        var utcCalendar = Calendar(identifier: .gregorian)
        utcCalendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let baseDate = utcCalendar.date(from: DateComponents(
            year: 2024,
            month: 3,
            day: 10,
            hour: 7,
            minute: 30
        ))!
        let nextDate = baseDate.addingTimeInterval(86_400)
        let firstNight = makeNightSummary(date: baseDate, timeZoneIdentifier: losAngeles.identifier)
        let secondNight = makeNightSummary(date: nextDate, timeZoneIdentifier: losAngeles.identifier)
        let firstWeather = makeWeatherSummary(date: baseDate)
        let secondWeather = makeWeatherSummary(date: nextDate)
        let snapshot = [
            appController.weatherService.dateKey(baseDate, timeZone: losAngeles): firstWeather,
            appController.weatherService.dateKey(nextDate, timeZone: losAngeles): secondWeather
        ]

        let indexes = appController.makeUpcomingIndexes(
            upcomingNights: [firstNight, secondNight],
            weatherByDate: snapshot,
            bortleClass: 4,
            timeZone: losAngeles
        )

        XCTAssertEqual(indexes.count, 2)
        XCTAssertTrue(indexes.values.allSatisfy(\.hasWeatherData))
    }

    func test_makeStarGazingIndex_usesInjectedNowForPartialWeatherCoverage() {
        let losAngeles = TimeZone(identifier: "America/Los_Angeles")!
        let dayStart = ObservationTimeZone.startOfDay(
            for: Date(timeIntervalSince1970: 1_710_000_000),
            timeZone: losAngeles
        )
        let (night, weather) = makePartiallyCoveredNight(dayStart: dayStart, timeZone: losAngeles)
        let sameNight = AppController(
            locationController: makeTokyoLocationController(),
            calculationService: MockNightCalculationService(),
            now: { dayStart.addingTimeInterval(22 * 3600) }
        )
        let laterDay = AppController(
            locationController: makeTokyoLocationController(),
            calculationService: MockNightCalculationService(),
            now: { dayStart.addingTimeInterval(3 * 86_400) }
        )
        let snapshot = [sameNight.weatherService.dateKey(dayStart, timeZone: losAngeles): weather]

        let todayIndex = sameNight.makeStarGazingIndex(nightSummary: night, weatherByDate: snapshot, bortleClass: 4)
        let pastIndex = laterDay.makeStarGazingIndex(nightSummary: night, weatherByDate: snapshot, bortleClass: 4)

        XCTAssertTrue(todayIndex.hasWeatherData)
        XCTAssertFalse(pastIndex.hasWeatherData)
    }

    func test_makeUpcomingIndexes_usesInjectedNowForPartialWeatherCoverage() {
        let losAngeles = TimeZone(identifier: "America/Los_Angeles")!
        let dayStart = ObservationTimeZone.startOfDay(
            for: Date(timeIntervalSince1970: 1_710_000_000),
            timeZone: losAngeles
        )
        let (night, weather) = makePartiallyCoveredNight(dayStart: dayStart, timeZone: losAngeles)
        let appController = AppController(
            locationController: makeTokyoLocationController(),
            calculationService: MockNightCalculationService(),
            now: { dayStart.addingTimeInterval(22 * 3600) }
        )
        let snapshot = [appController.weatherService.dateKey(dayStart, timeZone: losAngeles): weather]

        let indexes = appController.makeUpcomingIndexes(
            upcomingNights: [night],
            weatherByDate: snapshot,
            bortleClass: 4,
            timeZone: losAngeles
        )

        XCTAssertEqual(indexes[dayStart]?.hasWeatherData, true)
    }

    func test_makeUpcomingIndexes_whenNightTimeZoneMatchesKeyTimeZone_keysByNightDate() {
        let losAngeles = TimeZone(identifier: "America/Los_Angeles")!
        let appController = AppController(locationController: makeTokyoLocationController(), calculationService: MockNightCalculationService())
        let dayStart = ObservationTimeZone.startOfDay(
            for: Date(timeIntervalSince1970: 1_710_000_000),
            timeZone: losAngeles
        )
        let night = makeNightSummary(date: dayStart, timeZoneIdentifier: losAngeles.identifier)
        let snapshot = [
            appController.weatherService.dateKey(dayStart, timeZone: losAngeles): makeWeatherSummary(date: dayStart)
        ]

        let indexes = appController.makeUpcomingIndexes(
            upcomingNights: [night],
            weatherByDate: snapshot,
            bortleClass: 4,
            timeZone: losAngeles
        )

        XCTAssertEqual(Array(indexes.keys), [dayStart])
        XCTAssertEqual(indexes[dayStart]?.hasWeatherData, true)
    }

    func test_recomputeUpcomingIndexes_skipsNightsFromOtherTimeZone() {
        let appController = AppController(locationController: makeTokyoLocationController(), calculationService: MockNightCalculationService())
        let selectedTimeZone = appController.locationController.selectedTimeZone
        let otherTimeZone = selectedTimeZone.identifier == TestTimeZones.tokyo.identifier
            ? TimeZone(identifier: "America/Los_Angeles")!
            : TestTimeZones.tokyo
        let dayStart = ObservationTimeZone.startOfDay(
            for: Date(timeIntervalSince1970: 1_710_000_000),
            timeZone: selectedTimeZone
        )
        let nextDayStart = ObservationTimeZone.startOfDay(
            for: dayStart.addingTimeInterval(36 * 3600),
            timeZone: otherTimeZone
        )

        appController.upcomingNights = [
            makeNightSummary(date: dayStart, timeZoneIdentifier: selectedTimeZone.identifier),
            makeNightSummary(date: nextDayStart, timeZoneIdentifier: otherTimeZone.identifier)
        ]
        appController.recomputeUpcomingIndexes()

        XCTAssertEqual(Array(appController.upcomingIndexes.keys), [dayStart])
    }

    /// タイムゾーンが変わった直後、場所変更タスクが走る前に指数を作り直しても、旧タイムゾーンの夜から指数を作らない。
    func test_recomputeUpcomingIndexes_afterTimeZoneChangeBeforeLocationTaskRuns_producesNoShiftedIndexes() {
        let tokyo = TestTimeZones.tokyo
        let losAngeles = TimeZone(identifier: "America/Los_Angeles")!
        let storage = InMemoryLocationStorage()
        storage.latitude = 35.6762
        storage.longitude = 139.6503
        storage.name = "東京"
        storage.timeZoneIdentifier = tokyo.identifier
        let locationController = LocationController(
            storage: storage,
            searchService: NoopLocationSearchService(),
            locationNameResolver: FixedLocationNameResolver(
                details: ResolvedLocationDetails(name: "ロサンゼルス", timeZoneIdentifier: losAngeles.identifier)
            )
        )
        let appController = AppController(
            locationController: locationController,
            calculationService: MockNightCalculationService()
        )
        let tokyoCalendar = ObservationTimeZone.gregorianCalendar(timeZone: tokyo)
        let firstNight = tokyoCalendar.startOfDay(for: Date(timeIntervalSince1970: 1_710_000_000))
        let secondNight = tokyoCalendar.date(byAdding: .day, value: 1, to: firstNight)!
        appController.upcomingNights = [
            makeNightSummary(date: firstNight, timeZoneIdentifier: tokyo.identifier),
            makeNightSummary(date: secondNight, timeZoneIdentifier: tokyo.identifier)
        ]
        appController.recomputeUpcomingIndexes()
        XCTAssertEqual(Set(appController.upcomingIndexes.keys), [firstNight, secondNight])

        locationController.selectCoordinate(CLLocationCoordinate2D(latitude: 34.0522, longitude: -118.2437))
        XCTAssertEqual(locationController.selectedTimeZone.identifier, losAngeles.identifier)
        // 場所変更タスクより先に、天気の更新などで指数の再計算が走った場合を再現する。
        appController.recomputeUpcomingIndexes()

        XCTAssertTrue(appController.upcomingIndexes.isEmpty)
    }

    private func makeTokyoLocationController() -> LocationController {
        let storage = InMemoryLocationStorage()
        storage.latitude = 35.6762
        storage.longitude = 139.6503
        storage.name = "東京"
        storage.timeZoneIdentifier = TestTimeZones.tokyo.identifier
        return LocationController(
            storage: storage,
            searchService: NoopLocationSearchService(),
            locationNameResolver: FixedLocationNameResolver(
                details: ResolvedLocationDetails(name: "選択した地点", timeZoneIdentifier: nil)
            )
        )
    }

    /// 取り消されずに観測地だけが変わった計算は、結果を捨てて今の観測地で計算し直す。
    /// 場所変更タスクを経ずに観測地が変わる経路を作るため、selectedLocation を直接書き換える。
    func test_recalculateUpcoming_whenLocationChangesBeforeCompletion_discardsResultAndRestarts() async {
        let locationController = makeTokyoLocationController()
        let service = ControlledNightCalculationService()
        defer { service.resumeAll() }
        let appController = AppController(locationController: locationController, calculationService: service)
        let tokyo = locationController.selectedLocation
        let nearTokyo = CLLocationCoordinate2D(latitude: 36.6762, longitude: 140.6503)

        appController.recalculateUpcoming()
        await waitUntil { service.pendingUpcomingRequests.count == 1 }
        locationController.selectedLocation = nearTokyo
        service.resumeAll()

        await waitUntil {
            service.pendingUpcomingRequests.first?.location.isSameCoordinate(as: nearTokyo) == true
        }
        XCTAssertTrue(appController.upcomingNights.isEmpty)
        XCTAssertTrue(appController.upcomingIndexes.isEmpty)
        XCTAssertTrue(appController.isUpcomingLoading)

        service.resumeAll()
        await waitUntil { !appController.isUpcomingLoading }
        XCTAssertEqual(appController.upcomingNights.count, 1)
        XCTAssertTrue(appController.upcomingNights.allSatisfy { $0.location.isSameCoordinate(as: nearTokyo) })
        XCTAssertFalse(appController.upcomingNights.contains { $0.location.isSameCoordinate(as: tokyo) })
    }

    func test_recalculate_whenLocationChangesBeforeCompletion_discardsResultAndRestarts() async {
        let locationController = makeTokyoLocationController()
        let service = ControlledNightCalculationService()
        defer { service.resumeAll() }
        let appController = AppController(locationController: locationController, calculationService: service)
        let nearTokyo = CLLocationCoordinate2D(latitude: 36.6762, longitude: 140.6503)

        appController.recalculate()
        await waitUntil { service.pendingSummaryRequests.count == 1 }
        locationController.selectedLocation = nearTokyo
        service.resumeAll()

        await waitUntil {
            service.pendingSummaryRequests.first?.location.isSameCoordinate(as: nearTokyo) == true
        }
        XCTAssertNil(appController.nightSummary)
        XCTAssertTrue(appController.isCalculating)

        service.resumeAll()
        await waitUntil { !appController.isCalculating }
        XCTAssertEqual(appController.nightSummary?.location.isSameCoordinate(as: nearTokyo), true)
    }

    /// A→B の場所変更の取得中に、場所変更タスクを経ずに C へ変わっても、読み込み中のまま残らない。
    func test_locationChange_supersededWithoutLocationUpdate_refreshesCurrentLocationAndClearsLoading() async {
        let locationController = makeTokyoLocationController()
        let service = ControlledNightCalculationService()
        defer { service.resumeAll() }
        let appController = AppController(locationController: locationController, calculationService: service)
        let losAngeles = CLLocationCoordinate2D(latitude: 34.0522, longitude: -118.2437)
        let sanDiego = CLLocationCoordinate2D(latitude: 32.7157, longitude: -117.1611)

        locationController.selectCoordinate(losAngeles)
        await waitUntil {
            service.pendingSummaryRequests.count == 1 && service.pendingUpcomingRequests.count == 1
        }
        XCTAssertTrue(appController.isCalculating)
        XCTAssertTrue(appController.isUpcomingLoading)

        locationController.selectedLocation = sanDiego
        service.resumeAll()
        await waitUntil {
            service.pendingSummaryRequests.first?.location.isSameCoordinate(as: sanDiego) == true
                && service.pendingUpcomingRequests.first?.location.isSameCoordinate(as: sanDiego) == true
        }
        service.resumeAll()

        await waitUntil { !appController.isCalculating && !appController.isUpcomingLoading }
        XCTAssertEqual(appController.nightSummary?.location.isSameCoordinate(as: sanDiego), true)
        XCTAssertTrue(appController.upcomingNights.allSatisfy { $0.location.isSameCoordinate(as: sanDiego) })
        XCTAssertEqual(appController.upcomingIndexes.count, appController.upcomingNights.count)
    }

    /// A→B→C と続けて観測地を選んでも、最後の観測地の結果で読み込み中が解除される。
    func test_locationChange_twiceInARow_appliesLastLocationAndClearsLoading() async {
        let locationController = makeTokyoLocationController()
        let service = ControlledNightCalculationService()
        defer { service.resumeAll() }
        let appController = AppController(locationController: locationController, calculationService: service)
        let losAngeles = CLLocationCoordinate2D(latitude: 34.0522, longitude: -118.2437)
        let newYork = CLLocationCoordinate2D(latitude: 40.7128, longitude: -74.0060)

        locationController.selectCoordinate(losAngeles)
        await waitUntil { service.pendingSummaryRequests.count == 1 }
        locationController.selectCoordinate(newYork)
        await waitUntil { service.pendingSummaryRequests.count == 2 && service.pendingUpcomingRequests.count == 2 }
        service.resumeAll()

        await waitUntil { !appController.isCalculating && !appController.isUpcomingLoading }
        XCTAssertEqual(locationController.selectedTimeZone.identifier, "America/New_York")
        XCTAssertEqual(appController.nightSummary?.location.isSameCoordinate(as: newYork), true)
        XCTAssertEqual(appController.nightSummary?.timeZoneIdentifier, "America/New_York")
        XCTAssertTrue(appController.upcomingNights.allSatisfy { $0.location.isSameCoordinate(as: newYork) })
    }

    func test_recomputeStarGazingIndex_usesNightSummaryDateWhileSelectionIsChanging() {
        let appController = AppController(locationController: makeTokyoLocationController(), calculationService: MockNightCalculationService())
        let calendar = Calendar(identifier: .gregorian)
        let currentDate = calendar.startOfDay(for: Date())
        let nextDate = calendar.date(byAdding: .day, value: 1, to: currentDate) ?? currentDate
        let summary = makeNightSummary(date: currentDate)
        let nextWeather = makeWeatherSummary(date: nextDate)

        appController.nightSummary = summary
        appController.selectedDate = nextDate
        let tz = appController.locationController.selectedTimeZone
        (appController.weatherService as? WeatherKitService)?.weatherByDate = [
            appController.weatherService.dateKey(nextDate, timeZone: tz): nextWeather
        ]

        appController.recomputeStarGazingIndex()

        XCTAssertFalse(appController.starGazingIndex?.hasWeatherData ?? true)
    }

    func test_recalculate_clearsDisplayedNightSummaryUntilNewDateCompletes() async {
        let baseDate = Calendar.current.startOfDay(for: Date())
        let nextDate = Calendar.current.date(byAdding: .day, value: 1, to: baseDate) ?? baseDate
        let oldSummary = makeNightSummary(date: baseDate)
        let oldIndex = StarGazingIndex.compute(
            nightSummary: oldSummary,
            weather: nil,
            bortleClass: 4
        )

        let mockCalculationService = MockNightCalculationService()
        await mockCalculationService.enqueueNightSummary(makeNightSummary(date: nextDate), delayMilliseconds: 250)

        let appController = AppController(locationController: makeTokyoLocationController(), calculationService: mockCalculationService)
        appController.nightSummary = oldSummary
        appController.starGazingIndex = oldIndex
        appController.selectedDate = nextDate

        appController.recalculate()

        XCTAssertNil(appController.nightSummary)
        XCTAssertNil(appController.starGazingIndex)
        XCTAssertTrue(appController.isCalculating)
    }

    func test_handleSceneDidBecomeActive_advancesSelectedDateWhenTrackingTodayAcrossDayBoundary() async {
        let tokyo = TestTimeZones.tokyo
        let storage = InMemoryLocationStorage()
        storage.timeZoneIdentifier = tokyo.identifier
        let locationController = LocationController(
            storage: storage,
            searchService: NoopLocationSearchService(),
            locationNameResolver: FixedLocationNameResolver(
                details: ResolvedLocationDetails(name: "東京", timeZoneIdentifier: tokyo.identifier)
            )
        )
        let calendar = ObservationTimeZone.gregorianCalendar(timeZone: tokyo)
        let firstActiveDate = calendar.date(from: DateComponents(year: 2026, month: 8, day: 12, hour: 21))!
        let secondActiveDate = calendar.date(from: DateComponents(year: 2026, month: 8, day: 13, hour: 7))!
        let firstDay = ObservationTimeZone.startOfDay(for: firstActiveDate, timeZone: tokyo)
        let secondDay = ObservationTimeZone.startOfDay(for: secondActiveDate, timeZone: tokyo)

        let mockCalculationService = MockNightCalculationService()
        await mockCalculationService.enqueueNightSummary(makeNightSummary(date: firstDay, timeZoneIdentifier: tokyo.identifier))
        await mockCalculationService.enqueueUpcomingNights([makeNightSummary(date: firstDay, timeZoneIdentifier: tokyo.identifier)])
        await mockCalculationService.enqueueNightSummary(makeNightSummary(date: secondDay, timeZoneIdentifier: tokyo.identifier))
        await mockCalculationService.enqueueUpcomingNights([makeNightSummary(date: secondDay, timeZoneIdentifier: tokyo.identifier)])

        let appController = AppController(
            locationController: locationController,
            calculationService: mockCalculationService
        )

        appController.onStart(referenceDate: firstActiveDate, refreshExternalData: false)

        await waitUntil(timeout: 1.0) {
            appController.nightSummary?.date == firstDay && appController.isUpcomingLoading == false
        }

        appController.handleSceneDidBecomeActive(referenceDate: secondActiveDate, refreshExternalData: false)

        await waitUntil(timeout: 1.0) {
            appController.selectedDate == secondDay
                && appController.nightSummary?.date == secondDay
                && appController.upcomingNights.first?.date == secondDay
        }

        XCTAssertEqual(appController.selectedDate, secondDay)
        XCTAssertEqual(appController.nightSummary?.date, secondDay)
        XCTAssertEqual(appController.upcomingNights.first?.date, secondDay)
    }

    func test_handleSceneDidBecomeActive_preservesCustomSelectedDateAcrossDayBoundary() async {
        let tokyo = TestTimeZones.tokyo
        let storage = InMemoryLocationStorage()
        storage.timeZoneIdentifier = tokyo.identifier
        let locationController = LocationController(
            storage: storage,
            searchService: NoopLocationSearchService(),
            locationNameResolver: FixedLocationNameResolver(
                details: ResolvedLocationDetails(name: "東京", timeZoneIdentifier: tokyo.identifier)
            )
        )
        let calendar = ObservationTimeZone.gregorianCalendar(timeZone: tokyo)
        let firstActiveDate = calendar.date(from: DateComponents(year: 2026, month: 8, day: 12, hour: 21))!
        let secondActiveDate = calendar.date(from: DateComponents(year: 2026, month: 8, day: 13, hour: 7))!
        let trackedDay = ObservationTimeZone.startOfDay(for: firstActiveDate, timeZone: tokyo)
        let customDay = ObservationTimeZone.date(byAdding: .day, value: 3, to: trackedDay, timeZone: tokyo) ?? trackedDay

        let mockCalculationService = MockNightCalculationService()
        await mockCalculationService.enqueueNightSummary(makeNightSummary(date: trackedDay, timeZoneIdentifier: tokyo.identifier))
        await mockCalculationService.enqueueUpcomingNights([makeNightSummary(date: trackedDay, timeZoneIdentifier: tokyo.identifier)])
        await mockCalculationService.enqueueUpcomingNights([makeNightSummary(date: trackedDay, timeZoneIdentifier: tokyo.identifier)])

        let appController = AppController(
            locationController: locationController,
            calculationService: mockCalculationService
        )

        appController.onStart(referenceDate: firstActiveDate, refreshExternalData: false)

        await waitUntil(timeout: 1.0) {
            appController.nightSummary?.date == trackedDay && appController.isUpcomingLoading == false
        }

        appController.selectedDate = customDay
        appController.handleSceneDidBecomeActive(referenceDate: secondActiveDate, refreshExternalData: false)

        await waitUntil(timeout: 1.0) {
            appController.isUpcomingLoading == false
        }

        XCTAssertEqual(appController.selectedDate, customDay)
    }

    // MARK: - 観測日（夜が明けるまでは前夜）を「今日」とする

    private func tokyoDate(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        ObservationTimeZone.gregorianCalendar(timeZone: TestTimeZones.tokyo).date(
            from: DateComponents(year: 2026, month: 8, day: day, hour: hour, minute: minute)
        )!
    }

    func test_init_afterMidnightBeforeSunrise_selectsPreviousObservationDate() {
        let launchDate = tokyoDate(13, 2)
        let appController = AppController(
            locationController: makeTokyoLocationController(),
            calculationService: MockNightCalculationService(),
            now: { launchDate }
        )

        XCTAssertEqual(appController.selectedDate, tokyoDate(12, 0))
        XCTAssertEqual(appController.currentObservationDate(), tokyoDate(12, 0))
        XCTAssertEqual(appController.currentDate(), tokyoDate(13, 2))
    }

    func test_currentObservationDate_switchesAtSunriseNotAtMidnight() {
        let appController = AppController(
            locationController: makeTokyoLocationController(),
            calculationService: MockNightCalculationService()
        )

        XCTAssertEqual(appController.currentObservationDate(referenceDate: tokyoDate(12, 21)), tokyoDate(12, 0))
        XCTAssertEqual(appController.currentObservationDate(referenceDate: tokyoDate(13, 0, 30)), tokyoDate(12, 0))
        XCTAssertEqual(appController.currentObservationDate(referenceDate: tokyoDate(13, 3)), tokyoDate(12, 0))
        // 東京の 8/13 の日の出は 5 時前。夜が明けた後は暦日どおり。
        XCTAssertEqual(appController.currentObservationDate(referenceDate: tokyoDate(13, 7)), tokyoDate(13, 0))
        XCTAssertEqual(appController.currentObservationDate(referenceDate: tokyoDate(13, 12)), tokyoDate(13, 0))
    }

    /// 02:00 の起動では進行中の前夜を選び、予報の先頭も同じ夜にする。夜が明けた後の前景復帰で当日へ進む。
    func test_onStart_afterMidnightBeforeSunrise_selectsPreviousDateAndRollsAfterSunrise() async {
        let calculationService = RequestedDaysNightCalculationService()
        let appController = AppController(
            locationController: makeTokyoLocationController(),
            calculationService: calculationService
        )

        appController.onStart(referenceDate: tokyoDate(13, 2), refreshExternalData: false)

        XCTAssertEqual(appController.selectedDate, tokyoDate(12, 0))
        await waitUntil {
            appController.nightSummary?.date == self.tokyoDate(12, 0)
                && !appController.isUpcomingLoading
                && appController.upcomingNights.first?.date == self.tokyoDate(12, 0)
        }
        XCTAssertEqual(appController.upcomingNights.first?.date, appController.selectedDate)

        appController.handleSceneDidBecomeActive(referenceDate: tokyoDate(13, 7), refreshExternalData: false)

        XCTAssertEqual(appController.selectedDate, tokyoDate(13, 0))
        await waitUntil {
            appController.nightSummary?.date == self.tokyoDate(13, 0)
                && !appController.isUpcomingLoading
                && appController.upcomingNights.first?.date == self.tokyoDate(13, 0)
        }
    }

    /// 今夜を追っている間に深夜 0 時を越えても、夜が明けるまでは選択日を変えない。夜が明けたら当日へ進む。
    func test_handleSceneDidBecomeActive_acrossMidnightWhileTrackingTonight_keepsObservationDateUntilNightEnds() async {
        let calculationService = RequestedDaysNightCalculationService()
        let appController = AppController(
            locationController: makeTokyoLocationController(),
            calculationService: calculationService
        )

        appController.onStart(referenceDate: tokyoDate(12, 21), refreshExternalData: false)
        XCTAssertEqual(appController.selectedDate, tokyoDate(12, 0))
        await waitUntil { !appController.isCalculating && !appController.isUpcomingLoading }

        appController.handleSceneDidBecomeActive(referenceDate: tokyoDate(13, 0, 30), refreshExternalData: false)
        XCTAssertEqual(appController.selectedDate, tokyoDate(12, 0))
        await waitUntil {
            !appController.isUpcomingLoading && appController.upcomingNights.first?.date == self.tokyoDate(12, 0)
        }
        XCTAssertEqual(appController.nightSummary?.date, tokyoDate(12, 0))

        appController.handleSceneDidBecomeActive(referenceDate: tokyoDate(13, 3), refreshExternalData: false)
        XCTAssertEqual(appController.selectedDate, tokyoDate(12, 0))

        appController.handleSceneDidBecomeActive(referenceDate: tokyoDate(13, 7), refreshExternalData: false)
        XCTAssertEqual(appController.selectedDate, tokyoDate(13, 0))
        await waitUntil {
            appController.nightSummary?.date == self.tokyoDate(13, 0)
                && !appController.isUpcomingLoading
                && appController.upcomingNights.first?.date == self.tokyoDate(13, 0)
        }
    }

    /// 観測地変更時の予報は、要求の upcomingStartDate（現在の観測日）から計算する。
    func test_locationRefreshFetcher_startsUpcomingAtRequestedObservationDate() async {
        let calculationService = RequestedDaysNightCalculationService()
        let fetcher = LocationRefreshFetcher(
            calculationService: calculationService,
            weatherService: CountingWeatherService(),
            lightPollutionService: LightPollutionService(
                gridData: makeTwoByTwoLightPollutionGrid(northWestBrightness: 0.0172, northEastBrightness: 0.172)
            )
        )
        let request = AppController.LocationRefreshRequest(
            selectedDate: tokyoDate(14, 0),
            coordinate: CLLocationCoordinate2D(latitude: 35.6762, longitude: 139.6503),
            timeZoneIdentifier: TestTimeZones.tokyo.identifier,
            upcomingStartDate: tokyoDate(12, 0)
        )

        let results = await fetcher.fetch(for: request, timeZone: TestTimeZones.tokyo)

        XCTAssertEqual(results.nightSummary.date, tokyoDate(14, 0))
        XCTAssertEqual(results.upcomingNights.first?.date, tokyoDate(12, 0))
        XCTAssertEqual(results.upcomingNights.count, ForecastConfiguration.upcomingNightCount)
    }

    /// 深夜 02:00 に観測地を変えると、予報の先頭は新しい観測地の進行中の前夜になる。
    func test_locationChange_afterMidnight_upcomingStartsAtInProgressNight() async {
        let storage = InMemoryLocationStorage()
        storage.latitude = 35.6762
        storage.longitude = 139.6503
        storage.name = "東京"
        storage.timeZoneIdentifier = TestTimeZones.tokyo.identifier
        let locationController = LocationController(
            storage: storage,
            searchService: NoopLocationSearchService(),
            locationNameResolver: FixedLocationNameResolver(
                details: ResolvedLocationDetails(name: "大阪", timeZoneIdentifier: TestTimeZones.tokyo.identifier)
            )
        )
        let afterMidnight = tokyoDate(13, 2)
        let appController = AppController(
            locationController: locationController,
            lightPollutionService: LightPollutionService(
                gridData: makeTwoByTwoLightPollutionGrid(northWestBrightness: 0.0172, northEastBrightness: 0.172)
            ),
            calculationService: RequestedDaysNightCalculationService(),
            now: { afterMidnight }
        )
        XCTAssertEqual(appController.selectedDate, tokyoDate(12, 0))

        locationController.selectCoordinate(CLLocationCoordinate2D(latitude: 34.6937, longitude: 135.5023))

        await waitUntil(timeout: 2.0) {
            !appController.isUpcomingLoading
                && appController.upcomingNights.count == ForecastConfiguration.upcomingNightCount
        }
        XCTAssertEqual(appController.upcomingNights.first?.date, tokyoDate(12, 0))
        XCTAssertEqual(appController.selectedDate, tokyoDate(12, 0))
    }

    /// 観測地を変えたとき、天気の応答を待たずに計算済みの当夜と予報を表示へ出す。
    /// 星空指数は天気が届いてから確定し、それまでは計算中のままにする。
    func test_locationChange_publishesNightBeforeWeatherArrives() async {
        let locationController = makeTokyoLocationController()
        let weatherService = GatedWeatherService()
        let appController = AppController(
            locationController: locationController,
            weatherService: weatherService,
            lightPollutionService: LightPollutionService(
                gridData: makeTwoByTwoLightPollutionGrid(northWestBrightness: 0.0172, northEastBrightness: 0.172)
            ),
            calculationService: RequestedDaysNightCalculationService(),
            now: { [self] in tokyoDate(13, 21) }
        )

        locationController.selectCoordinate(CLLocationCoordinate2D(latitude: 34.6937, longitude: 135.5023))

        await waitUntil(timeout: 2.0) {
            weatherService.isWaiting && appController.nightSummary != nil
        }
        XCTAssertEqual(appController.upcomingNights.count, ForecastConfiguration.upcomingNightCount)
        XCTAssertNil(appController.starGazingIndex, "天気が届くまで指数は確定させない")
        XCTAssertTrue(appController.isCalculating)

        weatherService.release()

        await waitUntil(timeout: 2.0) {
            !appController.isCalculating && !appController.isUpcomingLoading
        }
        XCTAssertNotNil(appController.starGazingIndex)
    }

    /// 東京の朝に「今日」を追ったままニューヨークへ移ると、暦日ではなく現地の観測日（まだ 8/12）を選ぶ。
    func test_locationChange_whileTrackingCurrentNight_reanchorsToNewLocationObservationDate() async {
        let locationController = makeTokyoLocationController()
        let launchDate = tokyoDate(13, 7)
        let appController = AppController(
            locationController: locationController,
            calculationService: MockNightCalculationService(),
            now: { launchDate }
        )
        XCTAssertEqual(appController.selectedDate, tokyoDate(13, 0))

        locationController.selectCoordinate(CLLocationCoordinate2D(latitude: 40.7128, longitude: -74.0060))

        let newYork = TimeZone(identifier: "America/New_York")!
        let expected = ObservationTimeZone.gregorianCalendar(timeZone: newYork).date(
            from: DateComponents(year: 2026, month: 8, day: 12)
        )!
        await waitUntil { appController.selectedDate == expected }
        XCTAssertEqual(locationController.selectedTimeZone.identifier, newYork.identifier)
        XCTAssertEqual(appController.selectedDate, expected)
        XCTAssertEqual(appController.selectedDate, appController.currentObservationDate())
    }

    /// 今日以外の日を選んでいるときは、従来どおり暦日を保ったまま新しい地点へ移る。
    func test_locationChange_whileViewingOtherDate_preservesCalendarDay() async {
        let locationController = makeTokyoLocationController()
        let launchDate = tokyoDate(13, 7)
        let appController = AppController(
            locationController: locationController,
            calculationService: MockNightCalculationService(),
            now: { launchDate }
        )
        appController.selectedDate = tokyoDate(15, 0)

        locationController.selectCoordinate(CLLocationCoordinate2D(latitude: 40.7128, longitude: -74.0060))

        let newYork = TimeZone(identifier: "America/New_York")!
        let expected = ObservationTimeZone.gregorianCalendar(timeZone: newYork).date(
            from: DateComponents(year: 2026, month: 8, day: 15)
        )!
        await waitUntil { appController.selectedDate == expected }
        XCTAssertEqual(appController.selectedDate, expected)
    }

    func test_locationRefreshDisposition_appliesAll_whenSelectionStillMatches() {
        let appController = AppController(locationController: makeTokyoLocationController(), calculationService: MockNightCalculationService())
        let request = AppController.LocationRefreshRequest(
            selectedDate: appController.selectedDate,
            coordinate: appController.locationController.selectedLocation,
            timeZoneIdentifier: appController.locationController.selectedTimeZone.identifier
        )

        XCTAssertEqual(appController.locationRefreshDisposition(for: request), .applyAll)
    }

    func test_locationRefreshDisposition_appliesLocationDataOnly_whenSelectedDateChanged() {
        let appController = AppController(locationController: makeTokyoLocationController(), calculationService: MockNightCalculationService())
        let request = AppController.LocationRefreshRequest(
            selectedDate: appController.selectedDate,
            coordinate: appController.locationController.selectedLocation,
            timeZoneIdentifier: appController.locationController.selectedTimeZone.identifier
        )

        appController.selectedDate = appController.selectedDate.addingTimeInterval(86_400)

        XCTAssertEqual(appController.locationRefreshDisposition(for: request), .applyLocationDataOnly)
    }

    func test_locationRefreshDisposition_appliesAll_whenOnlyTimeComponentDiffers() {
        let appController = AppController(locationController: makeTokyoLocationController(), calculationService: MockNightCalculationService())
        let request = AppController.LocationRefreshRequest(
            selectedDate: appController.selectedDate,
            coordinate: appController.locationController.selectedLocation,
            timeZoneIdentifier: appController.locationController.selectedTimeZone.identifier
        )

        appController.selectedDate = appController.selectedDate.addingTimeInterval(3_600)

        XCTAssertEqual(appController.locationRefreshDisposition(for: request), .applyAll)
    }

    func test_locationRefreshDisposition_discards_whenLocationChanged() {
        // 既定の UserDefaults 保存先を使うと、書き換えた座標（名前なし）が以後のテストの LocationController に復元され、
        // 起動時の逆ジオコーディング（実ネットワーク）が走ってしまうため、メモリ上の保存先を使う。
        let appController = AppController(
            locationController: makeTokyoLocationController(),
            calculationService: MockNightCalculationService()
        )
        let request = AppController.LocationRefreshRequest(
            selectedDate: appController.selectedDate,
            coordinate: appController.locationController.selectedLocation,
            timeZoneIdentifier: appController.locationController.selectedTimeZone.identifier
        )

        appController.locationController.selectedLocation = CLLocationCoordinate2D(
            latitude: request.coordinate.latitude + 1,
            longitude: request.coordinate.longitude + 1
        )

        XCTAssertEqual(appController.locationRefreshDisposition(for: request), .discard)
    }

    func test_prepareForLocationChange_clearsDisplayedStateBeforeRefreshCompletes() {
        let baseDate = Calendar.current.startOfDay(for: Date())
        let nextDate = Calendar.current.date(byAdding: .day, value: 1, to: baseDate) ?? baseDate
        let night = makeNightSummary(date: baseDate)
        let nextNight = makeNightSummary(date: nextDate)
        let weatherSummary = makeWeatherSummary(date: baseDate)

        let appController = AppController(locationController: makeTokyoLocationController(), calculationService: MockNightCalculationService())
        appController.nightSummary = night
        appController.upcomingNights = [night, nextNight]
        appController.starGazingIndex = StarGazingIndex.compute(
            nightSummary: night,
            weather: weatherSummary,
            bortleClass: 4
        )
        appController.upcomingIndexes = [
            Calendar.current.startOfDay(for: baseDate): StarGazingIndex.compute(
                nightSummary: night,
                weather: weatherSummary,
                bortleClass: 4
            )
        ]
        let tz2 = appController.locationController.selectedTimeZone
        (appController.weatherService as? WeatherKitService)?.weatherByDate = [
            appController.weatherService.dateKey(baseDate, timeZone: tz2): weatherSummary
        ]
        appController.lightPollutionService.bortleClass = 4
        appController.isCalculating = false

        appController.prepareForLocationChange()

        XCTAssertNil(appController.nightSummary)
        XCTAssertTrue(appController.upcomingNights.isEmpty)
        XCTAssertNil(appController.starGazingIndex)
        XCTAssertTrue(appController.upcomingIndexes.isEmpty)
        XCTAssertTrue(appController.weatherService.weatherByDate.isEmpty)
        XCTAssertNil(appController.lightPollutionService.bortleClass)
        XCTAssertTrue(appController.isCalculating)
        XCTAssertTrue(appController.isUpcomingLoading)
    }

    func test_prepareForLocationChange_cancelsInFlightCalculations() async {
        let baseDate = Calendar.current.startOfDay(for: Date())
        let nextDate = Calendar.current.date(byAdding: .day, value: 1, to: baseDate) ?? baseDate

        let mockCalculationService = MockNightCalculationService()
        await mockCalculationService.enqueueNightSummary(
            makeNightSummary(date: baseDate),
            delayMilliseconds: 250
        )
        await mockCalculationService.enqueueUpcomingNights(
            [makeNightSummary(date: baseDate), makeNightSummary(date: nextDate)],
            delayMilliseconds: 250
        )

        let appController = AppController(locationController: makeTokyoLocationController(), calculationService: mockCalculationService)
        appController.recalculate()
        appController.recalculateUpcoming()

        appController.prepareForLocationChange()

        try? await Task.sleep(nanoseconds: 350_000_000)

        XCTAssertNil(appController.nightSummary)
        XCTAssertTrue(appController.upcomingNights.isEmpty)
        XCTAssertTrue(appController.upcomingIndexes.isEmpty)
        XCTAssertTrue(appController.isCalculating)
        XCTAssertTrue(appController.isUpcomingLoading)
    }

    func test_applyLocationRefresh_recalculatesCurrentNightAfterSelectedDateChanged() async {
        let baseDate = Calendar.current.startOfDay(for: Date())
        let nextDate = Calendar.current.date(byAdding: .day, value: 1, to: baseDate) ?? baseDate

        let mockCalculationService = MockNightCalculationService()
        await mockCalculationService.enqueueNightSummary(makeNightSummary(date: nextDate))
        let appController = AppController(locationController: makeTokyoLocationController(), calculationService: mockCalculationService)

        appController.selectedDate = nextDate
        appController.isCalculating = true

        let payload = AppController.LocationRefreshPayload(
            nightSummary: makeNightSummary(date: baseDate),
            upcomingNights: [makeNightSummary(date: baseDate)],
            weatherResult: WeatherFetchResult(
                weatherByDate: [:],
                errorMessage: nil,
                lastModifiedDate: nil,
                locationKey: "mock",
                timeZoneIdentifier: appController.locationController.selectedTimeZone.identifier
            ),
            lightPollutionResult: LightPollutionService.FetchResult(
                bortleClass: 4,
                fetchFailed: false
            ),
            starGazingIndex: StarGazingIndex.compute(
                nightSummary: makeNightSummary(date: baseDate),
                weather: nil,
                bortleClass: 4
            ),
            upcomingIndexes: [:]
        )

        appController.applyLocationRefresh(payload, disposition: .applyLocationDataOnly)

        await waitUntil(timeout: 2.0) {
            appController.nightSummary?.date == nextDate && appController.isCalculating == false
        }

        XCTAssertEqual(appController.nightSummary?.date, nextDate)
    }

    func test_selectedDate_preservesCalendarDayWhenTimeZoneChanges() async {
        let tokyo = TestTimeZones.tokyo
        let losAngeles = TimeZone(identifier: "America/Los_Angeles")!
        let storage = InMemoryLocationStorage()
        storage.latitude = 35.6762
        storage.longitude = 139.6503
        storage.name = "東京"
        storage.timeZoneIdentifier = tokyo.identifier

        let locationController = LocationController(
            storage: storage,
            searchService: NoopLocationSearchService(),
            locationNameResolver: FixedLocationNameResolver(
                details: ResolvedLocationDetails(
                    name: "ロサンゼルス",
                    timeZoneIdentifier: losAngeles.identifier
                )
            )
        )
        let appController = AppController(
            locationController: locationController,
            calculationService: MockNightCalculationService()
        )

        let selectedDate = ObservationTimeZone.gregorianCalendar(timeZone: tokyo).date(
            from: DateComponents(year: 2026, month: 8, day: 12)
        )!
        appController.selectedDate = selectedDate

        locationController.selectCoordinate(
            CLLocationCoordinate2D(latitude: 34.0522, longitude: -118.2437)
        )

        await waitUntil(timeout: 2.0) {
            let components = ObservationTimeZone.gregorianCalendar(timeZone: losAngeles)
                .dateComponents([.year, .month, .day, .hour, .minute], from: appController.selectedDate)
            return locationController.selectedTimeZone.identifier == losAngeles.identifier
                && components.year == 2026
                && components.month == 8
                && components.day == 12
                && components.hour == 0
                && components.minute == 0
        }

        let components = ObservationTimeZone.gregorianCalendar(timeZone: losAngeles)
            .dateComponents([.year, .month, .day, .hour, .minute], from: appController.selectedDate)
        XCTAssertEqual(components.year, 2026)
        XCTAssertEqual(components.month, 8)
        XCTAssertEqual(components.day, 12)
        XCTAssertEqual(components.hour, 0)
        XCTAssertEqual(components.minute, 0)
    }

    /// タイムゾーンの変更は書き込み直後に同期的に反映し、続けて選んだ日付を新しいタイムゾーン基準で扱う。
    /// 古いタイムゾーンを記録したままだと、東側の地点へ移った直後に選んだ日付が場所変更処理で 1 日前へずれる。
    func test_selectedDate_afterMovingEastAndSelectingLocalDate_keepsSelectedLocalDay() async {
        let tokyo = TestTimeZones.tokyo
        let losAngeles = TimeZone(identifier: "America/Los_Angeles")!
        let storage = InMemoryLocationStorage()
        storage.latitude = 34.0522
        storage.longitude = -118.2437
        storage.name = "ロサンゼルス"
        storage.timeZoneIdentifier = losAngeles.identifier

        let locationController = LocationController(
            storage: storage,
            searchService: NoopLocationSearchService(),
            locationNameResolver: FixedLocationNameResolver(
                details: ResolvedLocationDetails(name: "東京", timeZoneIdentifier: tokyo.identifier)
            )
        )
        let appController = AppController(
            locationController: locationController,
            // 同梱の光害グリッドを読み込むと場所変更処理の完了待ちが長くなるため、小さなグリッドを注入する
            lightPollutionService: LightPollutionService(
                gridData: makeTwoByTwoLightPollutionGrid(
                    northWestBrightness: 0.0172,
                    northEastBrightness: 0.172
                )
            ),
            calculationService: MockNightCalculationService()
        )
        appController.selectedDate = ObservationTimeZone.gregorianCalendar(timeZone: losAngeles).date(
            from: DateComponents(year: 2026, month: 8, day: 11)
        )!

        // ダッシュボードからの選択と同じ順序: 観測地（名前・タイムゾーン確定済み）→ 観測地の暦日で日付
        locationController.selectCoordinate(
            CLLocationCoordinate2D(latitude: 35.6762, longitude: 139.6503),
            name: "東京",
            timeZoneIdentifier: tokyo.identifier
        )
        let tokyoNight = ObservationTimeZone.gregorianCalendar(timeZone: tokyo).date(
            from: DateComponents(year: 2026, month: 8, day: 12)
        )!
        appController.selectObservationDate(tokyoNight, timeZone: tokyo)

        // 場所変更処理が終わるまで待つ
        await waitUntil(timeout: 2.0) {
            locationController.selectedTimeZone.identifier == tokyo.identifier
                && appController.nightSummary != nil
                && !appController.isCalculating
                && !appController.isUpcomingLoading
        }

        let components = ObservationTimeZone.gregorianCalendar(timeZone: tokyo)
            .dateComponents([.year, .month, .day, .hour, .minute], from: appController.selectedDate)
        XCTAssertEqual(components.year, 2026)
        XCTAssertEqual(components.month, 8)
        XCTAssertEqual(components.day, 12)
        XCTAssertEqual(components.hour, 0)
        XCTAssertEqual(components.minute, 0)
    }

    /// 東京（JST 11/23 を選択中）から、ダッシュボードでニューヨークのお気に入りの 11/22 の夜を選ぶ。
    /// 旧選択日は新しいタイムゾーンでも 11/22 にあたるため、タイムゾーン変更の反映が遅れると
    /// 日付選択が「同じ日」として捨てられ、後から暦日保持で 11/23 へずれる。
    func test_dashboardSelection_withTimeZoneChange_selectsRequestedNight() async {
        let newYork = TimeZone(identifier: "America/New_York")!
        let appController = makeTokyoAppControllerSelectingNovember23()
        let dependencies = AppRootDependencies(appController: appController)
        let newYorkNight = ObservationTimeZone.gregorianCalendar(timeZone: newYork).date(
            from: DateComponents(year: 2026, month: 11, day: 22)
        )!

        dependencies.dashboardCommandBridge.selectFromDashboard(
            DashboardSelection(
                location: FavoriteLocation(
                    name: "ニューヨーク",
                    latitude: 40.7128,
                    longitude: -74.0060,
                    timeZoneIdentifier: newYork.identifier
                ),
                date: newYorkNight
            )
        )

        await waitForLocationChangeToFinish(appController, timeZone: newYork)
        assertSelectedDate(appController, isDay: 22, in: newYork)
        XCTAssertEqual(dependencies.detailViewModel.selectedDate, appController.selectedDate)
    }

    /// 星図で、タイムゾーンが変わる地点選択と同じ実行中に観測日を選んでも、選んだ夜のまま保つ。
    func test_starMapSetObservationDate_rightAfterTimeZoneChangingSelection_selectsRequestedNight() async {
        let newYork = TimeZone(identifier: "America/New_York")!
        let appController = makeTokyoAppControllerSelectingNovember23()
        let starMapViewModel = StarMapViewModel(appController: appController)
        let newYorkNight = ObservationTimeZone.gregorianCalendar(timeZone: newYork).date(
            from: DateComponents(year: 2026, month: 11, day: 22)
        )!

        appController.locationController.selectCoordinate(
            CLLocationCoordinate2D(latitude: 40.7128, longitude: -74.0060),
            name: "ニューヨーク",
            timeZoneIdentifier: newYork.identifier
        )
        starMapViewModel.setObservationDate(newYorkNight)

        await waitForLocationChangeToFinish(appController, timeZone: newYork)
        assertSelectedDate(appController, isDay: 22, in: newYork)
    }

    /// 東京を観測地とし、JST 2026/11/23 を選んだ AppController。
    /// 「今夜を追っている」扱いにならないよう、現在時刻は選択日から離しておく。
    private func makeTokyoAppControllerSelectingNovember23() -> AppController {
        let tokyo = TestTimeZones.tokyo
        let storage = InMemoryLocationStorage()
        storage.latitude = 35.6762
        storage.longitude = 139.6503
        storage.name = "東京"
        storage.timeZoneIdentifier = tokyo.identifier
        let locationController = LocationController(
            storage: storage,
            searchService: NoopLocationSearchService(),
            locationNameResolver: FixedLocationNameResolver(
                details: ResolvedLocationDetails(name: "ニューヨーク", timeZoneIdentifier: "America/New_York")
            )
        )
        let fixedNow = ObservationTimeZone.gregorianCalendar(timeZone: tokyo).date(
            from: DateComponents(year: 2026, month: 8, day: 1, hour: 12)
        )!
        let appController = AppController(
            locationController: locationController,
            // 同梱の光害グリッドを読み込むと場所変更処理の完了待ちが長くなるため、小さなグリッドを注入する
            lightPollutionService: LightPollutionService(
                gridData: makeTwoByTwoLightPollutionGrid(
                    northWestBrightness: 0.0172,
                    northEastBrightness: 0.172
                )
            ),
            calculationService: MockNightCalculationService(),
            now: { fixedNow }
        )
        appController.selectedDate = ObservationTimeZone.gregorianCalendar(timeZone: tokyo).date(
            from: DateComponents(year: 2026, month: 11, day: 23)
        )!
        return appController
    }

    private func waitForLocationChangeToFinish(_ appController: AppController, timeZone: TimeZone) async {
        await waitUntil(timeout: 2.0) {
            appController.locationController.selectedTimeZone.identifier == timeZone.identifier
                && appController.nightSummary != nil
                && !appController.isCalculating
                && !appController.isUpcomingLoading
        }
    }

    private func assertSelectedDate(
        _ appController: AppController,
        isDay day: Int,
        in timeZone: TimeZone,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let components = ObservationTimeZone.gregorianCalendar(timeZone: timeZone)
            .dateComponents([.year, .month, .day, .hour, .minute], from: appController.selectedDate)
        XCTAssertEqual(components.year, 2026, file: file, line: line)
        XCTAssertEqual(components.month, 11, file: file, line: line)
        XCTAssertEqual(components.day, day, file: file, line: line)
        XCTAssertEqual(components.hour, 0, file: file, line: line)
        XCTAssertEqual(components.minute, 0, file: file, line: line)
    }

    func test_NightCalculationService_calculateUpcomingNights_stopsAfterCancellation() async {
        let recorder = CalculationInvocationRecorder()
        let cancellation = TaskCancellationBox()
        let days = 20
        let service = NightCalculationService { date, location, _ in
            // 最初の夜の計算中に外側のタスクを取り消す。以降の夜は始まる前に取り消しを見るはず。
            if recorder.record(date) == 1 {
                cancellation.cancel()
            }
            return NightSummary(
                date: date,
                location: location,
                events: [],
                viewingWindows: [],
                moonPhaseAtMidnight: 0
            )
        }
        let location = CLLocationCoordinate2D(latitude: 35.6762, longitude: 139.6503)
        let baseDate = Calendar.current.startOfDay(for: Date())
        // 直列のエグゼキュータで動かすと、全日数の子タスクを登録し終えてから最初の子タスクが走る。
        // 取り消しは登録後に起きるので、登録済みでまだ始まっていない夜の扱いだけを確かめられる。
        let executor = SerialTaskExecutor()
        // タスクを入れ物に入れてから計算を始める。先に計算が始まると取り消せない。
        let (start, startContinuation) = AsyncStream<Void>.makeStream()

        let task = Task.detached(executorPreference: executor) {
            for await _ in start { break }
            return await service.calculateUpcomingNights(
                from: baseDate,
                location: location,
                timeZone: .current,
                days: days
            )
        }
        cancellation.set(task)
        startContinuation.yield()
        startContinuation.finish()
        let summaries = await task.value

        // 取り消した時点で計算中だった最初の夜だけが計算される。
        XCTAssertEqual(recorder.count, 1)
        // 返すのは実際に計算した夜だけ。
        XCTAssertLessThanOrEqual(summaries.count, recorder.count)
        XCTAssertTrue(Set(summaries.map(\.date)).isSubset(of: Set(recorder.dates)))
    }

    // MARK: - 天気の応答待ち

    /// 観測地を変えて天気を待っている間は、天気サービスを読み込み中にする（「データなし」と表示させない）。
    func test_locationChange_marksWeatherLoadingUntilSnapshotArrives() async {
        let locationController = makeTokyoLocationController()
        let gate = WeatherLoadGate()
        let weatherService = WeatherKitService(loader: { latitude, longitude, timeZone, _ in
            await gate.wait()
            return WeatherFetchResult(
                weatherByDate: [:],
                errorMessage: nil,
                lastModifiedDate: nil,
                locationKey: WeatherKitService.locationKey(latitude: latitude, longitude: longitude, timeZone: timeZone),
                timeZoneIdentifier: timeZone.identifier
            )
        })
        let appController = AppController(
            locationController: locationController,
            weatherService: weatherService,
            calculationService: RequestedDaysNightCalculationService(),
            now: { [self] in tokyoDate(13, 21) }
        )
        XCTAssertFalse(weatherService.isLoading)

        locationController.selectCoordinate(CLLocationCoordinate2D(latitude: 34.6937, longitude: 135.5023))

        await waitUntil(timeout: 2.0) { gate.isWaiting && appController.nightSummary != nil }
        XCTAssertTrue(weatherService.isLoading, "天気を待っている間は読み込み中")

        gate.release()

        await waitUntil(timeout: 2.0) { !weatherService.isLoading && !appController.isCalculating }
    }

    /// 天気が期限までに届かなければ、天気抜きの暫定指数を出して計算中の表示を終え、届いたら差し替える。
    func test_locationChange_whenWeatherIsSlow_publishesProvisionalIndexesAfterDeadline() async {
        let locationController = makeTokyoLocationController()
        let weatherService = GatedWeatherService()
        let sleeper = AppControllerForegroundRefreshTests.ManualSleeper()
        let appController = AppController(
            locationController: locationController,
            weatherService: weatherService,
            calculationService: RequestedDaysNightCalculationService(),
            now: { [self] in tokyoDate(13, 21) },
            delaySleep: { try await sleeper.sleep($0) }
        )

        locationController.selectCoordinate(CLLocationCoordinate2D(latitude: 34.6937, longitude: 135.5023))

        await waitUntil(timeout: 2.0) {
            weatherService.isWaiting
                && appController.nightSummary != nil
                && sleeper.requestedDelays == [AppController.provisionalIndexDelay]
        }
        XCTAssertNil(appController.starGazingIndex)
        XCTAssertTrue(appController.isCalculating)

        sleeper.resumeFirst()

        await waitUntil(timeout: 2.0) { appController.starGazingIndex != nil }
        XCTAssertEqual(appController.starGazingIndex?.hasWeatherData, false)
        XCTAssertFalse(appController.isCalculating)
        XCTAssertFalse(appController.isUpcomingLoading)
        XCTAssertFalse(appController.upcomingIndexes.isEmpty)
        XCTAssertTrue(weatherService.isWaiting, "天気はまだ届いていない")

        weatherService.release()
        try? await Task.sleep(nanoseconds: 100_000_000)

        XCTAssertNotNil(appController.starGazingIndex)
        XCTAssertFalse(appController.isCalculating)
    }

    /// 天気を待っている間に日付を変えても、再計算の完了で天気抜きの指数を一時的に出さない。
    func test_locationChange_recalculationFinishingBeforeWeather_doesNotPublishIndex() async {
        let locationController = makeTokyoLocationController()
        let weatherService = GatedWeatherService()
        let sleeper = AppControllerForegroundRefreshTests.ManualSleeper()
        let appController = AppController(
            locationController: locationController,
            weatherService: weatherService,
            calculationService: RequestedDaysNightCalculationService(),
            now: { [self] in tokyoDate(13, 21) },
            delaySleep: { try await sleeper.sleep($0) }
        )

        locationController.selectCoordinate(CLLocationCoordinate2D(latitude: 34.6937, longitude: 135.5023))
        await waitUntil(timeout: 2.0) { weatherService.isWaiting && appController.nightSummary != nil }

        let nextDate = tokyoDate(15, 0)
        appController.selectedDate = nextDate
        appController.recalculate()
        await waitUntil(timeout: 2.0) {
            guard let night = appController.nightSummary else { return false }
            return ObservationTimeZone.isDate(night.date, inSameDayAs: nextDate, timeZone: TestTimeZones.tokyo)
        }
        try? await Task.sleep(nanoseconds: 100_000_000)

        XCTAssertNil(appController.starGazingIndex, "天気が届く前に指数を出さない")
        XCTAssertTrue(appController.isCalculating)

        weatherService.release()

        await waitUntil(timeout: 2.0) { appController.starGazingIndex != nil && !appController.isCalculating }
        sleeper.cancelAll()
    }

    /// 天気を待っている間に別の地点を選ぶと、先の取得は取り消される。
    /// 取り消された側は待機中の印を下ろさないため、後の地点の天気が届いた時点で計算中の表示が終わることを確かめる。
    func test_locationChange_supersededWhileAwaitingWeather_finishesWithLatestLocation() async {
        let locationController = makeTokyoLocationController()
        let weatherService = GatedWeatherService()
        let sleeper = AppControllerForegroundRefreshTests.ManualSleeper()
        let appController = AppController(
            locationController: locationController,
            weatherService: weatherService,
            calculationService: RequestedDaysNightCalculationService(),
            now: { [self] in tokyoDate(13, 21) },
            delaySleep: { try await sleeper.sleep($0) }
        )

        locationController.selectCoordinate(CLLocationCoordinate2D(latitude: 34.6937, longitude: 135.5023))
        await waitUntil(timeout: 2.0) { weatherService.isWaiting && appController.nightSummary != nil }

        let latest = CLLocationCoordinate2D(latitude: 43.0618, longitude: 141.3545)
        locationController.selectCoordinate(latest)
        try? await Task.sleep(nanoseconds: 100_000_000)

        XCTAssertNil(appController.starGazingIndex, "後の地点の天気が届く前に指数を出さない")
        XCTAssertTrue(appController.isCalculating)

        weatherService.release()

        await waitUntil(timeout: 2.0) { appController.starGazingIndex != nil && !appController.isCalculating }
        XCTAssertNotNil(appController.starGazingIndex)
        XCTAssertFalse(appController.isCalculating)
        XCTAssertEqual(appController.nightSummary?.location.latitude ?? 0, latest.latitude, accuracy: 0.0001)
        sleeper.cancelAll()
    }

    // MARK: - 暫定のタイムゾーンで保存したお気に入り

    /// 選択中の地点のタイムゾーンが確定したら、同じ地点を暫定のタイムゾーンで保存していたお気に入りを書き換える。
    func test_timeZoneConfirmation_rewritesProvisionalFavoriteTimeZone() async throws {
        let suiteName = TestDefaultsSuite.name("test.appcontroller.favorites")
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let honolulu = CLLocationCoordinate2D(latitude: 21.3069, longitude: -157.8583)
        let provisional = FavoriteLocation(
            name: "ホノルル", latitude: honolulu.latitude, longitude: honolulu.longitude,
            timeZoneIdentifier: ApproximateTimeZoneResolver.provisionalIdentifier(for: honolulu)
        )
        let untouched = FavoriteLocation(
            name: "ロンドン", latitude: 51.5074, longitude: -0.1278, timeZoneIdentifier: "Etc/GMT"
        )
        FavoriteLocationStore(userDefaults: defaults).save([provisional, untouched])

        let storage = InMemoryLocationStorage()
        storage.latitude = 35.6762
        storage.longitude = 139.6503
        storage.name = "東京"
        storage.timeZoneIdentifier = TestTimeZones.tokyo.identifier
        let locationController = LocationController(
            storage: storage,
            searchService: NoopLocationSearchService(),
            locationNameResolver: FixedLocationNameResolver(
                details: ResolvedLocationDetails(name: "ホノルル", timeZoneIdentifier: "Pacific/Honolulu")
            )
        )
        let center = NotificationCenter()
        let appController = AppController(
            locationController: locationController,
            weatherService: CountingWeatherService(),
            calculationService: MockNightCalculationService(),
            favoriteDefaults: defaults,
            kvStore: FakeUbiquitousKeyValueStore(center: center),
            notificationCenter: center
        )

        locationController.selectCoordinate(honolulu)
        XCTAssertTrue(locationController.isSelectedTimeZoneProvisional)
        XCTAssertEqual(
            appController.favoriteStore.loadAll().first?.timeZoneIdentifier,
            provisional.timeZoneIdentifier,
            "確定するまでは書き換えない"
        )

        await waitUntil(timeout: 2.0) { !locationController.isSelectedTimeZoneProvisional }

        let favorites = appController.favoriteStore.loadAll()
        XCTAssertEqual(favorites.map(\.id), [provisional.id, untouched.id])
        XCTAssertEqual(favorites[0].timeZoneIdentifier, "Pacific/Honolulu")
        XCTAssertEqual(favorites[1].timeZoneIdentifier, "Etc/GMT", "離れた地点は変えない")
    }
}

// MARK: - 前景復帰・定期更新での外部データ再取得

@MainActor
final class AppControllerForegroundRefreshTests: XCTestCase {
    private final class Clock {
        var now = Date(timeIntervalSince1970: 1_790_000_000)
    }

    /// 待機を外から再開できる sleep の代役。
    @MainActor
    fileprivate final class ManualSleeper {
        private(set) var requestedDelays: [TimeInterval] = []
        private var continuations: [CheckedContinuation<Void, Error>] = []

        func sleep(_ delay: TimeInterval) async throws {
            requestedDelays.append(delay)
            try await withCheckedThrowingContinuation { continuations.append($0) }
        }

        func resumeFirst() {
            guard !continuations.isEmpty else { return }
            continuations.removeFirst().resume()
        }

        func cancelAll() {
            let pending = continuations
            continuations.removeAll()
            pending.forEach { $0.resume(throwing: CancellationError()) }
        }
    }

    func test_sceneActivation_withinInterval_doesNotRefetchWeather() async {
        let clock = Clock()
        let weather = CountingWeatherService()
        let appController = makeAppController(weather: weather, clock: clock)

        appController.onStart(referenceDate: clock.now)
        await waitUntil { weather.fetchCount == 1 }

        clock.now = clock.now.addingTimeInterval(AppController.automaticRefreshInterval - 60)
        appController.handleSceneDidBecomeActive(referenceDate: clock.now)
        await settle()

        XCTAssertEqual(weather.fetchCount, 1, "30 分以内の前景復帰では取り直さない")
    }

    func test_sceneActivation_afterInterval_refetchesWeather() async {
        let clock = Clock()
        let weather = CountingWeatherService()
        let appController = makeAppController(weather: weather, clock: clock)

        appController.onStart(referenceDate: clock.now)
        await waitUntil { weather.fetchCount == 1 }

        clock.now = clock.now.addingTimeInterval(AppController.automaticRefreshInterval)
        appController.handleSceneDidBecomeActive(referenceDate: clock.now)

        await waitUntil { weather.fetchCount == 2 }
        XCTAssertEqual(weather.fetchCount, 2)
    }

    func test_sceneActivation_afterFailedFetch_refetchesWithinInterval() async {
        let clock = Clock()
        let weather = CountingWeatherService()
        weather.errorMessageAfterFetch = "オフライン"
        let appController = makeAppController(weather: weather, clock: clock)

        appController.onStart(referenceDate: clock.now)
        await waitUntil { weather.fetchCount == 1 && weather.errorMessage != nil }

        weather.errorMessageAfterFetch = nil
        clock.now = clock.now.addingTimeInterval(60)
        appController.handleSceneDidBecomeActive(referenceDate: clock.now)

        await waitUntil { weather.fetchCount == 2 }
        XCTAssertEqual(weather.fetchCount, 2, "取得失敗の直後は 30 分以内でも取り直す")
    }

    /// キャッシュから返した天気で場所変更を反映しても、自動更新の間引きは元の取得時刻を基準にする。
    func test_sceneActivation_afterLocationRefreshFromStaleCache_refetchesWeather() async {
        let clock = Clock()
        let weather = CountingWeatherService()
        let appController = makeAppController(weather: weather, clock: clock)

        appController.onStart(referenceDate: clock.now)
        await waitUntil { weather.fetchCount == 1 }

        let cachedAt = clock.now.addingTimeInterval(-(AppController.automaticRefreshInterval + 60))
        appController.applyLocationRefresh(
            makePayload(appController: appController, cachedAt: cachedAt),
            disposition: .applyAll
        )
        clock.now = clock.now.addingTimeInterval(60)
        appController.handleSceneDidBecomeActive(referenceDate: clock.now)

        await waitUntil { weather.fetchCount == 2 }
        XCTAssertEqual(weather.fetchCount, 2, "キャッシュ由来の結果では取得時刻を延ばさない")
    }

    func test_sceneActivation_afterLocationRefreshWithFreshWeather_doesNotRefetch() async {
        let clock = Clock()
        let weather = CountingWeatherService()
        let appController = makeAppController(weather: weather, clock: clock)

        appController.onStart(referenceDate: clock.now)
        await waitUntil { weather.fetchCount == 1 }

        appController.applyLocationRefresh(
            makePayload(appController: appController, cachedAt: nil),
            disposition: .applyAll
        )
        clock.now = clock.now.addingTimeInterval(60)
        appController.handleSceneDidBecomeActive(referenceDate: clock.now)
        await settle()

        XCTAssertEqual(weather.fetchCount, 1, "新しく取得した直後は取り直さない")
    }

    func test_manualRefresh_isNotThrottled() async {
        let clock = Clock()
        let weather = CountingWeatherService()
        let appController = makeAppController(weather: weather, clock: clock)

        appController.onStart(referenceDate: clock.now)
        await waitUntil { weather.fetchCount == 1 }

        appController.refreshExternalDataInBackground()

        await waitUntil { weather.fetchCount == 2 }
        XCTAssertEqual(weather.fetchCount, 2, "利用者の明示的な更新は間引かない")
    }

    func test_foregroundRefresh_refetchesEachInterval_untilStopped() async {
        let clock = Clock()
        let weather = CountingWeatherService()
        let sleeper = ManualSleeper()
        let appController = makeAppController(weather: weather, clock: clock, sleeper: sleeper)

        appController.onStart(referenceDate: clock.now)
        await waitUntil { weather.fetchCount == 1 }

        appController.startForegroundRefresh()
        appController.startForegroundRefresh()  // 二重開始でもループは 1 本
        await waitUntil { sleeper.requestedDelays.count == 1 }
        XCTAssertEqual(sleeper.requestedDelays, [AppController.automaticRefreshInterval])

        clock.now = clock.now.addingTimeInterval(AppController.automaticRefreshInterval)
        sleeper.resumeFirst()
        await waitUntil { weather.fetchCount == 2 && sleeper.requestedDelays.count == 2 }

        appController.stopForegroundRefresh()
        sleeper.cancelAll()
        clock.now = clock.now.addingTimeInterval(AppController.automaticRefreshInterval)
        await settle()

        XCTAssertEqual(weather.fetchCount, 2, "停止後は取り直さない")
        XCTAssertEqual(sleeper.requestedDelays.count, 2)
    }

    // MARK: - 天気の取得失敗からの復旧

    /// 天気の取得に失敗している間は、前面にある限り 1 分 → 2 分 → 5 分の間隔で取り直し、成功したらやめる。
    func test_weatherFailure_retriesWithBackoffWhileForeground_andStopsOnSuccess() async {
        let clock = Clock()
        let weather = CountingWeatherService()
        weather.errorMessageAfterFetch = "オフライン"
        let foregroundSleeper = ManualSleeper()
        let retrySleeper = ManualSleeper()
        let appController = makeAppController(
            weather: weather, clock: clock, sleeper: foregroundSleeper, delaySleeper: retrySleeper
        )

        appController.onStart(referenceDate: clock.now)
        await waitUntil { weather.fetchCount == 1 }
        appController.startForegroundRefresh()
        await waitUntil { retrySleeper.requestedDelays == [60] }

        retrySleeper.resumeFirst()
        await waitUntil { weather.fetchCount == 2 && retrySleeper.requestedDelays == [60, 120] }

        retrySleeper.resumeFirst()
        await waitUntil { weather.fetchCount == 3 && retrySleeper.requestedDelays == [60, 120, 300] }

        // 回線が戻って取得に成功すると、次の再試行は予約しない。
        weather.errorMessageAfterFetch = nil
        retrySleeper.resumeFirst()
        await waitUntil { weather.fetchCount == 4 }
        await settle()
        XCTAssertEqual(retrySleeper.requestedDelays, [60, 120, 300])
        XCTAssertNil(weather.errorMessage)

        // 次に失敗したときは、間隔を最初からやり直す。
        weather.errorMessageAfterFetch = "オフライン"
        appController.refreshExternalDataInBackground()
        await waitUntil { retrySleeper.requestedDelays == [60, 120, 300, 60] }

        appController.stopForegroundRefresh()
        foregroundSleeper.cancelAll()
        retrySleeper.cancelAll()
    }

    /// 前面にない間は、失敗していても再試行を予約しない。
    func test_weatherFailure_doesNotRetryWhileNotForeground() async {
        let clock = Clock()
        let weather = CountingWeatherService()
        weather.errorMessageAfterFetch = "オフライン"
        let retrySleeper = ManualSleeper()
        let appController = makeAppController(weather: weather, clock: clock, delaySleeper: retrySleeper)

        appController.onStart(referenceDate: clock.now)
        await waitUntil { weather.fetchCount == 1 }
        await settle()

        XCTAssertTrue(retrySleeper.requestedDelays.isEmpty)
    }

    // MARK: - 日付の切り替わり（macOS）

    #if os(macOS)
    /// macOS ではウィンドウを開いたまま日付が変わるため、システムの通知で「今日」を進める。
    func test_calendarDayChangedNotification_advancesTrackedObservationDate() async {
        let clock = Clock()
        let weather = CountingWeatherService()
        let center = NotificationCenter()
        let appController = makeAppController(weather: weather, clock: clock, notificationCenter: center)

        appController.onStart(referenceDate: clock.now)
        await waitUntil { weather.fetchCount == 1 }
        let initialDate = appController.selectedDate
        // 通知の購読が始まるのを待つ。
        await settle()

        clock.now = clock.now.addingTimeInterval(2 * 24 * 60 * 60)
        center.post(name: .NSCalendarDayChanged, object: nil)

        await waitUntil(timeout: 2.0) { appController.selectedDate > initialDate }
    }
    #endif

    // MARK: - Helpers

    private func makeAppController(
        weather: CountingWeatherService,
        clock: Clock,
        sleeper: ManualSleeper? = nil,
        delaySleeper: ManualSleeper? = nil,
        notificationCenter: NotificationCenter = .default
    ) -> AppController {
        let tokyo = TestTimeZones.tokyo
        let storage = AppControllerTests.InMemoryLocationStorage()
        storage.latitude = 35.6
        storage.longitude = 139.7
        storage.timeZoneIdentifier = tokyo.identifier
        let locationController = LocationController(
            storage: storage,
            searchService: AppControllerTests.NoopLocationSearchService(),
            locationNameResolver: AppControllerTests.FixedLocationNameResolver(
                details: ResolvedLocationDetails(name: "東京", timeZoneIdentifier: tokyo.identifier)
            )
        )
        return AppController(
            locationController: locationController,
            weatherService: weather,
            calculationService: MockNightCalculationService(),
            notificationCenter: notificationCenter,
            now: { clock.now },
            foregroundRefreshSleep: { delay in
                if let sleeper {
                    try await sleeper.sleep(delay)
                } else {
                    try await Task.sleep(for: .seconds(delay))
                }
            },
            delaySleep: { delay in
                if let delaySleeper {
                    try await delaySleeper.sleep(delay)
                } else {
                    try await Task.sleep(for: .seconds(delay))
                }
            }
        )
    }

    private func makePayload(appController: AppController, cachedAt: Date?) -> AppController.LocationRefreshPayload {
        let tokyo = TestTimeZones.tokyo
        let night = makeNightSummary(
            date: ObservationTimeZone.startOfDay(for: appController.selectedDate, timeZone: tokyo),
            timeZoneIdentifier: tokyo.identifier
        )
        return AppController.LocationRefreshPayload(
            nightSummary: night,
            upcomingNights: [],
            weatherResult: WeatherFetchResult(
                weatherByDate: [:],
                errorMessage: nil,
                lastModifiedDate: nil,
                locationKey: "",
                timeZoneIdentifier: tokyo.identifier,
                cachedAt: cachedAt
            ),
            lightPollutionResult: LightPollutionService.FetchResult(
                bortleClass: nil,
                fetchFailed: false
            ),
            starGazingIndex: appController.makeStarGazingIndex(nightSummary: night, weatherByDate: [:], bortleClass: nil),
            upcomingIndexes: [:]
        )
    }

    /// 非同期で走る更新タスクに実行機会を与える。
    private func settle() async {
        for _ in 0..<20 { await Task.yield() }
        try? await Task.sleep(nanoseconds: 50_000_000)
    }

    private func waitUntil(
        timeout: TimeInterval = 1.0,
        file: StaticString = #filePath,
        line: UInt = #line,
        condition: @escaping @MainActor () -> Bool
    ) async {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTFail("条件を満たすまでにタイムアウトしました", file: file, line: line)
    }
}

/// `fetchWeather` の呼び出し回数だけを数える天気サービス。
@MainActor
@Observable
private final class CountingWeatherService: WeatherProviding {
    var weatherByDate: [String: DayWeatherSummary] = [:]
    var isLoading = false
    var errorMessage: String?
    var currentTemperatureCelsius: Double?

    private(set) var fetchCount = 0
    /// 取得後に設定するエラー文言。nil なら取得成功として扱う。
    var errorMessageAfterFetch: String?


    func fetchWeather(latitude: Double, longitude: Double, timeZone: TimeZone) async {
        fetchCount += 1
        errorMessage = errorMessageAfterFetch
    }

    func summary(for date: Date) -> DayWeatherSummary? { nil }

    func fetchWeatherSnapshot(latitude: Double, longitude: Double, timeZone: TimeZone) async -> WeatherFetchResult {
        WeatherFetchResult(
            weatherByDate: [:],
            errorMessage: nil,
            lastModifiedDate: nil,
            locationKey: "",
            timeZoneIdentifier: timeZone.identifier
        )
    }

    func applyFetchResult(_ result: WeatherFetchResult) {}

    func summary(for date: Date, from weatherByDate: [String: DayWeatherSummary], timeZone: TimeZone) -> DayWeatherSummary? {
        nil
    }

    func isForecastOutOfRange(for date: Date, in weatherByDate: [String: DayWeatherSummary], timeZone: TimeZone) -> Bool {
        false
    }

    func dateKey(_ date: Date, timeZone: TimeZone) -> String { "" }

    func prepareForLocationChange(latitude: Double, longitude: Double, timeZone: TimeZone) {}
}

/// `release()` まで取得を待たせる門。WeatherKitService の取得処理に差し込む。
@MainActor
private final class WeatherLoadGate {
    private var continuations: [CheckedContinuation<Void, Never>] = []
    private var isReleased = false
    var isWaiting: Bool { !continuations.isEmpty }

    func wait() async {
        guard !isReleased else { return }
        await withCheckedContinuation { continuations.append($0) }
    }

    func release() {
        isReleased = true
        let pending = continuations
        continuations = []
        pending.forEach { $0.resume() }
    }
}

/// `fetchWeatherSnapshot` を `release()` まで待たせる天気サービス。応答の遅い回線を再現する。
@MainActor
@Observable
private final class GatedWeatherService: WeatherProviding {
    var weatherByDate: [String: DayWeatherSummary] = [:]
    var isLoading = false
    var errorMessage: String?
    var currentTemperatureCelsius: Double?

    @ObservationIgnored private var continuations: [CheckedContinuation<Void, Never>] = []
    @ObservationIgnored private var isReleased = false
    var isWaiting: Bool { !continuations.isEmpty }

    func release() {
        isReleased = true
        continuations.forEach { $0.resume() }
        continuations = []
    }

    func fetchWeather(latitude: Double, longitude: Double, timeZone: TimeZone) async {}

    func summary(for date: Date) -> DayWeatherSummary? { nil }

    func fetchWeatherSnapshot(latitude: Double, longitude: Double, timeZone: TimeZone) async -> WeatherFetchResult {
        if !isReleased {
            await withCheckedContinuation { continuations.append($0) }
        }
        return WeatherFetchResult(
            weatherByDate: [:],
            errorMessage: nil,
            lastModifiedDate: nil,
            locationKey: "",
            timeZoneIdentifier: timeZone.identifier
        )
    }

    func applyFetchResult(_ result: WeatherFetchResult) {}

    func summary(for date: Date, from weatherByDate: [String: DayWeatherSummary], timeZone: TimeZone) -> DayWeatherSummary? {
        nil
    }

    func isForecastOutOfRange(for date: Date, in weatherByDate: [String: DayWeatherSummary], timeZone: TimeZone) -> Bool {
        false
    }

    func dateKey(_ date: Date, timeZone: TimeZone) -> String { "" }

    func prepareForLocationChange(latitude: Double, longitude: Double, timeZone: TimeZone) {}
}

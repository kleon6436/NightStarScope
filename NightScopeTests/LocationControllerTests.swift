import XCTest
import CoreLocation
// テスト用 actor が MKMapItem（SDK 上 Sendable 未対応）を返すため。
@preconcurrency import MapKit
@testable import NightScope

@MainActor
final class LocationControllerTests: XCTestCase {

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

    final class InMemoryLocationStorage: LocationStorage {
        var latitude: Double?
        var longitude: Double?
        var name: String?
        var timeZoneIdentifier: String?
    }

    enum MockLocationSearchError: Error {
        case failed
    }

    actor MockLocationSearchService: LocationSearchServicing {
        let result: Result<[MKMapItem], Error>
        private var lastQuery: String?

        init(result: Result<[MKMapItem], Error>) {
            self.result = result
        }

        func search(query: String) async throws -> [MKMapItem] {
            lastQuery = query
            return try result.get()
        }

        func getLastQuery() -> String? {
            lastQuery
        }
    }

    actor MockLocationNameResolver: LocationNameResolving {
        let resolvedName: String
        let timeZoneIdentifier: String?
        private var lastCoordinate: CLLocationCoordinate2D?

        init(resolvedName: String, timeZoneIdentifier: String? = nil) {
            self.resolvedName = resolvedName
            self.timeZoneIdentifier = timeZoneIdentifier
        }

        func resolveDetails(for coordinate: CLLocationCoordinate2D) async -> ResolvedLocationDetails {
            lastCoordinate = coordinate
            return ResolvedLocationDetails(name: resolvedName, timeZoneIdentifier: timeZoneIdentifier)
        }

        func getLastCoordinate() -> CLLocationCoordinate2D? {
            lastCoordinate
        }
    }

    actor DelayedLocationNameResolver: LocationNameResolving {
        let details: ResolvedLocationDetails
        let delayNanoseconds: UInt64

        init(details: ResolvedLocationDetails, delayNanoseconds: UInt64) {
            self.details = details
            self.delayNanoseconds = delayNanoseconds
        }

        func resolveDetails(for coordinate: CLLocationCoordinate2D) async -> ResolvedLocationDetails {
            if delayNanoseconds > 0 {
                try? await Task.sleep(nanoseconds: delayNanoseconds)
            }
            return details
        }
    }

    actor SequencedLocationNameResolver: LocationNameResolving {
        private let resolvedNames: [String]
        private let delaysInNanoseconds: [UInt64]
        private var callCount = 0

        init(resolvedNames: [String], delaysInNanoseconds: [UInt64]) {
            self.resolvedNames = resolvedNames
            self.delaysInNanoseconds = delaysInNanoseconds
        }

        func resolveDetails(for coordinate: CLLocationCoordinate2D) async -> ResolvedLocationDetails {
            let index = callCount
            callCount += 1
            let delay = index < delaysInNanoseconds.count ? delaysInNanoseconds[index] : 0
            if delay > 0 {
                try? await Task.sleep(nanoseconds: delay)
            }
            let name = index < resolvedNames.count ? resolvedNames[index] : "現在地"
            return ResolvedLocationDetails(name: name, timeZoneIdentifier: nil)
        }

        func getCallCount() -> Int {
            callCount
        }
    }

    actor DelayedQueryLocationSearchService: LocationSearchServicing {
        private var queries: [String] = []

        func search(query: String) async throws -> [MKMapItem] {
            queries.append(query)

            if query == "tok" {
                try? await Task.sleep(nanoseconds: 500_000_000)
                return [makeTestMapItem(latitude: 35.0, longitude: 139.0, name: "旧結果")]
            }

            if query == "tokyo" {
                try? await Task.sleep(nanoseconds: 1_000_000)
                return [makeTestMapItem(latitude: 35.6762, longitude: 139.6503, name: "最新結果")]
            }

            return []
        }

        func getQueries() -> [String] {
            queries
        }
    }

    actor CountingLocationSearchService: LocationSearchServicing {
        private let delayInNanoseconds: UInt64
        private var queries: [String] = []

        init(delayInNanoseconds: UInt64 = 300_000_000) {
            self.delayInNanoseconds = delayInNanoseconds
        }

        func search(query: String) async throws -> [MKMapItem] {
            queries.append(query)
            if delayInNanoseconds > 0 {
                try? await Task.sleep(nanoseconds: delayInNanoseconds)
            }

            let item = makeTestMapItem(latitude: 35.6762, longitude: 139.6503, name: query)
            return [item]
        }

        func getQueries() -> [String] {
            queries
        }
    }

    func test_UserDefaultsLocationStorage_zeroCoordinatesRoundTrip() {
        let suiteName = TestDefaultsSuite.name("LocationControllerTests")
        guard let userDefaults = UserDefaults(suiteName: suiteName) else {
            return XCTFail("テスト用 UserDefaults を生成できませんでした")
        }
        defer {
            userDefaults.removePersistentDomain(forName: suiteName)
        }

        let storage = UserDefaultsLocationStorage(userDefaults: userDefaults)
        storage.latitude = 0
        storage.longitude = 0

        XCTAssertEqual(storage.latitude, 0)
        XCTAssertEqual(storage.longitude, 0)
    }

    func test_LocationController_init_ignoresInvalidPersistedCoordinateAndClearsStorage() {
        let storage = InMemoryLocationStorage()
        storage.latitude = 90.0522
        storage.longitude = -62.2437
        storage.name = "破損した場所"
        storage.timeZoneIdentifier = "America/Halifax"

        let sut = LocationController(
            storage: storage,
            searchService: MockLocationSearchService(result: .success([])),
            locationNameResolver: MockLocationNameResolver(resolvedName: "東京")
        )

        XCTAssertEqual(sut.selectedLocation.latitude, 35.6762, accuracy: 0.000001)
        XCTAssertEqual(sut.selectedLocation.longitude, 139.6503, accuracy: 0.000001)
        XCTAssertEqual(sut.locationName, L10n.tr("東京"))
        XCTAssertNil(storage.latitude)
        XCTAssertNil(storage.longitude)
        XCTAssertNil(storage.name)
        XCTAssertNil(storage.timeZoneIdentifier)
    }

    func test_LocationController_init_replacesPersistedProvisionalTimeZoneWithHeuristicIdentifier() {
        let storage = InMemoryLocationStorage()
        storage.latitude = 34.0522
        storage.longitude = -118.2437
        storage.name = "ロサンゼルス"
        storage.timeZoneIdentifier = "Etc/GMT+8"

        let sut = LocationController(
            storage: storage,
            searchService: MockLocationSearchService(result: .success([])),
            locationNameResolver: MockLocationNameResolver(resolvedName: "ロサンゼルス")
        )

        XCTAssertEqual(sut.selectedTimeZone.identifier, "America/Los_Angeles")
        XCTAssertNil(storage.timeZoneIdentifier)
    }

    func test_LocationController_init_clearsPersistedProvisionalTimeZoneWhenOnlyProvisionalFallbackExists() {
        let storage = InMemoryLocationStorage()
        storage.latitude = 0.0
        storage.longitude = 150.0
        storage.name = "赤道付近"
        storage.timeZoneIdentifier = "Etc/GMT-10"

        let sut = LocationController(
            storage: storage,
            searchService: MockLocationSearchService(result: .success([])),
            locationNameResolver: MockLocationNameResolver(resolvedName: "赤道付近")
        )

        XCTAssertEqual(sut.selectedTimeZone.identifier, "Etc/GMT-10")
        XCTAssertNil(storage.timeZoneIdentifier)
    }

    func test_LocationController_init_usesHeuristicTimeZoneWithoutPersistingIt() {
        let storage = InMemoryLocationStorage()
        storage.latitude = 34.0522
        storage.longitude = -118.2437
        storage.name = "ロサンゼルス"

        let sut = LocationController(
            storage: storage,
            searchService: MockLocationSearchService(result: .success([])),
            locationNameResolver: MockLocationNameResolver(resolvedName: "ロサンゼルス")
        )

        XCTAssertEqual(sut.selectedTimeZone.identifier, "America/Los_Angeles")
        XCTAssertNil(storage.timeZoneIdentifier)
    }

    func test_LocationController_search_success_updatesResults() async {
        let coordinate = CLLocationCoordinate2D(latitude: 35.6812, longitude: 139.7671)
        let item = makeTestMapItem(latitude: coordinate.latitude, longitude: coordinate.longitude, name: "東京駅")

        let storage = InMemoryLocationStorage()
        let searchService = MockLocationSearchService(result: .success([item]))
        let resolver = MockLocationNameResolver(resolvedName: "東京")
        let sut = LocationController(storage: storage, searchService: searchService, locationNameResolver: resolver)

        sut.search(query: "東京駅")

        await waitUntil {
            sut.isSearching == false && sut.searchResults.count == 1
        }

        let lastQuery = await searchService.getLastQuery()
        XCTAssertEqual(lastQuery, "東京駅")
        XCTAssertEqual(sut.searchResults.first?.name, "東京駅")
    }

    func test_LocationController_search_failure_setsFailureState() async {
        let storage = InMemoryLocationStorage()
        let searchService = MockLocationSearchService(result: .failure(MockLocationSearchError.failed))
        let resolver = MockLocationNameResolver(resolvedName: "東京")
        let sut = LocationController(storage: storage, searchService: searchService, locationNameResolver: resolver)
        sut.searchResults = [makeTestMapItem(latitude: 0, longitude: 0)]

        sut.search(query: "invalid")

        await waitUntil {
            sut.searchState.phase == .failure
        }

        let lastQuery = await searchService.getLastQuery()
        XCTAssertEqual(lastQuery, "invalid")
        XCTAssertTrue(sut.searchResults.isEmpty)
        XCTAssertEqual(sut.searchState.query, "invalid")
        XCTAssertNotNil(sut.searchState.errorMessage)
    }

    func test_LocationController_search_trimsWhitespaceAndNewline() async {
        let coordinate = CLLocationCoordinate2D(latitude: 35.6812, longitude: 139.7671)
        let item = makeTestMapItem(latitude: coordinate.latitude, longitude: coordinate.longitude, name: "東京駅")

        let storage = InMemoryLocationStorage()
        let searchService = MockLocationSearchService(result: .success([item]))
        let resolver = MockLocationNameResolver(resolvedName: "東京")
        let sut = LocationController(storage: storage, searchService: searchService, locationNameResolver: resolver)

        sut.search(query: "  東京駅\n")

        await waitUntil {
            sut.isSearching == false && sut.searchResults.count == 1
        }

        let lastQuery = await searchService.getLastQuery()
        XCTAssertEqual(lastQuery, "東京駅")
    }

    func test_LocationController_search_latestQueryResultWins() async {
        let storage = InMemoryLocationStorage()
        let searchService = DelayedQueryLocationSearchService()
        let resolver = MockLocationNameResolver(resolvedName: "東京")
        let sut = LocationController(storage: storage, searchService: searchService, locationNameResolver: resolver)

        sut.search(query: "tok")
        // デバウンス (300ms) を過ぎて "tok" の検索が始まってから次の入力を送る
        try? await Task.sleep(nanoseconds: 350_000_000)
        sut.search(query: "tokyo")

        await waitUntil(timeout: 2.0) {
            sut.isSearching == false && sut.searchResults.first?.name == "最新結果"
        }

        try? await Task.sleep(nanoseconds: 120_000_000)

        XCTAssertEqual(sut.searchResults.first?.name, "最新結果")
        let queries = await searchService.getQueries()
        XCTAssertTrue(queries.contains("tok"))
        XCTAssertEqual(queries.last, "tokyo")
    }

    func test_LocationController_search_sameNormalizedQueryWhileSearching_skipsRedundantRequest() async {
        let storage = InMemoryLocationStorage()
        let searchService = CountingLocationSearchService(delayInNanoseconds: 300_000_000)
        let resolver = MockLocationNameResolver(resolvedName: "東京")
        let sut = LocationController(storage: storage, searchService: searchService, locationNameResolver: resolver)

        sut.search(query: "tokyo")
        try? await Task.sleep(nanoseconds: 30_000_000)
        sut.search(query: "  tokyo\n")

        await waitUntil(timeout: 2.0) {
            sut.isSearching == false && sut.searchResults.first?.name == "tokyo"
        }

        let queries = await searchService.getQueries()
        XCTAssertEqual(queries, ["tokyo"])
    }

    func test_LocationController_search_newQueryKeepsPreviousResultsWhileLoading() {
        let storage = InMemoryLocationStorage()
        let searchService = MockLocationSearchService(result: .success([]))
        let resolver = MockLocationNameResolver(resolvedName: "東京")
        let sut = LocationController(storage: storage, searchService: searchService, locationNameResolver: resolver)
        let previousResults = [makeTestMapItem(latitude: 35.0, longitude: 139.0, name: "Tokyo")]
        sut.searchResults = previousResults

        sut.search(query: "Osaka")

        XCTAssertTrue(sut.isSearching)
        XCTAssertEqual(sut.searchResults.count, previousResults.count)
        XCTAssertEqual(sut.searchResults.first?.name, previousResults.first?.name)
        XCTAssertEqual(sut.searchState.phase, .loading)
        XCTAssertEqual(sut.searchState.query, "Osaka")
    }

    func test_LocationController_clearSearch_idlesSearchStateImmediately() {
        let storage = InMemoryLocationStorage()
        let searchService = MockLocationSearchService(result: .success([]))
        let resolver = MockLocationNameResolver(resolvedName: "東京")
        let sut = LocationController(storage: storage, searchService: searchService, locationNameResolver: resolver)
        let previousResults = [makeTestMapItem(
            latitude: 35.0, longitude: 139.0,
            name: "Tokyo"
        )]
        sut.searchResults = previousResults

        sut.clearSearch()

        XCTAssertFalse(sut.isSearching)
        XCTAssertEqual(sut.searchState.phase, .idle)
        XCTAssertTrue(sut.searchResults.isEmpty)
    }

    func test_LocationController_clearSearch_preventsStaleResultFromAppearing() async {
        let storage = InMemoryLocationStorage()
        let searchService = CountingLocationSearchService(delayInNanoseconds: 300_000_000)
        let resolver = MockLocationNameResolver(resolvedName: "東京")
        let sut = LocationController(storage: storage, searchService: searchService, locationNameResolver: resolver)

        sut.search(query: "tokyo")
        // デバウンス(150ms)が終わってサービス呼び出しが始まるのを待つ
        try? await Task.sleep(nanoseconds: 170_000_000)
        XCTAssertTrue(sut.isSearching, "検索中のはず")

        sut.clearSearch()
        XCTAssertEqual(sut.searchState.phase, .idle, "clearSearch 直後は idle のはず")
        XCTAssertTrue(sut.searchResults.isEmpty)

        // サービスの遅延(300ms)が完了するのを十分に待ち、stale 結果が復活しないことを確認
        try? await Task.sleep(nanoseconds: 400_000_000)
        XCTAssertEqual(sut.searchState.phase, .idle, "stale 結果で上書きされないはず")
        XCTAssertTrue(sut.searchResults.isEmpty)
    }

    func test_MapItemLocationDetailsExtractor_usesMapItemTimeZone() {
        let coordinate = CLLocationCoordinate2D(latitude: 34.0522, longitude: -118.2437)
        let item = makeTestMapItem(latitude: coordinate.latitude, longitude: coordinate.longitude, name: "ロサンゼルス")
        item.timeZone = TimeZone(identifier: "America/Los_Angeles")

        let details = MapItemLocationDetailsExtractor.details(from: item)

        XCTAssertEqual(details.name, "ロサンゼルス")
        XCTAssertEqual(details.timeZoneIdentifier, "America/Los_Angeles")
    }

    func test_LocationController_select_prefersMapItemTimeZoneWhenResolverOmitsTimeZone() async {
        let storage = InMemoryLocationStorage()
        let searchService = MockLocationSearchService(result: .success([]))
        let resolver = MockLocationNameResolver(resolvedName: "ロサンゼルス", timeZoneIdentifier: nil)
        let sut = LocationController(storage: storage, searchService: searchService, locationNameResolver: resolver)

        let coordinate = CLLocationCoordinate2D(latitude: 34.0522, longitude: -118.2437)
        let item = makeTestMapItem(latitude: coordinate.latitude, longitude: coordinate.longitude, name: "Los Angeles")
        item.timeZone = TimeZone(identifier: "America/Los_Angeles")

        sut.select(item)

        await waitUntil {
            sut.selectedTimeZone.identifier == "America/Los_Angeles"
                && sut.locationName == "ロサンゼルス"
        }

        XCTAssertEqual(storage.timeZoneIdentifier, "America/Los_Angeles")
    }

    func test_LocationController_select_recommitsWhenResolverCorrectsTimeZone() async {
        let storage = InMemoryLocationStorage()
        let searchService = MockLocationSearchService(result: .success([]))
        let resolver = DelayedLocationNameResolver(
            details: ResolvedLocationDetails(
                name: "フェニックス",
                timeZoneIdentifier: "America/Phoenix"
            ),
            delayNanoseconds: 80_000_000
        )
        let sut = LocationController(storage: storage, searchService: searchService, locationNameResolver: resolver)
        let coordinate = CLLocationCoordinate2D(latitude: 33.4484, longitude: -112.0740)
        let item = makeTestMapItem(latitude: coordinate.latitude, longitude: coordinate.longitude, name: "Phoenix")
        item.timeZone = TimeZone(identifier: "America/Los_Angeles")

        let initialUpdateID = sut.locationUpdateID
        sut.select(item)
        let committedUpdateID = sut.locationUpdateID

        XCTAssertNotEqual(committedUpdateID, initialUpdateID)
        XCTAssertEqual(sut.selectedTimeZone.identifier, "America/Los_Angeles")

        await waitUntil(timeout: 2.0) {
            sut.selectedTimeZone.identifier == "America/Phoenix"
                && sut.locationUpdateID != committedUpdateID
        }

        XCTAssertEqual(sut.locationName, "フェニックス")
        XCTAssertEqual(storage.timeZoneIdentifier, "America/Phoenix")
    }

    func test_LocationController_select_updatesCenterTriggerAndResolvedName_andStopsLocating() async {
        let storage = InMemoryLocationStorage()
        let searchService = MockLocationSearchService(result: .success([]))
        let resolver = MockLocationNameResolver(resolvedName: "新宿区")
        let sut = LocationController(storage: storage, searchService: searchService, locationNameResolver: resolver)

        let coordinate = CLLocationCoordinate2D(latitude: 35.6938, longitude: 139.7034)
        let item = makeTestMapItem(latitude: coordinate.latitude, longitude: coordinate.longitude, name: "新宿駅")
        let baseTrigger = sut.currentLocationCenterTrigger

        sut.searchResults = [item]
        sut.isSearching = true
        sut.isLocating = true
        sut.select(item)

        await waitUntil {
            sut.locationName == "新宿区"
        }

        XCTAssertEqual(sut.selectedLocation.latitude, coordinate.latitude, accuracy: 0.000001)
        XCTAssertEqual(sut.selectedLocation.longitude, coordinate.longitude, accuracy: 0.000001)
        XCTAssertEqual(sut.currentLocationCenterTrigger, baseTrigger + 1)
        XCTAssertFalse(sut.isSearching)
        XCTAssertTrue(sut.searchResults.isEmpty)
        XCTAssertFalse(sut.isLocating)
        guard let resolvedLatitude = await resolver.getLastCoordinate()?.latitude else {
            return XCTFail("resolver に座標が渡されていません")
        }
        XCTAssertEqual(resolvedLatitude, coordinate.latitude, accuracy: 0.000001)
    }

    func test_LocationController_selectCoordinate_updatesNameWithoutCenterIncrement() async {
        let storage = InMemoryLocationStorage()
        let searchService = MockLocationSearchService(result: .success([]))
        let resolver = MockLocationNameResolver(resolvedName: "渋谷区")
        let sut = LocationController(storage: storage, searchService: searchService, locationNameResolver: resolver)

        let baseTrigger = sut.currentLocationCenterTrigger
        let coordinate = CLLocationCoordinate2D(latitude: 35.6580, longitude: 139.7016)
        sut.isLocating = true
        sut.selectCoordinate(coordinate)

        await waitUntil {
            sut.locationName == "渋谷区"
        }

        XCTAssertEqual(sut.currentLocationCenterTrigger, baseTrigger)
        XCTAssertFalse(sut.isLocating)
        XCTAssertEqual(sut.selectedLocation.latitude, coordinate.latitude, accuracy: 0.000001)
        XCTAssertEqual(sut.selectedLocation.longitude, coordinate.longitude, accuracy: 0.000001)
        guard let storedLatitude = storage.latitude,
              let storedLongitude = storage.longitude else {
            return XCTFail("選択座標が storage に保存されていません")
        }
        XCTAssertEqual(storedLatitude, coordinate.latitude, accuracy: 0.000001)
        XCTAssertEqual(storedLongitude, coordinate.longitude, accuracy: 0.000001)
    }

    func test_LocationController_selectCoordinate_usesManualSelectionFallbackNameWhenResolverCannotNameLocation() async {
        let storage = InMemoryLocationStorage()
        let searchService = MockLocationSearchService(result: .success([]))
        let resolver = MockLocationNameResolver(resolvedName: "", timeZoneIdentifier: nil)
        let sut = LocationController(storage: storage, searchService: searchService, locationNameResolver: resolver)
        let coordinate = CLLocationCoordinate2D(latitude: 35.0, longitude: 139.0)
        let expectedFallbackName = L10n.tr("選択した地点")

        sut.selectCoordinate(coordinate)

        await waitUntil {
            sut.locationName == expectedFallbackName
        }

        XCTAssertEqual(sut.locationName, expectedFallbackName)
    }

    func test_LocationController_selectCoordinate_updatesResolvedTimeZone() async {
        let storage = InMemoryLocationStorage()
        let searchService = MockLocationSearchService(result: .success([]))
        let resolver = MockLocationNameResolver(
            resolvedName: "ロサンゼルス",
            timeZoneIdentifier: "America/Los_Angeles"
        )
        let sut = LocationController(storage: storage, searchService: searchService, locationNameResolver: resolver)
        let coordinate = CLLocationCoordinate2D(latitude: 34.0522, longitude: -118.2437)

        sut.selectCoordinate(coordinate)

        await waitUntil {
            sut.locationName == "ロサンゼルス"
                && sut.selectedTimeZone.identifier == "America/Los_Angeles"
        }

        XCTAssertEqual(storage.timeZoneIdentifier, "America/Los_Angeles")
    }

    func test_LocationController_selectCoordinate_commitsLocationUpdateBeforeResolverFinishes() async {
        let storage = InMemoryLocationStorage()
        let searchService = MockLocationSearchService(result: .success([]))
        let resolver = DelayedLocationNameResolver(
            details: ResolvedLocationDetails(
                name: "ロサンゼルス",
                timeZoneIdentifier: "America/Los_Angeles"
            ),
            delayNanoseconds: 80_000_000
        )
        let sut = LocationController(storage: storage, searchService: searchService, locationNameResolver: resolver)
        let coordinate = CLLocationCoordinate2D(latitude: 34.0522, longitude: -118.2437)

        let initialUpdateID = sut.locationUpdateID
        sut.selectCoordinate(coordinate)

        XCTAssertNotEqual(sut.locationUpdateID, initialUpdateID)
        XCTAssertEqual(sut.selectedLocation.latitude, coordinate.latitude, accuracy: 0.000001)
        XCTAssertEqual(sut.selectedLocation.longitude, coordinate.longitude, accuracy: 0.000001)

        await waitUntil(timeout: 2.0) {
            sut.locationName == "ロサンゼルス"
                && sut.selectedTimeZone.identifier == "America/Los_Angeles"
        }
    }

    func test_LocationController_selectCoordinate_fallsBackToApproximateTimeZone() async {
        let storage = InMemoryLocationStorage()
        let searchService = MockLocationSearchService(result: .success([]))
        let resolver = MockLocationNameResolver(resolvedName: "東京", timeZoneIdentifier: nil)
        let sut = LocationController(storage: storage, searchService: searchService, locationNameResolver: resolver)
        let coordinate = CLLocationCoordinate2D(latitude: 35.6762, longitude: 139.6503)

        sut.selectCoordinate(coordinate)

        await waitUntil {
            sut.locationName == "東京"
                && sut.selectedTimeZone.secondsFromGMT() == 9 * 3_600
        }

        XCTAssertEqual(sut.selectedTimeZone.secondsFromGMT(), 9 * 3_600)
        XCTAssertNil(storage.timeZoneIdentifier)
    }

    func test_LocationController_selectCoordinate_fallsBackToApproximateTimeZoneForAdelaide() async {
        let storage = InMemoryLocationStorage()
        let searchService = MockLocationSearchService(result: .success([]))
        let resolver = MockLocationNameResolver(resolvedName: "アデレード", timeZoneIdentifier: nil)
        let sut = LocationController(storage: storage, searchService: searchService, locationNameResolver: resolver)
        let coordinate = CLLocationCoordinate2D(latitude: -34.9285, longitude: 138.6007)

        sut.selectCoordinate(coordinate)

        await waitUntil {
            sut.locationName == "アデレード"
                && sut.selectedTimeZone.identifier == "Australia/Adelaide"
        }

        XCTAssertEqual(sut.selectedTimeZone.identifier, "Australia/Adelaide")
        XCTAssertNil(storage.timeZoneIdentifier)
    }

    func test_LocationController_selectCoordinate_doesNotPersistProvisionalTimeZone() async {
        let storage = InMemoryLocationStorage()
        let searchService = MockLocationSearchService(result: .success([]))
        let resolver = MockLocationNameResolver(resolvedName: "", timeZoneIdentifier: nil)
        let sut = LocationController(storage: storage, searchService: searchService, locationNameResolver: resolver)
        let coordinate = CLLocationCoordinate2D(latitude: 0.0, longitude: 150.0)
        let expectedFallbackName = L10n.tr("選択した地点")

        sut.selectCoordinate(coordinate)

        await waitUntil {
            sut.locationName == expectedFallbackName
        }

        XCTAssertEqual(sut.selectedTimeZone.identifier, "Etc/GMT-10")
        XCTAssertNil(storage.timeZoneIdentifier)
    }

    func test_LocationController_selectCoordinate_fallsBackToApproximateTimeZoneForKathmandu() async {
        let storage = InMemoryLocationStorage()
        let searchService = MockLocationSearchService(result: .success([]))
        let resolver = MockLocationNameResolver(resolvedName: "カトマンズ", timeZoneIdentifier: nil)
        let sut = LocationController(storage: storage, searchService: searchService, locationNameResolver: resolver)
        let coordinate = CLLocationCoordinate2D(latitude: 27.7172, longitude: 85.3240)

        sut.selectCoordinate(coordinate)

        await waitUntil {
            sut.locationName == "カトマンズ"
                && sut.selectedTimeZone.identifier == "Asia/Kathmandu"
        }

        XCTAssertEqual(sut.selectedTimeZone.identifier, "Asia/Kathmandu")
        XCTAssertNil(storage.timeZoneIdentifier)
    }

    func test_LocationController_selectCoordinate_fallsBackToApproximateTimeZoneForHalifax() async {
        let storage = InMemoryLocationStorage()
        let searchService = MockLocationSearchService(result: .success([]))
        let resolver = MockLocationNameResolver(resolvedName: "ハリファックス", timeZoneIdentifier: nil)
        let sut = LocationController(storage: storage, searchService: searchService, locationNameResolver: resolver)
        let coordinate = CLLocationCoordinate2D(latitude: 44.6488, longitude: -63.5752)

        sut.selectCoordinate(coordinate)

        await waitUntil {
            sut.locationName == "ハリファックス"
                && sut.selectedTimeZone.identifier == "America/Halifax"
        }

        XCTAssertEqual(sut.selectedTimeZone.identifier, "America/Halifax")
        XCTAssertNil(storage.timeZoneIdentifier)
    }

    func test_LocationController_selectCoordinate_fallsBackToDSTAwareTimeZoneForLosAngeles() async {
        let storage = InMemoryLocationStorage()
        let searchService = MockLocationSearchService(result: .success([]))
        let resolver = MockLocationNameResolver(resolvedName: "ロサンゼルス", timeZoneIdentifier: nil)
        let sut = LocationController(storage: storage, searchService: searchService, locationNameResolver: resolver)
        let coordinate = CLLocationCoordinate2D(latitude: 34.0522, longitude: -118.2437)

        sut.selectCoordinate(coordinate)

        await waitUntil {
            sut.locationName == "ロサンゼルス"
                && sut.selectedTimeZone.identifier == "America/Los_Angeles"
        }

        let summerDate = DateComponents(
            calendar: Calendar(identifier: .gregorian),
            year: 2026,
            month: 7,
            day: 1
        ).date!
        XCTAssertEqual(sut.selectedTimeZone.identifier, "America/Los_Angeles")
        XCTAssertEqual(sut.selectedTimeZone.secondsFromGMT(for: summerDate), -7 * 3_600)
        XCTAssertNil(storage.timeZoneIdentifier)
    }

    func test_LocationController_selectCoordinate_fallsBackToDSTAwareTimeZoneForParis() async {
        let storage = InMemoryLocationStorage()
        let searchService = MockLocationSearchService(result: .success([]))
        let resolver = MockLocationNameResolver(resolvedName: "パリ", timeZoneIdentifier: nil)
        let sut = LocationController(storage: storage, searchService: searchService, locationNameResolver: resolver)
        let coordinate = CLLocationCoordinate2D(latitude: 48.8566, longitude: 2.3522)

        sut.selectCoordinate(coordinate)

        await waitUntil {
            sut.locationName == "パリ"
                && sut.selectedTimeZone.identifier == "Europe/Paris"
        }

        let summerDate = DateComponents(
            calendar: Calendar(identifier: .gregorian),
            year: 2026,
            month: 7,
            day: 1
        ).date!
        XCTAssertEqual(sut.selectedTimeZone.identifier, "Europe/Paris")
        XCTAssertEqual(sut.selectedTimeZone.secondsFromGMT(for: summerDate), 2 * 3_600)
        XCTAssertNil(storage.timeZoneIdentifier)
    }

    func test_ApproximateTimeZoneResolver_exactIdentifier_requiresConfirmedSource() {
        let coordinate = CLLocationCoordinate2D(latitude: 34.0522, longitude: -118.2437)

        let identifier = ApproximateTimeZoneResolver.exactIdentifier(for: coordinate)

        XCTAssertNil(identifier)
    }

    func test_ApproximateTimeZoneResolver_usesRegionBackedTimeZoneForTokyo() {
        let coordinate = CLLocationCoordinate2D(latitude: 35.6762, longitude: 139.6503)

        let identifier = ApproximateTimeZoneResolver.identifier(for: coordinate, regionIdentifier: "JP")

        XCTAssertEqual(identifier, "Asia/Tokyo")
    }

    func test_ApproximateTimeZoneResolver_usesAtlanticHeuristicForHalifax() {
        let coordinate = CLLocationCoordinate2D(latitude: 44.6488, longitude: -63.5752)

        let identifier = ApproximateTimeZoneResolver.identifier(for: coordinate, regionIdentifier: nil)

        XCTAssertEqual(identifier, "America/Halifax")
    }

    /// 逆ジオコーディングが使えない圏外でも、東アジアの主要な地域は固定オフセットではなく地域のタイムゾーンで計算する。
    func test_ApproximateTimeZoneResolver_resolvesEastAsiaWithoutGeocoding() {
        let expectations: [(String, Double, Double, String)] = [
            ("東京", 35.6762, 139.6503, "Asia/Tokyo"),
            ("石垣", 24.34, 124.16, "Asia/Tokyo"),
            ("根室", 43.33, 145.58, "Asia/Tokyo"),
            ("稚内", 45.41, 141.67, "Asia/Tokyo"),
            ("対馬", 34.2, 129.29, "Asia/Tokyo"),
            ("父島", 27.09, 142.19, "Asia/Tokyo"),
            ("ソウル", 37.5665, 126.978, "Asia/Seoul"),
            ("釜山", 35.1796, 129.0756, "Asia/Seoul"),
            ("済州", 33.4996, 126.5312, "Asia/Seoul"),
            ("台北", 25.033, 121.5654, "Asia/Taipei"),
            ("上海", 31.2304, 121.4737, "Asia/Shanghai"),
            ("北京", 39.9042, 116.4074, "Asia/Shanghai")
        ]
        for (name, latitude, longitude, expected) in expectations {
            XCTAssertEqual(
                ApproximateTimeZoneResolver.approximateIdentifier(
                    for: CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
                ),
                expected,
                name
            )
        }
        // 近隣の別のタイムゾーン（ウラジオストク・平壌）は取り込まない。
        for (latitude, longitude) in [(43.1155, 131.8855), (39.0392, 125.7625)] {
            let identifier = ApproximateTimeZoneResolver.approximateIdentifier(
                for: CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
            )
            XCTAssertTrue(ApproximateTimeZoneResolver.isProvisionalIdentifier(identifier), identifier)
        }
    }

    /// 暫定のタイムゾーンと確定したタイムゾーンが同じ識別子なら、確定しても再読み込み（locationUpdateID の更新）を起こさない。
    func test_LocationController_confirmingSameTimeZoneIdentifier_doesNotRecommit() async {
        let storage = InMemoryLocationStorage()
        let resolver = DelayedLocationNameResolver(
            details: ResolvedLocationDetails(name: "東京", timeZoneIdentifier: "Asia/Tokyo"),
            delayNanoseconds: 50_000_000
        )
        let sut = LocationController(
            storage: storage,
            searchService: MockLocationSearchService(result: .success([])),
            locationNameResolver: resolver
        )

        sut.selectCoordinate(CLLocationCoordinate2D(latitude: 35.6762, longitude: 139.6503))
        let committedUpdateID = sut.locationUpdateID
        XCTAssertEqual(sut.selectedTimeZone.identifier, "Asia/Tokyo")
        XCTAssertTrue(sut.isSelectedTimeZoneProvisional)

        await waitUntil { !sut.isSelectedTimeZoneProvisional && sut.locationName == "東京" }

        XCTAssertEqual(sut.locationUpdateID, committedUpdateID, "同じタイムゾーンの確定で取り直さない")
        XCTAssertEqual(storage.timeZoneIdentifier, "Asia/Tokyo", "確定した値は保存する")
    }

    actor FailingThenSucceedingNameResolver: LocationNameResolving {
        private var callCount = 0
        let failure: ResolvedLocationDetails
        let success: ResolvedLocationDetails

        init(failure: ResolvedLocationDetails, success: ResolvedLocationDetails) {
            self.failure = failure
            self.success = success
        }

        func resolveDetails(for coordinate: CLLocationCoordinate2D) async -> ResolvedLocationDetails {
            callCount += 1
            return callCount == 1 ? failure : success
        }

        func getCallCount() -> Int { callCount }
    }

    /// 圏外で解決に失敗した地点は、後からやり直すと地名とタイムゾーンが確定する。
    func test_LocationController_retryPendingLocationResolution_confirmsAfterEarlierFailure() async {
        let storage = InMemoryLocationStorage()
        let resolver = FailingThenSucceedingNameResolver(
            failure: ResolvedLocationDetails(name: L10n.tr("現在地"), timeZoneIdentifier: nil),
            success: ResolvedLocationDetails(name: "ホノルル", timeZoneIdentifier: "Pacific/Honolulu")
        )
        let sut = LocationController(
            storage: storage,
            searchService: MockLocationSearchService(result: .success([])),
            locationNameResolver: resolver
        )

        sut.selectCoordinate(CLLocationCoordinate2D(latitude: 21.3069, longitude: -157.8583))
        for _ in 0..<100 {
            if await resolver.getCallCount() == 1 { break }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        try? await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertTrue(sut.isSelectedTimeZoneProvisional)
        XCTAssertNil(storage.timeZoneIdentifier)

        sut.retryPendingLocationResolutionIfNeeded()

        await waitUntil { !sut.isSelectedTimeZoneProvisional }
        XCTAssertEqual(sut.selectedTimeZone.identifier, "Pacific/Honolulu")
        XCTAssertEqual(sut.locationName, "ホノルル")
        XCTAssertEqual(storage.timeZoneIdentifier, "Pacific/Honolulu")

        // 確定した後は、やり直しを呼んでも解決し直さない。
        sut.retryPendingLocationResolutionIfNeeded()
        try? await Task.sleep(nanoseconds: 50_000_000)
        let callCount = await resolver.getCallCount()
        XCTAssertEqual(callCount, 2)
    }

    /// 現在地の暫定タイムゾーンには、経度と矛盾しなければ端末のタイムゾーンを使う（夏時間や 30 分単位の地域で 1 時間ずれないため）。
    func test_LocationController_deviceTimeZone_isUsedOnlyWhenPlausibleForLongitude() {
        let adelaide = CLLocationCoordinate2D(latitude: -34.9285, longitude: 138.6007)
        // 経度から求めた固定オフセットは UTC+9 で、アデレード（UTC+9:30 / +10:30）とずれる。
        XCTAssertEqual(ApproximateTimeZoneResolver.provisionalIdentifier(for: adelaide), "Etc/GMT-9")
        XCTAssertEqual(
            LocationController.plausibleDeviceTimeZoneIdentifier(
                "Australia/Adelaide", for: adelaide, at: Date(timeIntervalSince1970: 1_790_000_000)
            ),
            "Australia/Adelaide"
        )
        // 旅行先に着いた直後など、端末のタイムゾーンが経度とかけ離れていれば使わない。
        XCTAssertNil(
            LocationController.plausibleDeviceTimeZoneIdentifier(
                "America/New_York", for: adelaide, at: Date(timeIntervalSince1970: 1_790_000_000)
            )
        )
    }

    func test_ApproximateTimeZoneResolver_usesProvisionalOffsetForAmbiguousUSBorderCoordinate() {
        let coordinate = CLLocationCoordinate2D(latitude: 34.8481, longitude: -114.6141)

        let identifier = ApproximateTimeZoneResolver.approximateIdentifier(for: coordinate)

        XCTAssertEqual(identifier, "Etc/GMT+8")
    }

    func test_ApproximateTimeZoneResolver_usesRegionBackedTimeZoneForBerlinWithDST() {
        let coordinate = CLLocationCoordinate2D(latitude: 52.5200, longitude: 13.4050)
        let summerDate = DateComponents(
            calendar: Calendar(identifier: .gregorian),
            year: 2026,
            month: 7,
            day: 1
        ).date!

        let identifier = ApproximateTimeZoneResolver.identifier(for: coordinate, regionIdentifier: "DE")

        XCTAssertEqual(identifier, "Europe/Berlin")
        XCTAssertEqual(TimeZone(identifier: identifier)?.secondsFromGMT(for: summerDate), 2 * 3_600)
    }

    func test_ApproximateTimeZoneResolver_usesRegionBackedTimeZoneForBuenosAires() {
        let coordinate = CLLocationCoordinate2D(latitude: -34.6037, longitude: -58.3816)
        let date = DateComponents(
            calendar: Calendar(identifier: .gregorian),
            year: 2026,
            month: 7,
            day: 1
        ).date!

        let identifier = ApproximateTimeZoneResolver.identifier(for: coordinate, regionIdentifier: "AR")

        XCTAssertEqual(identifier, "America/Argentina/Buenos_Aires")
        XCTAssertEqual(TimeZone(identifier: identifier)?.secondsFromGMT(for: date), -3 * 3_600)
    }

    func test_LocationController_selectCoordinate_usesProvisionalOffsetForAmbiguousBorderCoordinate() async {
        let storage = InMemoryLocationStorage()
        let searchService = MockLocationSearchService(result: .success([]))
        let resolver = MockLocationNameResolver(resolvedName: "Needles", timeZoneIdentifier: nil)
        let sut = LocationController(storage: storage, searchService: searchService, locationNameResolver: resolver)
        let coordinate = CLLocationCoordinate2D(latitude: 34.8481, longitude: -114.6141)

        sut.selectCoordinate(coordinate)

        await waitUntil {
            sut.locationName == "Needles"
        }

        XCTAssertEqual(sut.selectedTimeZone.identifier, "Etc/GMT+8")
        XCTAssertNil(storage.timeZoneIdentifier)
    }

    func test_LocationController_didUpdateLocations_usesLatestLocation() async {
        let storage = InMemoryLocationStorage()
        let searchService = MockLocationSearchService(result: .success([]))
        let resolver = MockLocationNameResolver(resolvedName: "現在地")
        let sut = LocationController(storage: storage, searchService: searchService, locationNameResolver: resolver)
        // 既定地点（東京 35.6762, 139.6503）と異なる座標にし、取得中でなければ位置は採用されないため取得中にする。
        let older = CLLocation(latitude: 35.6580, longitude: 139.7016)
        let latest = CLLocation(latitude: 34.6937, longitude: 135.5023)
        sut.isLocating = true

        sut.locationManager(CLLocationManager(), didUpdateLocations: [older, latest])

        await waitUntil {
            abs(sut.selectedLocation.latitude - latest.coordinate.latitude) < 0.000001
                && abs(sut.selectedLocation.longitude - latest.coordinate.longitude) < 0.000001
        }

        XCTAssertEqual(sut.selectedLocation.latitude, latest.coordinate.latitude, accuracy: 0.000001)
        XCTAssertEqual(sut.selectedLocation.longitude, latest.coordinate.longitude, accuracy: 0.000001)
    }

    func test_LocationController_didUpdateLocations_ignoresLateLocationAfterManualSelection() async {
        let storage = InMemoryLocationStorage()
        let searchService = MockLocationSearchService(result: .success([]))
        let resolver = MockLocationNameResolver(resolvedName: "現在地")
        let sut = LocationController(storage: storage, searchService: searchService, locationNameResolver: resolver)
        let manualCoordinate = CLLocationCoordinate2D(latitude: 35.6938, longitude: 139.7034)
        let lateLocation = CLLocation(latitude: 35.6762, longitude: 139.6503)

        sut.isLocating = true
        sut.select(makeTestMapItem(latitude: manualCoordinate.latitude, longitude: manualCoordinate.longitude, name: "新宿"))

        await waitUntil {
            !sut.isLocating
        }

        sut.locationManager(CLLocationManager(), didUpdateLocations: [lateLocation])
        try? await Task.sleep(nanoseconds: 50_000_000)

        XCTAssertEqual(sut.selectedLocation.latitude, manualCoordinate.latitude, accuracy: 0.000001)
        XCTAssertEqual(sut.selectedLocation.longitude, manualCoordinate.longitude, accuracy: 0.000001)
        XCTAssertEqual(sut.locationName, "新宿")
    }

    // MARK: - Bug fix: 権限未決定時に isLocating が残る

    /// 権限取得後に didUpdateLocations が呼ばれると isLocating が解消される。
    /// requestCurrentLocation() → (権限応答待ち) → 許可 → 位置取得 の流れを模倣。
    func test_LocationController_locationReceivedAfterAuthorization_clearsIsLocating() async {
        let storage = InMemoryLocationStorage()
        let searchService = MockLocationSearchService(result: .success([]))
        let resolver = MockLocationNameResolver(resolvedName: "現在地")
        let sut = LocationController(storage: storage, searchService: searchService, locationNameResolver: resolver)
        // notDetermined → requestCurrentLocation() → isLocating=true の状態を模倣
        sut.isLocating = true
        let loc = CLLocation(latitude: 35.6762, longitude: 139.6503)

        sut.locationManager(CLLocationManager(), didUpdateLocations: [loc])

        await waitUntil {
            !sut.isLocating
        }

        XCTAssertFalse(sut.isLocating)
        XCTAssertNil(sut.locationError)
    }

    /// select() 呼び出しは、isLocating 中でも確実に isLocating を解消する。
    /// これは権限未決定の状態でユーザーが手動で場所を選択した場合のカバー。
    func test_LocationController_select_whileLocating_clearsIsLocating() async {
        let storage = InMemoryLocationStorage()
        let searchService = MockLocationSearchService(result: .success([]))
        let resolver = MockLocationNameResolver(resolvedName: "新宿")
        let sut = LocationController(storage: storage, searchService: searchService, locationNameResolver: resolver)
        sut.isLocating = true

        let item = makeTestMapItem(latitude: 35.6938, longitude: 139.7034, name: "新宿")
        sut.select(item)

        await waitUntil { !sut.isLocating }

        XCTAssertFalse(sut.isLocating)
    }

    func test_LocationController_startLocatingTimeout_marksFailureWhenNoUpdateArrives() async {
        let storage = InMemoryLocationStorage()
        let searchService = MockLocationSearchService(result: .success([]))
        let resolver = MockLocationNameResolver(resolvedName: "東京")
        let sut = LocationController(
            storage: storage,
            searchService: searchService,
            locationNameResolver: resolver,
            locationRequestTimeout: .milliseconds(20)
        )
        sut.isLocating = true

        sut.startLocatingTimeout()

        await waitUntil(timeout: 1.0) {
            !sut.isLocating
        }

        XCTAssertFalse(sut.isLocating)
        XCTAssertEqual(sut.locationError, .failed)
    }

    func test_LocationController_selectCoordinate_latestResolutionWins() async {
        let storage = InMemoryLocationStorage()
        let searchService = MockLocationSearchService(result: .success([]))
        let resolver = SequencedLocationNameResolver(
            resolvedNames: ["古い候補", "最新候補"],
            delaysInNanoseconds: [80_000_000, 1_000_000]
        )
        let sut = LocationController(storage: storage, searchService: searchService, locationNameResolver: resolver)

        let first = CLLocationCoordinate2D(latitude: 35.6580, longitude: 139.7016)
        let second = CLLocationCoordinate2D(latitude: 35.6762, longitude: 139.6503)

        sut.selectCoordinate(first)
        sut.selectCoordinate(second)

        await waitUntil {
            sut.locationName == "最新候補"
        }

        try? await Task.sleep(nanoseconds: 120_000_000)

        XCTAssertEqual(sut.locationName, "最新候補")
        XCTAssertEqual(sut.selectedLocation.latitude, second.latitude, accuracy: 0.000001)
        XCTAssertEqual(sut.selectedLocation.longitude, second.longitude, accuracy: 0.000001)
        let callCount = await resolver.getCallCount()
        XCTAssertEqual(callCount, 2)
    }

    // MARK: - 既定地点のタイムゾーン

    func test_LocationController_init_withoutPersistedLocation_usesTokyoTimeZone() {
        let sut = LocationController(
            storage: InMemoryLocationStorage(),
            searchService: MockLocationSearchService(result: .success([])),
            locationNameResolver: MockLocationNameResolver(resolvedName: "東京")
        )

        XCTAssertEqual(sut.locationName, L10n.tr("東京"))
        XCTAssertEqual(sut.selectedTimeZone.identifier, "Asia/Tokyo")
    }

    // MARK: - 復元時の暫定タイムゾーン解決

    func test_LocationController_init_resolvesProvisionalTimeZoneWithoutOverwritingStoredName() async {
        let storage = InMemoryLocationStorage()
        storage.latitude = -6.2
        storage.longitude = 147.0
        storage.name = "保存した地点"
        let resolver = MockLocationNameResolver(
            resolvedName: "逆ジオコーディング名",
            timeZoneIdentifier: "Pacific/Port_Moresby"
        )

        let sut = LocationController(
            storage: storage,
            searchService: MockLocationSearchService(result: .success([])),
            locationNameResolver: resolver
        )
        let restoredUpdateID = sut.locationUpdateID
        XCTAssertTrue(ApproximateTimeZoneResolver.isProvisionalIdentifier(sut.selectedTimeZone.identifier))

        await waitUntil {
            sut.selectedTimeZone.identifier == "Pacific/Port_Moresby"
        }

        XCTAssertEqual(sut.locationName, "保存した地点")
        XCTAssertEqual(storage.timeZoneIdentifier, "Pacific/Port_Moresby")
        XCTAssertNotEqual(sut.locationUpdateID, restoredUpdateID)
    }

    func test_LocationController_init_withConfirmedTimeZoneAndName_skipsResolution() async {
        let storage = InMemoryLocationStorage()
        storage.latitude = 35.0
        storage.longitude = 139.0
        storage.name = "保存した地点"
        storage.timeZoneIdentifier = "Asia/Tokyo"
        let resolver = SequencedLocationNameResolver(resolvedNames: ["別名"], delaysInNanoseconds: [])

        let sut = LocationController(
            storage: storage,
            searchService: MockLocationSearchService(result: .success([])),
            locationNameResolver: resolver
        )
        try? await Task.sleep(nanoseconds: 50_000_000)

        XCTAssertEqual(sut.locationName, "保存した地点")
        let callCount = await resolver.getCallCount()
        XCTAssertEqual(callCount, 0)
    }

    // MARK: - 名前・タイムゾーン付きの地点選択

    func test_LocationController_selectCoordinateWithNameAndTimeZone_appliesImmediatelyWithoutResolution() async {
        let storage = InMemoryLocationStorage()
        let resolver = SequencedLocationNameResolver(resolvedNames: ["逆ジオコーディング名"], delaysInNanoseconds: [])
        let sut = LocationController(
            storage: storage,
            searchService: MockLocationSearchService(result: .success([])),
            locationNameResolver: resolver
        )
        let initialUpdateID = sut.locationUpdateID
        let coordinate = CLLocationCoordinate2D(latitude: -31.95, longitude: 115.86)

        sut.selectCoordinate(coordinate, name: "パースの観測地", timeZoneIdentifier: "Australia/Perth")

        XCTAssertNotEqual(sut.locationUpdateID, initialUpdateID)
        XCTAssertEqual(sut.locationName, "パースの観測地")
        XCTAssertEqual(sut.selectedTimeZone.identifier, "Australia/Perth")
        XCTAssertEqual(storage.timeZoneIdentifier, "Australia/Perth")
        XCTAssertEqual(sut.selectedLocation.latitude, coordinate.latitude, accuracy: 0.000001)

        try? await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertEqual(sut.locationName, "パースの観測地")
        let callCount = await resolver.getCallCount()
        XCTAssertEqual(callCount, 0)
    }

    func test_LocationController_selectCoordinateWithNameOnly_resolvesTimeZoneButKeepsName() async {
        let storage = InMemoryLocationStorage()
        let resolver = MockLocationNameResolver(resolvedName: "逆ジオコーディング名", timeZoneIdentifier: "America/Phoenix")
        let sut = LocationController(
            storage: storage,
            searchService: MockLocationSearchService(result: .success([])),
            locationNameResolver: resolver
        )
        let coordinate = CLLocationCoordinate2D(latitude: 33.4484, longitude: -112.0740)

        sut.selectCoordinate(coordinate, name: "お気に入りの砂漠", timeZoneIdentifier: "Invalid/Zone")

        await waitUntil {
            sut.selectedTimeZone.identifier == "America/Phoenix"
        }
        XCTAssertEqual(sut.locationName, "お気に入りの砂漠")
        XCTAssertEqual(storage.timeZoneIdentifier, "America/Phoenix")
    }

    func test_LocationController_selectCoordinateWithoutName_usesResolvedName() async {
        let resolver = MockLocationNameResolver(resolvedName: "渋谷区", timeZoneIdentifier: nil)
        let sut = LocationController(
            storage: InMemoryLocationStorage(),
            searchService: MockLocationSearchService(result: .success([])),
            locationNameResolver: resolver
        )

        sut.selectCoordinate(
            CLLocationCoordinate2D(latitude: 35.6580, longitude: 139.7016),
            name: nil,
            timeZoneIdentifier: "Asia/Tokyo"
        )

        await waitUntil { sut.locationName == "渋谷区" }
        XCTAssertEqual(sut.selectedTimeZone.identifier, "Asia/Tokyo")
    }

    // MARK: - 現在地の鮮度・精度

    func test_LocationController_didUpdateLocations_ignoresStaleOrInaccurateFixAndUsesBestOnTimeout() async {
        let sut = LocationController(
            storage: InMemoryLocationStorage(),
            searchService: MockLocationSearchService(result: .success([])),
            locationNameResolver: MockLocationNameResolver(resolvedName: "現在地"),
            locationRequestTimeout: .milliseconds(150)
        )
        let stale = CLLocation(
            coordinate: CLLocationCoordinate2D(latitude: 34.0, longitude: 135.0),
            altitude: 0,
            horizontalAccuracy: 10,
            verticalAccuracy: 10,
            timestamp: Date().addingTimeInterval(-600)
        )
        let inaccurate = CLLocation(
            coordinate: CLLocationCoordinate2D(latitude: 33.0, longitude: 131.0),
            altitude: 0,
            horizontalAccuracy: 5_000,
            verticalAccuracy: 10,
            timestamp: Date()
        )
        sut.isLocating = true

        sut.locationManager(CLLocationManager(), didUpdateLocations: [stale])
        sut.locationManager(CLLocationManager(), didUpdateLocations: [inaccurate])
        try? await Task.sleep(nanoseconds: 50_000_000)

        XCTAssertTrue(sut.isLocating, "基準を満たさない位置では確定しない")
        XCTAssertEqual(sut.selectedLocation.latitude, 35.6762, accuracy: 0.000001)

        sut.startLocatingTimeout()
        await waitUntil { !sut.isLocating }

        XCTAssertNil(sut.locationError, "タイムアウト時は受け取った位置を使う")
        XCTAssertEqual(sut.selectedLocation.latitude, 33.0, accuracy: 0.000001)
        XCTAssertEqual(sut.selectedLocation.longitude, 131.0, accuracy: 0.000001)
    }

    func test_LocationController_didUpdateLocations_invalidAccuracyFailsOnTimeout() async {
        let sut = LocationController(
            storage: InMemoryLocationStorage(),
            searchService: MockLocationSearchService(result: .success([])),
            locationNameResolver: MockLocationNameResolver(resolvedName: "現在地"),
            locationRequestTimeout: .milliseconds(50)
        )
        let invalid = CLLocation(
            coordinate: CLLocationCoordinate2D(latitude: 33.0, longitude: 131.0),
            altitude: 0,
            horizontalAccuracy: -1,
            verticalAccuracy: 10,
            timestamp: Date()
        )
        sut.isLocating = true

        sut.locationManager(CLLocationManager(), didUpdateLocations: [invalid])
        sut.startLocatingTimeout()
        await waitUntil { !sut.isLocating }

        XCTAssertEqual(sut.locationError, .failed)
        XCTAssertEqual(sut.selectedLocation.latitude, 35.6762, accuracy: 0.000001)
    }

    func test_LocationController_didUpdateLocations_tooOldFixFailsOnTimeout() async {
        let sut = LocationController(
            storage: InMemoryLocationStorage(),
            searchService: MockLocationSearchService(result: .success([])),
            locationNameResolver: MockLocationNameResolver(resolvedName: "現在地"),
            locationRequestTimeout: .milliseconds(50)
        )
        let tooOld = CLLocation(
            coordinate: CLLocationCoordinate2D(latitude: 33.0, longitude: 131.0),
            altitude: 0,
            horizontalAccuracy: 10,
            verticalAccuracy: 10,
            timestamp: Date().addingTimeInterval(-3_600)
        )
        sut.isLocating = true

        sut.locationManager(CLLocationManager(), didUpdateLocations: [tooOld])
        sut.startLocatingTimeout()
        await waitUntil { !sut.isLocating }

        XCTAssertEqual(sut.locationError, .failed, "10 分より古い位置は代替にしない")
        XCTAssertEqual(sut.selectedLocation.latitude, 35.6762, accuracy: 0.000001)
    }

    // MARK: - タイムゾーン推定

    func test_ApproximateTimeZoneResolver_australianRegion_usesStateTimeZones() {
        let cases: [(CLLocationCoordinate2D, String)] = [
            (CLLocationCoordinate2D(latitude: -31.95, longitude: 115.86), "Australia/Perth"),
            (CLLocationCoordinate2D(latitude: -27.47, longitude: 153.03), "Australia/Brisbane"),
            (CLLocationCoordinate2D(latitude: -20.73, longitude: 139.49), "Australia/Brisbane"),
            (CLLocationCoordinate2D(latitude: -12.46, longitude: 130.84), "Australia/Darwin"),
            (CLLocationCoordinate2D(latitude: -34.93, longitude: 138.60), "Australia/Adelaide"),
            (CLLocationCoordinate2D(latitude: -33.87, longitude: 151.21), "Australia/Sydney"),
            (CLLocationCoordinate2D(latitude: -42.88, longitude: 147.33), "Australia/Hobart"),
            (CLLocationCoordinate2D(latitude: -31.55, longitude: 159.08), "Australia/Lord_Howe")
        ]
        for (coordinate, expected) in cases {
            XCTAssertEqual(
                ApproximateTimeZoneResolver.exactIdentifier(for: coordinate, regionIdentifier: "AU"),
                expected,
                "\(coordinate.latitude), \(coordinate.longitude)"
            )
        }
    }

    func test_ApproximateTimeZoneResolver_australianRegion_returnsNilNearUncertainBorder() {
        // クイーンズランドとニューサウスウェールズの州境（河川沿い）付近
        let coordinate = CLLocationCoordinate2D(latitude: -28.6, longitude: 151.5)

        XCTAssertNil(ApproximateTimeZoneResolver.exactIdentifier(for: coordinate, regionIdentifier: "AU"))
    }

    func test_ApproximateTimeZoneResolver_heuristics_preferSpecificBoxes() {
        let cases: [(CLLocationCoordinate2D, String)] = [
            (CLLocationCoordinate2D(latitude: 25.20, longitude: 55.27), "Asia/Dubai"),
            (CLLocationCoordinate2D(latitude: 35.69, longitude: 51.39), "Asia/Tehran"),
            (CLLocationCoordinate2D(latitude: 31.77, longitude: 35.21), "Asia/Jerusalem"),
            (CLLocationCoordinate2D(latitude: 30.04, longitude: 31.24), "Africa/Cairo"),
            (CLLocationCoordinate2D(latitude: 13.75, longitude: 100.50), "Asia/Bangkok"),
            (CLLocationCoordinate2D(latitude: 16.87, longitude: 96.20), "Asia/Yangon"),
            (CLLocationCoordinate2D(latitude: 33.69, longitude: 73.05), "Asia/Karachi"),
            (CLLocationCoordinate2D(latitude: 34.53, longitude: 69.17), "Asia/Kabul"),
            (CLLocationCoordinate2D(latitude: 40.42, longitude: -3.70), "Europe/Madrid"),
            (CLLocationCoordinate2D(latitude: 51.50, longitude: -0.13), "Europe/London"),
            (CLLocationCoordinate2D(latitude: 51.25, longitude: 22.57), "Europe/Warsaw"),
            (CLLocationCoordinate2D(latitude: 44.80, longitude: 20.46), "Europe/Belgrade"),
            (CLLocationCoordinate2D(latitude: 53.90, longitude: 27.56), "Europe/Minsk"),
            (CLLocationCoordinate2D(latitude: 37.98, longitude: 23.73), "Europe/Athens"),
            (CLLocationCoordinate2D(latitude: -31.95, longitude: 115.86), "Australia/Perth")
        ]
        for (coordinate, expected) in cases {
            XCTAssertEqual(
                ApproximateTimeZoneResolver.approximateIdentifier(for: coordinate),
                expected,
                "\(coordinate.latitude), \(coordinate.longitude)"
            )
        }
    }

    /// トルコ・東地中海・東欧・コーカサス・中央アジア・南アジアの主要都市を、近隣国の矩形と取り違えずに判定する。
    func test_ApproximateTimeZoneResolver_heuristics_coverEasternEuropeMiddleEastAndAsia() {
        let cases: [(name: String, latitude: Double, longitude: Double, expected: String)] = [
            ("Istanbul", 41.01, 28.98, "Europe/Istanbul"),
            ("Ankara", 39.93, 32.86, "Europe/Istanbul"),
            ("Izmir", 38.42, 27.14, "Europe/Istanbul"),
            ("Edirne", 41.68, 26.56, "Europe/Istanbul"),
            ("Antakya", 36.20, 36.16, "Europe/Istanbul"),
            ("Mardin", 37.31, 40.74, "Europe/Istanbul"),
            ("Van", 38.50, 43.38, "Europe/Istanbul"),
            ("Samos (GR)", 37.75, 26.98, "Europe/Athens"),
            ("Rhodes (GR)", 36.43, 28.22, "Europe/Athens"),
            ("Mytilene (GR)", 39.10, 26.55, "Europe/Athens"),
            ("Kaliningrad", 54.71, 20.51, "Europe/Kaliningrad"),
            ("Gdansk", 54.35, 18.65, "Europe/Warsaw"),
            ("Amman", 31.95, 35.93, "Asia/Amman"),
            ("Aqaba", 29.53, 35.006, "Asia/Amman"),
            ("Eilat", 29.56, 34.95, "Asia/Jerusalem"),
            ("Tiberias", 32.79, 35.53, "Asia/Jerusalem"),
            ("Metula", 33.28, 35.58, "Asia/Jerusalem"),
            ("Beirut", 33.89, 35.50, "Asia/Beirut"),
            ("Tyre", 33.27, 35.20, "Asia/Beirut"),
            ("Baalbek", 34.006, 36.21, "Asia/Beirut"),
            ("Damascus", 33.51, 36.29, "Asia/Damascus"),
            ("Aleppo", 36.20, 37.15, "Asia/Damascus"),
            ("Deir ez-Zor", 35.33, 40.14, "Asia/Damascus"),
            ("Mosul", 36.34, 43.13, "Asia/Baghdad"),
            ("Zakho", 37.14, 42.68, "Asia/Baghdad"),
            ("Cairo", 30.04, 31.24, "Africa/Cairo"),
            ("Nicosia", 35.17, 33.36, "Asia/Nicosia"),
            ("Limassol", 34.68, 33.04, "Asia/Nicosia"),
            ("Kyiv", 50.45, 30.52, "Europe/Kyiv"),
            ("Lviv", 49.84, 24.03, "Europe/Kyiv"),
            ("Odesa", 46.48, 30.73, "Europe/Kyiv"),
            ("Kharkiv", 49.99, 36.23, "Europe/Kyiv"),
            ("Minsk", 53.90, 27.56, "Europe/Minsk"),
            ("Przemysl", 49.78, 22.77, "Europe/Warsaw"),
            ("Bucharest", 44.43, 26.10, "Europe/Bucharest"),
            ("Cluj-Napoca", 46.77, 23.60, "Europe/Bucharest"),
            ("Debrecen", 47.53, 21.63, "Europe/Budapest"),
            ("Sofia", 42.70, 23.32, "Europe/Sofia"),
            ("Varna", 43.21, 27.91, "Europe/Sofia"),
            ("Vilnius", 54.69, 25.28, "Europe/Vilnius"),
            ("Riga", 56.95, 24.10, "Europe/Riga"),
            ("Tallinn", 59.44, 24.75, "Europe/Tallinn"),
            ("Helsinki", 60.17, 24.94, "Europe/Helsinki"),
            ("Oulu", 65.01, 25.47, "Europe/Helsinki"),
            ("St Petersburg", 59.94, 30.31, "Europe/Moscow"),
            ("Vyborg", 60.71, 28.75, "Europe/Moscow"),
            ("Tbilisi", 41.72, 44.79, "Asia/Tbilisi"),
            ("Yerevan", 40.18, 44.51, "Asia/Yerevan"),
            ("Baku", 40.41, 49.87, "Asia/Baku"),
            ("Tabriz", 38.08, 46.29, "Asia/Tehran"),
            ("Ashgabat", 37.95, 58.38, "Asia/Ashgabat"),
            ("Mashhad", 36.30, 59.60, "Asia/Tehran"),
            ("Tashkent", 41.30, 69.24, "Asia/Tashkent"),
            ("Samarkand", 39.65, 66.96, "Asia/Samarkand"),
            ("Almaty", 43.24, 76.95, "Asia/Almaty"),
            ("Kathmandu", 27.7172, 85.324, "Asia/Kathmandu"),
            ("Nepalgunj", 28.05, 81.62, "Asia/Kathmandu"),
            ("Lakhimpur (IN)", 27.95, 80.78, "Asia/Kolkata"),
            ("Colombo", 6.93, 79.86, "Asia/Colombo"),
            ("Jaffna", 9.66, 80.02, "Asia/Colombo"),
            ("Rameswaram (IN)", 9.29, 79.31, "Asia/Kolkata"),
            ("Chennai", 13.08, 80.27, "Asia/Kolkata"),
        ]
        for c in cases {
            XCTAssertEqual(
                ApproximateTimeZoneResolver.approximateIdentifier(
                    for: CLLocationCoordinate2D(latitude: c.latitude, longitude: c.longitude)
                ),
                c.expected,
                c.name
            )
            XCTAssertNotNil(TimeZone(identifier: c.expected), c.expected)
        }
    }
}

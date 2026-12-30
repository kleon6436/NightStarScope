import Foundation
import CoreLocation
import Observation
import os
#if os(macOS)
import AppKit
#endif

private let logger = Logger(subsystem: "com.nightscope", category: "AppController")

/// アプリ全体の観測状態と外部データ更新を統括するコントローラ。
@MainActor
@Observable
final class AppController {
    /// View 層へ公開する観測状態のスナップショット。
    struct ObservationState {
        var selectedDate = Date()
        var nightSummary: NightSummary?
        var upcomingNights: [NightSummary] = []
        var starGazingIndex: StarGazingIndex?
        var upcomingIndexes: [Date: StarGazingIndex] = [:]
        var isCalculating = false
        var isUpcomingLoading = false
    }

    /// 観測地変更時に再計算へ渡す入力条件。
    struct LocationRefreshRequest {
        let selectedDate: Date
        let coordinate: CLLocationCoordinate2D
        let timeZoneIdentifier: String
        /// 予報の先頭にする観測日（現在の観測日）。nil の場合は取得側が既定の日付を使う。
        var upcomingStartDate: Date? = nil
    }

    /// 観測地更新時に、どこまで画面状態へ反映するかを表す。
    enum LocationRefreshDisposition: Equatable {
        case discard
        case applyAll
        case applyLocationDataOnly
    }

    /// 観測地変更後にまとめて反映する計算結果と外部データ。
    struct LocationRefreshPayload {
        let nightSummary: NightSummary
        let upcomingNights: [NightSummary]
        let weatherResult: WeatherFetchResult
        let lightPollutionResult: LightPollutionService.FetchResult
        let starGazingIndex: StarGazingIndex
        let upcomingIndexes: [Date: StarGazingIndex]
    }

    /// 現在選択中の座標・タイムゾーンをひとまとめにした内部コンテキスト。
    private struct SelectedLocationContext {
        let coordinate: CLLocationCoordinate2D
        let timeZone: TimeZone

        func matches(coordinate: CLLocationCoordinate2D, timeZoneIdentifier: String) -> Bool {
            self.coordinate.isSameCoordinate(as: coordinate) && timeZone.identifier == timeZoneIdentifier
        }
    }

    // MARK: - Dependencies
    let locationController: LocationController
    let weatherService: any WeatherProviding
    let lightPollutionService: LightPollutionService

    // MARK: - Observable State
    var selectedDate: Date = Date() {
        didSet { publishObservationStateIfNeeded() }
    }
    // 個々の観測状態は ObservationState にまとめて公開するため、Observation の追跡対象から外す
    // （バッチ更新が 1 回の observationState の変化になるようにする）。
    @ObservationIgnored var nightSummary: NightSummary? {
        didSet { publishObservationStateIfNeeded() }
    }
    @ObservationIgnored var upcomingNights: [NightSummary] = [] {
        didSet { publishObservationStateIfNeeded() }
    }
    @ObservationIgnored var starGazingIndex: StarGazingIndex? {
        didSet { publishObservationStateIfNeeded() }
    }
    @ObservationIgnored var upcomingIndexes: [Date: StarGazingIndex] = [:] {
        didSet { publishObservationStateIfNeeded() }
    }
    @ObservationIgnored var isCalculating = false {
        didSet { publishObservationStateIfNeeded() }
    }
    @ObservationIgnored var isUpcomingLoading = false {
        didSet { publishObservationStateIfNeeded() }
    }
    private(set) var observationState = ObservationState() {
        didSet { observationStateDidChange?(observationState) }
    }
    /// observationState を書き換えた直後に同期的に呼ぶ、所有者（DetailViewModel）用のフック。
    /// 表示中の当夜を残すかどうかの判断や選択日の写しを、同じ実行中に続く日付選択より先に済ませるため、
    /// 次の実行機会まで遅れる Observation の通知ではなくここで受ける。
    @ObservationIgnored var observationStateDidChange: (@MainActor (ObservationState) -> Void)? {
        didSet { assert(oldValue == nil, "observationStateDidChange の所有者は 1 つだけ") }
    }

    // MARK: - Private State
    let favoriteStore: any FavoriteLocationStoring
    /// iCloud への自動追加と、iCloud からの取り込みを担う。ストアと同じ寿命で、メイン画面と設定画面の両方から参照する。
    let favoriteSyncReconciler: FavoriteSyncReconciler
    let calculationService: NightCalculating
    private let starGazingIndexBuilder: StarGazingIndexBuilder
    private let locationRefreshFetcher: LocationRefreshFetcher
    /// 「今日（今夜）」の判定と星空指数の評価に使う現在時刻。テストでは固定値を注入する。
    private let now: () -> Date
    @ObservationIgnored private var calculationTask: Task<Void, Never>?
    @ObservationIgnored private var upcomingTask: Task<Void, Never>?
    @ObservationIgnored private var locationTask: Task<Void, Never>?
    @ObservationIgnored private var externalDataTask: Task<Void, Never>?
    /// 前面にある間、一定間隔で外部データを取り直すタスク
    @ObservationIgnored private var foregroundRefreshTask: Task<Void, Never>?
    /// 定期更新の待機処理（テストで差し替える）
    private let foregroundRefreshSleep: (TimeInterval) async throws -> Void
    /// 天気の再試行と暫定指数の期限に使う待機処理（テストで差し替える）
    private let delaySleep: (TimeInterval) async throws -> Void
    /// 天気の取得に失敗している間、短い間隔で取り直すタスク。
    @ObservationIgnored private var weatherRetryTask: Task<Void, Never>?
    /// 失敗が続いている再試行の回数。間隔を段階的に延ばすために使う。
    @ObservationIgnored private var weatherRetryAttempt = 0
    /// 観測地変更の一括取得で、天気の到着を待っている間 true。
    /// この間に終わった当夜の再計算は指数を作らない（天気抜きの指数を一時的に出さないため）。
    @ObservationIgnored private var isAwaitingLocationWeather = false
    #if os(macOS)
    /// 日付の切り替わり・時計の変更・スリープ復帰の通知を待つタスク。
    @ObservationIgnored private var systemTimeChangeTasks: [Task<Void, Never>] = []
    #endif
    /// 最後に外部データを取り直した時刻と観測地。自動更新の間引きに使う。
    @ObservationIgnored private var lastExternalRefresh: (date: Date, context: SelectedLocationContext)?
    /// 天気・光害の変化をデバウンスして指数を組み直すタスク。
    @ObservationIgnored private var externalDataRecomputeTask: Task<Void, Never>?
    @ObservationIgnored private var dashboardSelectionDateHandler: ((Date) -> Void)?
    @ObservationIgnored private var hasStarted = false
    @ObservationIgnored private var lastObservedTimeZone: TimeZone
    /// 場所変更処理を最後に予約したときの locationUpdateID。
    @ObservationIgnored private var lastHandledLocationUpdateID: UUID
    @ObservationIgnored private var lastObservedCoordinate: CLLocationCoordinate2D
    @ObservationIgnored private var lastActiveReferenceDate: Date
    @ObservationIgnored private var observationStateBatchDepth = 0
    /// 天気・光害の値が変わるたびに進む世代。デバウンス後の再計算が必要かの判定に使う。
    @ObservationIgnored private var externalDataGeneration = 0
    /// 指数を最後に現在の外部データから組み立てたときの世代。
    /// 観測地変更の一括反映で指数を作り済みなら、その直後に届くデバウンス後の再計算を省く。
    @ObservationIgnored private var indexedExternalDataGeneration = 0
    /// init から onStart 後に当夜の計算結果を含む ObservationState を初めて公開するまでの signpost 区間。
    @ObservationIgnored private var startupSignpostState: OSSignpostIntervalState?
    /// 観測日判定に使う夜の境界のキャッシュ。画面描画から繰り返し呼ばれても日没・日の出の探索を繰り返さない。
    /// 観測地の変更では旧座標と新座標の観測日を交互に引くため、直近 2 地点分を保持する。
    @ObservationIgnored private var observationDayBoundariesCache: [ObservationDayBoundariesCacheEntry] = []

    private struct ObservationDayBoundariesCacheEntry {
        let coordinate: CLLocationCoordinate2D
        let timeZoneIdentifier: String
        let boundaries: StarMapDateLogic.ObservationDayBoundaries
    }

    /// 観測日境界のキャッシュに残す地点数。
    private static let observationDayBoundariesCacheCapacity = 2

    // MARK: - Startup Stage 0

    /// Stage 0 は同期・最小の初期化に限定し、サービスのインスタンスだけを生成する。
    /// ファイル I/O・解凍・デコード・天体計算は行わない。
    /// 重いデータは起動後にロードする。
    /// 重いデータのロードは各サービスが非同期に行う。
    /// 光害グリッドは BortleGridProvider、星カタログは StarCatalog.preloadedStars() が担当する。
    init(locationController: LocationController? = nil,
         weatherService: (any WeatherProviding)? = nil,
         lightPollutionService: LightPollutionService? = nil,
         calculationService: NightCalculating? = nil,
         favoriteDefaults: UserDefaults = .standard,
         kvStore: any UbiquitousKeyValueStoring = NSUbiquitousKeyValueStore.default,
         notificationCenter: NotificationCenter = .default,
         now: @escaping () -> Date = Date.init,
         foregroundRefreshSleep: @escaping (TimeInterval) async throws -> Void = {
             try await Task.sleep(for: .seconds($0))
         },
         delaySleep: @escaping (TimeInterval) async throws -> Void = {
             try await Task.sleep(for: .seconds($0))
         }) {
        let initStart = ContinuousClock.now
        startupSignpostState = PerformanceSignposts.signposter.beginInterval("AppStartupToFirstState")
        self.locationController = locationController ?? LocationController()
        self.weatherService = weatherService ?? WeatherKitService()
        self.starGazingIndexBuilder = StarGazingIndexBuilder(weatherService: self.weatherService)
        self.now = now
        self.foregroundRefreshSleep = foregroundRefreshSleep
        self.delaySleep = delaySleep
        self.lightPollutionService = lightPollutionService ?? LightPollutionService()
        let favorites = FavoritesComposition.make(
            defaults: favoriteDefaults,
            kvStore: kvStore,
            center: notificationCenter
        )
        self.favoriteStore = favorites.store
        self.favoriteSyncReconciler = favorites.reconciler
        self.calculationService = calculationService ?? NightCalculationService()
        self.locationRefreshFetcher = LocationRefreshFetcher(
            calculationService: self.calculationService,
            weatherService: self.weatherService,
            lightPollutionService: self.lightPollutionService
        )
        self.lastObservedTimeZone = self.locationController.selectedTimeZone
        self.lastHandledLocationUpdateID = self.locationController.locationUpdateID
        self.lastObservedCoordinate = self.locationController.selectedLocation
        // 起動直後の「今日」も観測日で選ぶ。深夜〜明け方の起動では進行中の前夜を選ぶ。
        // Stage 0 の例外として日没・日の出の探索（2 夜分）だけを行う。ファイル I/O は伴わない。
        let launchDate = now()
        let launchLocation = self.locationController.selectedLocation
        let launchTimeZone = self.locationController.selectedTimeZone
        let launchBoundaries = StarMapDateLogic.observationDayBoundaries(
            containing: launchDate,
            location: launchLocation,
            timeZone: launchTimeZone
        )
        self.selectedDate = launchBoundaries.observationDate(for: launchDate)
        self.lastActiveReferenceDate = launchDate
        // onStart や画面描画での観測日判定が同じ探索を繰り返さないよう、境界をキャッシュしておく
        self.observationDayBoundariesCache = [
            ObservationDayBoundariesCacheEntry(
                coordinate: launchLocation,
                timeZoneIdentifier: launchTimeZone.identifier,
                boundaries: launchBoundaries
            )
        ]
        publishObservationState()
        setupObservers()
        #if os(macOS)
        observeSystemTimeChanges(notificationCenter: notificationCenter)
        #endif
        // Stage 1 相当。星図を開く前に星カタログを先読みしてデコードを済ませる。
        Task.detached(priority: .utility) {
            _ = await StarCatalog.preloadedStars()
        }
        let elapsedMs = Int((ContinuousClock.now - initStart) / .milliseconds(1))
        logger.notice("event=appControllerInit elapsedMs=\(elapsedMs, privacy: .public)")
    }

    func bindDashboardCommandBridge(
        _ bridge: DashboardCommandBridge,
        onSelectDate: ((Date) -> Void)? = nil
    ) {
        dashboardSelectionDateHandler = onSelectDate
        bridge.selectionHandler = { [weak self] selection in
            self?.handleDashboardSelection(selection)
        }
    }

    deinit {
        calculationTask?.cancel()
        upcomingTask?.cancel()
        locationTask?.cancel()
        externalDataTask?.cancel()
        externalDataRecomputeTask?.cancel()
        foregroundRefreshTask?.cancel()
        weatherRetryTask?.cancel()
        #if os(macOS)
        systemTimeChangeTasks.forEach { $0.cancel() }
        #endif
    }

    // MARK: - Startup Stage 1

    /// Stage 1 の開始点。描画後に当夜・予報計算と外部データ取得を非同期で開始する。
    /// `referenceDate` を省略すると注入された現在時刻を使う。選択日は現在の観測日（深夜〜明け方は前日）にする。
    func onStart(referenceDate: Date? = nil, refreshExternalData: Bool = true) {
        guard !hasStarted else { return }
        hasStarted = true
        PerformanceSignposts.signposter.emitEvent("AppControllerOnStart")
        let referenceDate = referenceDate ?? now()
        lastActiveReferenceDate = referenceDate
        // 選択日・読み込み中フラグを 1 回の ObservationState 配信にまとめる。
        performObservationStateBatchUpdate {
            selectedDate = currentObservationDate(referenceDate: referenceDate)
            recalculate()
            recalculateUpcoming(referenceDate: referenceDate)
        }
        if refreshExternalData {
            refreshExternalDataInBackground()
        }
    }

    /// Stage 1 の再開点。前景復帰時も計算と外部データ取得を非同期で開始する。
    /// 再計算や更新処理は UI をブロックしない。
    /// 「今日」を追っていた（選択日が前回の観測日だった）ときだけ、観測日が切り替わったら新しい観測日へ進める。
    /// 観測日は夜が明けるまで切り替わらないため、今夜を見ている途中で深夜 0 時を越えても選択日は変わらない。
    func handleSceneDidBecomeActive(referenceDate: Date? = nil, refreshExternalData: Bool = true) {
        let referenceDate = referenceDate ?? now()
        guard hasStarted else {
            onStart(referenceDate: referenceDate, refreshExternalData: refreshExternalData)
            return
        }

        let timeZone = selectedTimeZone
        let previousObservationDate = currentObservationDate(referenceDate: lastActiveReferenceDate)
        let activeObservationDate = currentObservationDate(referenceDate: referenceDate)
        let wasTrackingCurrentNight = ObservationTimeZone.isDate(
            selectedDate,
            inSameDayAs: previousObservationDate,
            timeZone: timeZone
        )
        let observationDateDidChange = !ObservationTimeZone.isDate(
            previousObservationDate,
            inSameDayAs: activeObservationDate,
            timeZone: timeZone
        )

        lastActiveReferenceDate = referenceDate
        // 圏外で選んだ地点は地名とタイムゾーンが暫定のまま残るため、復帰や定期更新のたびに解決をやり直す。
        locationController.retryPendingLocationResolutionIfNeeded()

        if observationDateDidChange && wasTrackingCurrentNight {
            selectedDate = activeObservationDate
            recalculate()
        }

        // 30 分ごとの定期更新で毎回 9 夜分を計算し直さないよう、観測日・観測地が変わった場合か予報が空の場合だけ計算する。
        let context = selectedLocationContext
        let upcomingMatchesLocation = upcomingNights.first.map {
            context.matches(coordinate: $0.location, timeZoneIdentifier: $0.timeZoneIdentifier)
        } ?? false
        if observationDateDidChange || !upcomingMatchesLocation {
            recalculateUpcoming(referenceDate: referenceDate)
        }
        if refreshExternalData && shouldAutomaticallyRefreshExternalData() {
            refreshExternalDataInBackground()
        }
    }

    // MARK: - Foreground Refresh

    /// 自動更新（前景復帰・定期更新）で外部データを取り直す最短間隔。
    /// WeatherKit の呼び出しを抑えつつ、現在気温の表示上限（90 分）より前に入れ替える。
    static let automaticRefreshInterval: TimeInterval = 30 * 60

    /// 前面にある間、`automaticRefreshInterval` ごとに前景復帰と同じ更新を行う。
    /// ウィンドウを開いたままでは前景復帰が起きず、日付切り替えや天気の再取得が止まるため。
    func startForegroundRefresh() {
        guard foregroundRefreshTask == nil else { return }
        // sleep を先に取り出し、待機中に自身を保持しない
        let sleep = foregroundRefreshSleep
        foregroundRefreshTask = Task { [weak self] in
            while !Task.isCancelled {
                do {
                    try await sleep(Self.automaticRefreshInterval)
                } catch {
                    return
                }
                guard !Task.isCancelled, let self else { return }
                self.handleSceneDidBecomeActive(referenceDate: self.now())
            }
        }
        // 前面に戻った時点で失敗が残っていれば、再試行を仕掛け直す。
        scheduleWeatherRetryIfNeeded()
    }

    /// 前面から外れたら定期更新を止める。
    func stopForegroundRefresh() {
        foregroundRefreshTask?.cancel()
        foregroundRefreshTask = nil
        weatherRetryTask?.cancel()
        weatherRetryTask = nil
        weatherRetryAttempt = 0
    }

    /// 天気の取得に失敗している間の再試行間隔（秒）。失敗が続くたびに次の値へ進み、最後の値で止まる。
    /// 根拠: 起動時に圏外だった場合、回線が戻ってから定期更新（30 分）を待たずに復旧させる。
    ///       失敗が続く間は間隔を延ばし、WeatherKit の呼び出しと電池の消費を抑える。
    static let weatherRetryIntervals: [TimeInterval] = [60, 120, 300]

    /// 天気の取得に失敗していれば、前面にある間だけ短い間隔で取り直す予約を入れる。成功していれば予約を解く。
    private func scheduleWeatherRetryIfNeeded() {
        guard weatherService.errorMessage != nil else {
            weatherRetryTask?.cancel()
            weatherRetryTask = nil
            weatherRetryAttempt = 0
            return
        }
        // 前面にない間は再試行しない（次の前景復帰で取り直す）。
        guard foregroundRefreshTask != nil, weatherRetryTask == nil else { return }
        let intervals = Self.weatherRetryIntervals
        let delay = intervals[min(weatherRetryAttempt, intervals.count - 1)]
        weatherRetryAttempt += 1
        // sleep を先に取り出し、待機中に自身を保持しない
        let sleep = delaySleep
        weatherRetryTask = Task { [weak self] in
            do {
                try await sleep(delay)
            } catch {
                return
            }
            guard !Task.isCancelled, let self else { return }
            self.weatherRetryTask = nil
            guard self.weatherService.errorMessage != nil else {
                self.weatherRetryAttempt = 0
                return
            }
            self.refreshExternalDataInBackground()
        }
    }

    #if os(macOS)
    /// 日付の切り替わり・時計やタイムゾーンの変更・スリープ復帰で、前景復帰と同じ更新を行う。
    /// macOS はウィンドウを開いたままでは前景復帰が起きず、定期更新（30 分）まで「今日」の切り替えが遅れるため。
    /// iOS は iOSRootView が significantTimeChangeNotification で同じ処理を呼ぶ。
    private func observeSystemTimeChanges(notificationCenter: NotificationCenter) {
        let sources: [(center: NotificationCenter, name: Notification.Name, refreshesExternalData: Bool)] = [
            (notificationCenter, .NSCalendarDayChanged, false),
            (notificationCenter, .NSSystemClockDidChange, false),
            (notificationCenter, .NSSystemTimeZoneDidChange, false),
            // スリープ中は定期更新も止まっているため、復帰時は天気も取り直す（間引きは通常どおり効く）。
            (NSWorkspace.shared.notificationCenter, NSWorkspace.didWakeNotification, true)
        ]
        systemTimeChangeTasks = sources.map { source in
            Task { [weak self] in
                // Notification は Sendable ではないため、通知の中身は捨てて到着だけを受け取る。
                for await _ in source.center.notifications(named: source.name).map({ _ in () }) {
                    guard let self else { return }
                    self.handleSystemTimeChange(refreshExternalData: source.refreshesExternalData)
                }
            }
        }
    }

    private func handleSystemTimeChange(refreshExternalData: Bool) {
        // 起動処理（onStart）より前に届いた通知では何もしない。起動時に現在時刻で初期化される。
        guard hasStarted else { return }
        handleSceneDidBecomeActive(refreshExternalData: refreshExternalData)
    }
    #endif

    /// 同じ観測地を `automaticRefreshInterval` 以内に取り直していれば自動更新を見送る。
    /// 直前の天気取得が失敗していれば、回線復帰後の前景復帰ですぐ取り直せるよう間引かない。
    private func shouldAutomaticallyRefreshExternalData() -> Bool {
        guard weatherService.errorMessage == nil else { return true }
        guard let lastExternalRefresh,
              isSelectedLocationContext(lastExternalRefresh.context) else { return true }
        return now().timeIntervalSince(lastExternalRefresh.date) >= Self.automaticRefreshInterval
    }

    // MARK: - Startup Stage 2

    /// Stage 2 は遅延・オンデマンドで、星図の初回計算は表示時に行う。
    /// 地形データは TerrainService の初回使用時に読み込む。

    // MARK: - Public Methods

    /// 注入された時計での現在時刻。星空指数のモード補正など、ベース指数と同じ「今」で評価したい箇所が使う。
    func currentDate() -> Date {
        now()
    }

    /// 現在の観測日（夜の始まる日）の 0:00 を、選択中の観測地・タイムゾーンで返す。アプリ全体の「今日」の定義。
    /// 前日の日没〜当日の日の出の間（深夜〜明け方）は前日を返す。
    /// - Parameter referenceDate: 判定に使う時刻。nil なら注入された現在時刻。
    func currentObservationDate(referenceDate: Date? = nil) -> Date {
        observationDate(
            for: referenceDate ?? now(),
            coordinate: locationController.selectedLocation,
            timeZone: selectedTimeZone
        )
    }

    /// 指定した時刻・観測地での観測日を返す。暦日と観測地が同じ間は夜の境界を使い回す。
    private func observationDate(
        for referenceDate: Date,
        coordinate: CLLocationCoordinate2D,
        timeZone: TimeZone
    ) -> Date {
        if let cache = observationDayBoundariesCache.first(where: {
            $0.timeZoneIdentifier == timeZone.identifier
                && $0.coordinate.isSameCoordinate(as: coordinate)
                && ObservationTimeZone.isDate($0.boundaries.today, inSameDayAs: referenceDate, timeZone: timeZone)
        }) {
            return cache.boundaries.observationDate(for: referenceDate)
        }
        let boundaries = StarMapDateLogic.observationDayBoundaries(
            containing: referenceDate,
            location: coordinate,
            timeZone: timeZone
        )
        // 同じ地点の古い暦日の境界は入れ替え、残りは新しい順に上限まで残す。
        observationDayBoundariesCache.removeAll {
            $0.timeZoneIdentifier == timeZone.identifier && $0.coordinate.isSameCoordinate(as: coordinate)
        }
        observationDayBoundariesCache.insert(
            ObservationDayBoundariesCacheEntry(
                coordinate: coordinate,
                timeZoneIdentifier: timeZone.identifier,
                boundaries: boundaries
            ),
            at: 0
        )
        if observationDayBoundariesCache.count > Self.observationDayBoundariesCacheCapacity {
            observationDayBoundariesCache.removeLast(
                observationDayBoundariesCache.count - Self.observationDayBoundariesCacheCapacity
            )
        }
        return boundaries.observationDate(for: referenceDate)
    }

    /// 選択中の観測地に対応する天気予報を更新します。
    func refreshWeather() async {
        await refreshWeather(using: selectedLocationContext)
    }

    /// 選択中の観測地に対応する光害データを更新します。
    func refreshLightPollution() async {
        await refreshLightPollution(using: selectedLocationContext)
    }

    /// 選択中の観測地に対応する外部データを同一コンテキストで更新します。
    func refreshExternalData() async {
        await refreshExternalData(using: selectedLocationContext)
    }

    /// 選択日を更新し、必要な当夜再計算を開始します。
    func selectObservationDate(_ date: Date, timeZone: TimeZone? = nil) {
        let effectiveTimeZone = timeZone ?? selectedTimeZone
        let normalizedDate = ObservationTimeZone.startOfDay(for: date, timeZone: effectiveTimeZone)
        guard !ObservationTimeZone.isDate(
            selectedDate,
            inSameDayAs: normalizedDate,
            timeZone: effectiveTimeZone
        ) else {
            return
        }
        selectedDate = normalizedDate
        recalculate()
    }

    /// 外部データ更新を fire-and-forget で開始します。
    func refreshExternalDataInBackground() {
        externalDataTask?.cancel()
        let context = selectedLocationContext
        lastExternalRefresh = (now(), context)
        externalDataTask = Task { [weak self] in
            guard let self else { return }
            await self.refreshExternalData(using: context)
            guard !Task.isCancelled else { return }
            self.scheduleWeatherRetryIfNeeded()
        }
    }

    private func bringMainWindowToFront() {
        #if os(macOS)
        NSApp.activate()
        #endif
    }

    // MARK: - Calculation

    /// 選択中の観測日・観測地で当夜の集計を再計算します。
    func recalculate() {
        calculationTask?.cancel()
        performObservationStateBatchUpdate {
            isCalculating = true
            nightSummary = nil
            starGazingIndex = nil
        }
        let context = selectedLocationContext
        let date = selectedDate
        calculationTask = Task {
            let summary = await calculationService.calculateNightSummary(
                date: date,
                location: context.coordinate,
                timeZone: context.timeZone
            )
            // 取り消されたときは、取り消した側が isCalculating を引き継いでいる。
            guard !Task.isCancelled else { return }
            // 取り消されずに観測地だけ変わっていたら、結果を捨てて今の観測地で計算し直す。
            // このタスクが isCalculating を下ろす役なので、ここで止めると読み込み中のまま残る。
            guard isSelectedLocationContext(context) else {
                recalculate()
                return
            }
            performObservationStateBatchUpdate {
                nightSummary = summary
                // 観測地変更の天気を待っている間は指数を作らず、計算中の表示を続ける。
                // ここで作ると、天気抜き（または旧キャッシュ）の指数が天気の到着まで一時的に表示される。
                // 天気の到着（applyLocationRefresh）か期限切れ（applyProvisionalIndexes）が指数を作る。
                guard !isAwaitingLocationWeather else { return }
                isCalculating = false
                recomputeStarGazingIndex()
            }
        }
    }

    /// 選択中の観測地に対する今後の予報日数分の集計を再計算します。
    /// 予報の先頭は現在の観測日（深夜〜明け方は進行中の前夜）にし、「今日」を追う選択日と揃える。
    /// - Parameter referenceDate: 現在時刻として扱う時刻。nil なら注入された現在時刻。
    func recalculateUpcoming(referenceDate: Date? = nil) {
        upcomingTask?.cancel()
        if !isUpcomingLoading {
            isUpcomingLoading = true
        }
        let context = selectedLocationContext
        let today = observationDate(
            for: referenceDate ?? now(),
            coordinate: context.coordinate,
            timeZone: context.timeZone
        )
        upcomingTask = Task {
            let upcoming = await calculationService.calculateUpcomingNights(
                from: today,
                location: context.coordinate,
                timeZone: context.timeZone,
                days: ForecastConfiguration.upcomingNightCount
            )
            guard !Task.isCancelled else { return }
            // 観測地の変更直後は、場所変更タスクがこのタスクを取り消すより先に完了することがある。
            // 結果は捨て、isUpcomingLoading を下ろす役ごと今の観測地の計算に引き継ぐ。
            guard isSelectedLocationContext(context) else {
                recalculateUpcoming(referenceDate: referenceDate)
                return
            }
            performObservationStateBatchUpdate {
                upcomingNights = upcoming
                recomputeUpcomingIndexes()
                isUpcomingLoading = false
            }
        }
    }

    /// 予報再計算の完了まで待機します。
    func recalculateUpcomingAndWait(referenceDate: Date? = nil) async {
        recalculateUpcoming(referenceDate: referenceDate)
        await upcomingTask?.value
    }

    /// 当夜の星空指数を最新の夜間サマリー・外部データから再構築します。
    func recomputeStarGazingIndex() {
        guard let summary = nightSummary else { return }
        starGazingIndex = makeStarGazingIndex(
            nightSummary: summary,
            weatherByDate: weatherService.weatherByDate,
            bortleClass: lightPollutionService.bortleClass
        )
    }

    /// 今後の夜ごとの星空指数一覧を最新の外部データから再構築します。
    func recomputeUpcomingIndexes() {
        let context = selectedLocationContext
        // 観測地の変更直後は、旧タイムゾーンで計算した夜が場所変更タスクで消されるまで残っている。
        // キーが前後の日にずれた指数を作らないよう、選択中のタイムゾーンの夜だけを使う。
        upcomingIndexes = makeUpcomingIndexes(
            upcomingNights: upcomingNights.filter { $0.timeZoneIdentifier == context.timeZone.identifier },
            weatherByDate: weatherService.weatherByDate,
            bortleClass: lightPollutionService.bortleClass,
            timeZone: context.timeZone
        )
    }

    // MARK: - Private
    private var selectedTimeZone: TimeZone {
        locationController.selectedTimeZone
    }

    private var selectedLocationContext: SelectedLocationContext {
        SelectedLocationContext(
            coordinate: locationController.selectedLocation,
            timeZone: locationController.selectedTimeZone
        )
    }

    private func isSelectedLocationContext(_ context: SelectedLocationContext) -> Bool {
        selectedLocationContext.matches(
            coordinate: context.coordinate,
            timeZoneIdentifier: context.timeZone.identifier
        )
    }

    /// 場所変更後の再取得に備えて、既存の観測結果と外部データ状態を初期化します。
    func prepareForLocationChange() {
        prepareForLocationChange(using: selectedLocationContext)
    }

    /// 場所変更後の再取得に備えて、既存の観測結果と外部データ状態を初期化します。
    private func prepareForLocationChange(using context: SelectedLocationContext) {
        externalDataTask?.cancel()
        externalDataTask = nil
        cancelActiveCalculationTasks()
        performObservationStateBatchUpdate {
            isCalculating = true
            isUpcomingLoading = true
            nightSummary = nil
            upcomingNights = []
            starGazingIndex = nil
            upcomingIndexes = [:]
        }
        weatherService.prepareForLocationChange(
            latitude: context.coordinate.latitude,
            longitude: context.coordinate.longitude,
            timeZone: context.timeZone
        )
        lightPollutionService.prepareForLocationChange()
    }

    private func refreshWeather(using context: SelectedLocationContext) async {
        await weatherService.fetchWeather(
            latitude: context.coordinate.latitude,
            longitude: context.coordinate.longitude,
            timeZone: context.timeZone
        )
    }

    private func refreshLightPollution(using context: SelectedLocationContext) async {
        await lightPollutionService.fetch(
            latitude: context.coordinate.latitude,
            longitude: context.coordinate.longitude
        )
    }

    /// 天気と光害は互いに独立しているため並行して取得する。
    /// 取得中に観測地が変わった場合の古い結果は、各サービスの `prepareForLocationChange()` で
    /// 世代が進むことで破棄される。
    private func refreshExternalData(using context: SelectedLocationContext) async {
        guard !Task.isCancelled,
              selectedLocationContext.matches(
                  coordinate: context.coordinate,
                  timeZoneIdentifier: context.timeZone.identifier
              ) else { return }
        async let weather: Void = refreshWeather(using: context)
        async let lightPollution: Void = refreshLightPollution(using: context)
        _ = await (weather, lightPollution)
    }

    private func publishObservationStateIfNeeded() {
        guard observationStateBatchDepth == 0 else { return }
        publishObservationState()
    }

    private func publishObservationState() {
        observationState = ObservationState(appController: self)
        if hasStarted, nightSummary != nil, let startupSignpostState {
            PerformanceSignposts.signposter.endInterval("AppStartupToFirstState", startupSignpostState)
            self.startupSignpostState = nil
        }
    }

    private func performObservationStateBatchUpdate(_ updates: () -> Void) {
        observationStateBatchDepth += 1
        updates()
        observationStateBatchDepth -= 1
        guard observationStateBatchDepth == 0 else { return }
        publishObservationState()
    }

    private func recomputeAllIndexes() {
        indexedExternalDataGeneration = externalDataGeneration
        performObservationStateBatchUpdate {
            recomputeStarGazingIndex()
            recomputeUpcomingIndexes()
        }
    }

    /// 観測地の変更に追従して、ローカル日付補正と関連データの一括再取得を行います。
    private func handleLocationChanged() async {
        let context = selectedLocationContext
        let timeZone = context.timeZone
        let request = prepareLocationRefreshRequest(context: context, timeZone: timeZone)
        // 天気が届くまで、天気カードを「データなし」ではなく読み込み中として表示させる。
        weatherService.beginLoading()
        isAwaitingLocationWeather = true
        // 天気は通信待ちになりうるため、計算と光害（端末内で完結）を先に表示へ出す。
        async let weatherTask = locationRefreshFetcher.fetchWeather(for: request, timeZone: timeZone)
        let local = await locationRefreshFetcher.fetchLocal(for: request, timeZone: timeZone)
        guard !Task.isCancelled else { return }
        let localDisposition = locationRefreshDisposition(for: request)
        guard localDisposition != .discard else {
            // 取り消されずに観測地だけ変わっていた場合は、新しい場所変更タスクが来ない。
            // 読み込み中の表示を残さないよう、今の観測地で取り直す。
            scheduleLocationChangeHandling()
            return
        }
        applyLocalLocationRefresh(local, disposition: localDisposition)

        // 電波の弱い場所では天気の応答に時間がかかる。期限までに届かなければ天気抜きの暫定指数を出し、
        // 届いた時点で差し替える。
        let sleep = delaySleep
        let provisionalIndexTask = Task { [weak self] in
            do {
                try await sleep(Self.provisionalIndexDelay)
            } catch {
                return
            }
            guard !Task.isCancelled, let self else { return }
            self.applyProvisionalIndexes(local, request: request)
        }
        defer { provisionalIndexTask.cancel() }

        let weatherResult = await weatherTask
        provisionalIndexTask.cancel()
        guard !Task.isCancelled else { return }
        let disposition = locationRefreshDisposition(for: request)
        guard disposition != .discard else {
            scheduleLocationChangeHandling()
            return
        }

        applyLocationRefresh(
            LocationRefreshPayload(
                nightSummary: local.nightSummary,
                upcomingNights: local.upcomingNights,
                weatherResult: weatherResult,
                lightPollutionResult: local.lightPollutionResult,
                starGazingIndex: makeStarGazingIndex(
                    nightSummary: local.nightSummary,
                    weatherByDate: weatherResult.weatherByDate,
                    bortleClass: local.lightPollutionResult.bortleClass
                ),
                upcomingIndexes: makeUpcomingIndexes(
                    upcomingNights: local.upcomingNights,
                    weatherByDate: weatherResult.weatherByDate,
                    bortleClass: local.lightPollutionResult.bortleClass,
                    timeZone: timeZone
                )
            ),
            disposition: disposition
        )
    }

    /// 天気の到着前に、計算済みの当夜・予報と光害を表示へ出す。
    /// 星空指数は天気が揃ってから作るため、読み込み中フラグは下ろさない（指数の欄だけ計算中の表示が続く）。
    private func applyLocalLocationRefresh(
        _ local: LocalLocationRefreshResults,
        disposition: LocationRefreshDisposition
    ) {
        performObservationStateBatchUpdate {
            lightPollutionService.applyFetchResult(local.lightPollutionResult)
            // 光害の反映や直前の初期化で予約されたデバウンス後の再計算を見送らせる。
            // ここで再計算すると、天気抜きの指数が天気の到着まで一時的に表示されてしまう。
            indexedExternalDataGeneration = externalDataGeneration
            upcomingNights = local.upcomingNights
            // 取得中に選択日が変わっていた場合、当夜分は選択日の再計算に任せる。
            if disposition == .applyAll {
                nightSummary = local.nightSummary
            }
        }
    }

    /// 観測地変更後、天気を待たずに暫定の指数を出すまでの時間（秒）。
    /// 根拠: 通常の回線では WeatherKit は 1〜2 秒で応答する。それを大きく超えたら電波が弱いとみなし、
    ///       天気なしの指数（信頼度キャップ付き）を先に見せる。
    static let provisionalIndexDelay: TimeInterval = 8

    /// 天気が期限までに届かなかったとき、計算済みの夜と光害だけで指数を作って表示する。
    /// 天気サービスは読み込み中のままにし、天気が届けば applyLocationRefresh が差し替える。
    private func applyProvisionalIndexes(
        _ local: LocalLocationRefreshResults,
        request: LocationRefreshRequest
    ) {
        guard isAwaitingLocationWeather else { return }
        let disposition = locationRefreshDisposition(for: request)
        guard disposition != .discard else { return }
        isAwaitingLocationWeather = false
        let context = selectedLocationContext
        performObservationStateBatchUpdate {
            upcomingIndexes = makeUpcomingIndexes(
                upcomingNights: local.upcomingNights,
                weatherByDate: weatherService.weatherByDate,
                bortleClass: local.lightPollutionResult.bortleClass,
                timeZone: context.timeZone
            )
            isUpcomingLoading = false
            // 当夜の計算がまだ終わっていなければ、その完了時に指数が作られる。
            if hasCurrentNightSummaryForSelection() {
                recomputeStarGazingIndex()
                isCalculating = false
            }
        }
    }

    private func prepareLocationRefreshRequest(
        context: SelectedLocationContext,
        timeZone: TimeZone
    ) -> LocationRefreshRequest {
        let normalizedDate = selectedDateAfterLocationChange(
            from: lastObservedTimeZone,
            to: timeZone,
            newCoordinate: context.coordinate
        )
        lastObservedTimeZone = timeZone
        lastObservedCoordinate = context.coordinate
        performObservationStateBatchUpdate {
            selectedDate = ObservationTimeZone.startOfDay(for: normalizedDate, timeZone: timeZone)
            prepareForLocationChange(using: context)
        }
        return LocationRefreshRequest(
            selectedDate: selectedDate,
            coordinate: context.coordinate,
            timeZoneIdentifier: context.timeZone.identifier,
            upcomingStartDate: observationDate(
                for: now(),
                coordinate: context.coordinate,
                timeZone: context.timeZone
            )
        )
    }

    private func scheduleLocationChangeHandling() {
        locationTask?.cancel()
        locationTask = Task { [weak self] in
            guard let self else { return }
            await handleLocationChanged()
        }
    }

    private func setupObservers() {
        // 地点・タイムゾーンの変更は書き込み直後に同期的に受け取る（旧 @Published の sink と同じ順序）。
        // 続けて日付を選ぶ経路（ダッシュボード・星図等）が、新しいタイムゾーンへ合わせ済みの選択日を
        // 前提にできるようにするため。
        locationController.selectionDidChange = { [weak self] in
            self?.handleLocationSelectionChange()
        }

        observeExternalDataChanges()
    }

    /// タイムゾーンは最後に反映した識別子から変わったときだけ（旧 removeDuplicates）、
    /// 場所変更処理は locationUpdateID が進んだときだけ扱う。
    /// LocationController はタイムゾーンを locationUpdateID より先に更新するため、タイムゾーンの反映が先に済む。
    private func handleLocationSelectionChange() {
        confirmProvisionalFavoriteTimeZonesIfNeeded()
        handleSelectedTimeZoneChangeIfNeeded()
        let locationUpdateID = locationController.locationUpdateID
        guard locationUpdateID != lastHandledLocationUpdateID else { return }
        lastHandledLocationUpdateID = locationUpdateID
        scheduleLocationChangeHandling()
    }

    /// 選択中の地点のタイムゾーンが確定したら、同じ地点を暫定のタイムゾーンで保存しているお気に入りを書き換える。
    /// 暫定のまま残ると、サイドバーやダッシュボードの点数が固定オフセットで計算され続ける。
    /// 書き換えるのは timeZoneIdentifier の値だけで、保存形式は変わらない。
    private func confirmProvisionalFavoriteTimeZonesIfNeeded() {
        guard !locationController.isSelectedTimeZoneProvisional else { return }
        let coordinate = locationController.selectedLocation
        let confirmedIdentifier = locationController.selectedTimeZone.identifier
        guard !ApproximateTimeZoneResolver.isProvisionalIdentifier(confirmedIdentifier) else { return }
        let favorites = favoriteStore.loadAll()
        var didChange = false
        let updated = favorites.map { favorite -> FavoriteLocation in
            guard favorite.isNear(latitude: coordinate.latitude, longitude: coordinate.longitude),
                  ApproximateTimeZoneResolver.isProvisionalIdentifier(favorite.timeZoneIdentifier)
                    || TimeZone(identifier: favorite.timeZoneIdentifier) == nil else {
                return favorite
            }
            didChange = true
            var confirmed = favorite
            confirmed.timeZoneIdentifier = confirmedIdentifier
            return confirmed
        }
        guard didChange else { return }
        favoriteStore.save(updated)
    }

    /// 天気・光害の値が変わるたびに世代を進め、デバウンス後に指数を組み直す。
    /// 世代は変更の時点で同期的に進める。観測地変更の一括反映は値を書き込んだ直後に世代を記録して
    /// 直後の再計算を省くため、次の実行機会まで遅れて届く Observations では世代がずれてしまう。
    private func observeExternalDataChanges() {
        withObservationTracking {
            _ = weatherService.weatherByDate
            _ = lightPollutionService.bortleClass
        } onChange: { [weak self] in
            // 天気・光害サービスは MainActor 上でのみ更新されるため、通知もメインスレッドで届く。
            MainActor.assumeIsolated {
                guard let self else { return }
                self.externalDataGeneration += 1
                self.scheduleExternalDataRecompute()
                // onChange は 1 回きりのため、次の変更に備えて登録し直す。
                self.observeExternalDataChanges()
            }
        }
    }

    private func scheduleExternalDataRecompute() {
        externalDataRecomputeTask?.cancel()
        externalDataRecomputeTask = Task { [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(100))
            } catch {
                return
            }
            guard let self else { return }
            // 観測地変更の一括反映で、この外部データから指数を作り済みなら再計算しない。
            guard self.externalDataGeneration != self.indexedExternalDataGeneration else { return }
            self.recomputeAllIndexes()
        }
    }

    func locationRefreshDisposition(for request: LocationRefreshRequest) -> LocationRefreshDisposition {
        let context = selectedLocationContext
        guard context.matches(coordinate: request.coordinate, timeZoneIdentifier: request.timeZoneIdentifier) else {
            return .discard
        }

        if !ObservationTimeZone.isDate(
            selectedDate,
            inSameDayAs: request.selectedDate,
            timeZone: context.timeZone
        ) {
            return .applyLocationDataOnly
        }

        return .applyAll
    }

    /// 観測地変更で取得した一括データを、現在の選択状態に応じて安全に反映します。
    func applyLocationRefresh(
        _ payload: LocationRefreshPayload,
        disposition: LocationRefreshDisposition
    ) {
        // 古い観測地のデータは何も反映しない。読み込み中フラグは取り直す側が下ろす。
        guard disposition != .discard else { return }
        isAwaitingLocationWeather = false
        // キャッシュから返した天気は取り直していないため、自動更新の間引きは元の取得時刻を基準にする。
        // 現在時刻で上書きすると、地点を行き来するだけで再取得が永久に見送られる。
        lastExternalRefresh = (payload.weatherResult.cachedAt ?? now(), selectedLocationContext)
        // 外部データ・予報・当夜の結果を 1 回の ObservationState 配信にまとめる。
        performObservationStateBatchUpdate {
            weatherService.applyFetchResult(payload.weatherResult)
            lightPollutionService.applyFetchResult(payload.lightPollutionResult)
            // payload の指数は今反映した外部データから作っているため、デバウンス後の再計算は不要。
            indexedExternalDataGeneration = externalDataGeneration
            upcomingNights = payload.upcomingNights
            upcomingIndexes = payload.upcomingIndexes
            isUpcomingLoading = false

            switch disposition {
            case .discard:
                return
            case .applyAll:
                nightSummary = payload.nightSummary
                starGazingIndex = payload.starGazingIndex
                isCalculating = false
            case .applyLocationDataOnly:
                if hasCurrentNightSummaryForSelection() {
                    recomputeStarGazingIndex()
                    isCalculating = false
                } else {
                    isCalculating = false
                    recalculateCurrentNightIfNeeded()
                }
            }
        }
        scheduleWeatherRetryIfNeeded()
    }

    /// 観測地が変わったときの選択日を返す。
    /// 旧地点の「今日」（観測日）を追っていた場合は新地点の観測日へ合わせ直し、それ以外は暦日を保つ。
    /// 暦日のまま写すと、東京の朝にニューヨークへ移ると現地では翌日の夜が選ばれてしまう。
    private func selectedDateAfterLocationChange(
        from previousTimeZone: TimeZone,
        to newTimeZone: TimeZone,
        newCoordinate: CLLocationCoordinate2D
    ) -> Date {
        let referenceDate = now()
        let previousObservationDate = observationDate(
            for: referenceDate,
            coordinate: lastObservedCoordinate,
            timeZone: previousTimeZone
        )
        if ObservationTimeZone.isDate(selectedDate, inSameDayAs: previousObservationDate, timeZone: previousTimeZone) {
            return observationDate(for: referenceDate, coordinate: newCoordinate, timeZone: newTimeZone)
        }
        return ObservationTimeZone.preservingCalendarDay(selectedDate, from: previousTimeZone, to: newTimeZone)
    }

    /// 観測地のタイムゾーンが最後に反映したものから変わっていれば、選択日を新しいタイムゾーンへ合わせる。
    private func handleSelectedTimeZoneChangeIfNeeded() {
        let timeZone = locationController.selectedTimeZone
        guard timeZone.identifier != lastObservedTimeZone.identifier else { return }
        handleSelectedTimeZoneChanged(to: timeZone)
    }

    private func handleSelectedTimeZoneChanged(to newTimeZone: TimeZone) {
        let previousTimeZone = lastObservedTimeZone
        let newCoordinate = locationController.selectedLocation
        // 「今夜を追っていたか」は旧座標 + 旧タイムゾーンの組で判定する。
        let normalizedDate = selectedDateAfterLocationChange(
            from: previousTimeZone,
            to: newTimeZone,
            newCoordinate: newCoordinate
        )
        // 座標も同時に進め、後続の位置ハンドラが「旧座標 + 新タイムゾーン」の混在で判定しないようにする。
        lastObservedTimeZone = newTimeZone
        lastObservedCoordinate = newCoordinate
        guard normalizedDate != selectedDate else { return }
        selectedDate = normalizedDate
    }

    private func cancelActiveCalculationTasks() {
        calculationTask?.cancel()
        calculationTask = nil
        upcomingTask?.cancel()
        upcomingTask = nil
    }

    func makeStarGazingIndex(
        nightSummary: NightSummary,
        weatherByDate: [String: DayWeatherSummary],
        bortleClass: Double?
    ) -> StarGazingIndex {
        starGazingIndexBuilder.index(
            for: nightSummary,
            weatherByDate: weatherByDate,
            bortleClass: bortleClass,
            referenceDate: now()
        )
    }

    func makeUpcomingIndexes(
        upcomingNights: [NightSummary],
        weatherByDate: [String: DayWeatherSummary],
        bortleClass: Double?,
        timeZone: TimeZone
    ) -> [Date: StarGazingIndex] {
        var indexes: [Date: StarGazingIndex] = [:]
        // 辞書のキーは表示側が選択中のタイムゾーンで引くため、そのタイムゾーンの日付で作る。
        // 呼び出し側は同じタイムゾーンで計算した夜だけを渡す。違うとキーが前後の日にずれるので、その夜は指数を作らない。
        let calendar = ObservationTimeZone.gregorianCalendar(timeZone: timeZone)
        let referenceDate = now()
        for night in upcomingNights {
            guard night.timeZoneIdentifier == timeZone.identifier else {
                assertionFailure("予報の夜のタイムゾーン \(night.timeZoneIdentifier) がキーのタイムゾーン \(timeZone.identifier) と違う")
                continue
            }
            indexes[calendar.startOfDay(for: night.date)] = starGazingIndexBuilder.index(
                for: night,
                weatherByDate: weatherByDate,
                bortleClass: bortleClass,
                referenceDate: referenceDate
            )
        }
        return indexes
    }

    private func hasCurrentNightSummaryForSelection() -> Bool {
        guard let nightSummary else { return false }
        let context = selectedLocationContext
        return ObservationTimeZone.isDate(
            nightSummary.date,
            inSameDayAs: selectedDate,
            timeZone: context.timeZone
        )
            && context.matches(coordinate: nightSummary.location, timeZoneIdentifier: nightSummary.timeZoneIdentifier)
    }

    private func recalculateCurrentNightIfNeeded() {
        guard !isCalculating else { return }
        guard !hasCurrentNightSummaryForSelection() else { return }
        recalculate()
    }

    private func handleDashboardSelection(_ selection: DashboardSelection) {
        // お気に入りの名前とタイムゾーンは分かっているので、逆ジオコーディングを待たずに即時反映する。
        // タイムゾーンが先に確定することで、続く日付選択が観測地の暦日として解釈される。
        locationController.selectCoordinate(
            CLLocationCoordinate2D(
                latitude: selection.location.latitude,
                longitude: selection.location.longitude
            ),
            name: selection.location.name,
            timeZoneIdentifier: selection.location.timeZoneIdentifier
        )
        dashboardSelectionDateHandler?(selection.date)
        bringMainWindowToFront()
    }
}

private extension AppController.ObservationState {
    @MainActor
    init(appController: AppController) {
        self.init(
            selectedDate: appController.selectedDate,
            nightSummary: appController.nightSummary,
            upcomingNights: appController.upcomingNights,
            starGazingIndex: appController.starGazingIndex,
            upcomingIndexes: appController.upcomingIndexes,
            isCalculating: appController.isCalculating,
            isUpcomingLoading: appController.isUpcomingLoading
        )
    }
}

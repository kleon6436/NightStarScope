import CoreLocation
import Foundation
import MapKit
import Observation

@MainActor
/// ダッシュボードの地点比較、検索、選択状態を管理する ViewModel。
protocol ComparisonControlling: AnyObject {
    var matrix: ComparisonMatrix { get }
    var dayCount: Int { get set }

    func refresh(referenceDate: Date, locations: [FavoriteLocation]?) async
    func computeMatrix(referenceDate: Date, locations: [FavoriteLocation]?) async -> ComparisonMatrix
}

extension ComparisonController: ComparisonControlling {}

@MainActor
/// 複数地点の比較カードと検索状態をまとめて制御する。
@Observable
final class DashboardViewModel {
    /// 比較結果の並び順を表す。
    enum SortKey: String, CaseIterable, Identifiable {
        case score
        case name
        case bestDate

        var id: String { rawValue }

        var label: String {
            switch self {
            case .score:
                return L10n.tr("スコア順")
            case .name:
                return L10n.tr("地点名")
            case .bestDate:
                return L10n.tr("最良日順")
            }
        }
    }

    /// 置き換えられた選択を元に戻すための情報。
    struct SwappedSelection: Equatable, Sendable {
        let removedID: UUID
        let removedName: String
        let addedID: UUID
        let addedName: String
    }

    /// すでに存在した地点か、新規登録かを表す。
    enum RegistrationOutcome: Equatable, Sendable {
        case alreadyExisted(existingID: UUID)
        case registered(newID: UUID, swap: SwappedSelection?)
    }

    /// お気に入りストア（@Observable）へ転送する。写しを持たないため、登録・削除の save は常に最新の一覧から作る。
    var availableFavorites: [FavoriteLocation] { favoriteStore.loadAll() }
    var selectedIDs: Set<UUID> = []
    var sortKey: SortKey = .score
    let searchController: DashboardSearchController
    var searchText: String = ""
    /// 検索欄へフォーカスを移す要求。値が変わるたびに検索欄がフォーカスを取る。
    private(set) var searchFocusTrigger = 0
    private(set) var selectionOrder: [UUID] = []
    private(set) var lastSwap: SwappedSelection?
    /// 観測モードの補正を掛ける前の計算結果。
    private var baseMatrix: ComparisonMatrix = .empty {
        didSet { adjustedMatrixCache = nil }
    }
    /// 表示・並べ替え・最良地点の判定に使う行列。選択中の観測モードで指数を補正してある。
    var matrix: ComparisonMatrix {
        // キャッシュを返す場合も baseMatrix を読み、Observation に変更を追跡させる。
        let base = baseMatrix
        let mode = observationModeProvider()
        return adjustedCache(base: base, mode: mode).matrix
    }

    /// 補正済みの行列と、そこから求めた派生値。モードか元の行列が変わったときだけ作り直す。
    private func adjustedCache(base: ComparisonMatrix, mode: ObservationMode) -> AdjustedMatrixCache {
        if let cache = adjustedMatrixCache, cache.mode == mode {
            return cache
        }
        let adjusted = base.adjusted(for: mode)
        let cache = AdjustedMatrixCache(
            mode: mode,
            matrix: adjusted,
            bestLocationIDByDate: Self.bestLocationIDs(in: adjusted)
        )
        adjustedMatrixCache = cache
        return cache
    }
    private(set) var isRefreshing = false
    private(set) var lastError: String?
    /// 一部の地点だけ天気を取得できなかったときの控えめな知らせ。全滅時は `lastError` を使う。
    private(set) var partialWeatherFailureNotice: String?
    private(set) var isInitialLoad = true

    static let maxSelection = 6
    static let dayCount = 7
    /// 入れ替えを「元に戻す」で取り消せる時間。キーボードや VoiceOver でも間に合う長さにする。
    static let swapUndoDuration: Duration = .seconds(10)
    /// 開いたままのダッシュボードを自動で取り直す間隔。メインウィンドウの自動更新と揃える。
    static let automaticRefreshInterval: TimeInterval = AppController.automaticRefreshInterval

    @ObservationIgnored private let comparisonController: any ComparisonControlling
    @ObservationIgnored private let favoriteStore: any FavoriteLocationStoring
    @ObservationIgnored private var favoritesObservationTask: Task<Void, Never>?
    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    @ObservationIgnored private var swapResetTask: Task<Void, Never>?
    private struct PendingSwap {
        let id: UUID
        let swap: SwappedSelection
        let resetTask: Task<Void, Never>
    }
    @ObservationIgnored private var pendingSwaps: [PendingSwap] = []
    @ObservationIgnored private var refreshGeneration = 0
    @ObservationIgnored private var didApplyInitialSelection = false
    @ObservationIgnored private let observationModeProvider: () -> ObservationMode
    /// セル描画のたびに全セルを補正し直さないよう、モードごとの補正結果を保持する。
    private struct AdjustedMatrixCache {
        let mode: ObservationMode
        let matrix: ComparisonMatrix
        /// 列の日付ごとの最良地点。セルごとに全地点を走査し直さないよう、行列と一緒に求めておく。
        let bestLocationIDByDate: [Date: UUID]
    }
    @ObservationIgnored private var adjustedMatrixCache: AdjustedMatrixCache?
    /// 最後に計算を始めた時刻。開いたままのダッシュボードが古い日付を出し続けないよう、自動更新の判定に使う。
    @ObservationIgnored private var lastRefreshRequestDate: Date?

    /// お気に入りストアと比較コントローラを接続し、初期状態を読み込む。
    init(
        comparisonController: some ComparisonControlling,
        favoriteStore: some FavoriteLocationStoring,
        observationModeProvider: @escaping () -> ObservationMode = { .general }
    ) {
        self.observationModeProvider = observationModeProvider
        self.comparisonController = comparisonController
        self.favoriteStore = favoriteStore
        self.searchController = DashboardSearchController()
        self.comparisonController.dayCount = Self.dayCount
        reloadFavorites()
        // 選択状態の整合と再計算は、旧実装と同じく変更の次のターンで行う（receive(on: DispatchQueue.main) と同じ遅れ）。
        // 一覧そのものは転送しているため、遅れても古い配列で save することはない。
        // 購読開始時の値は reloadFavorites() で反映済みのため、二重の refresh を避けて読み飛ばす（旧 dropFirst）。
        // 開始前に変わっていた場合に取りこぼさないよう、最初の値だけは開始時点の一覧と比べる。
        let favoriteStore = self.favoriteStore
        let initialFavorites = favoriteStore.loadAll()
        let favoritesChanges = Observations { favoriteStore.loadAll() }
        favoritesObservationTask = Task { [weak self] in
            var isFirst = true
            for await favorites in favoritesChanges {
                guard let self else { return }
                defer { isFirst = false }
                if isFirst, favorites == initialFavorites { continue }
                self.applyFavorites(favorites, triggerRefresh: true)
            }
        }
    }

    deinit {
        favoritesObservationTask?.cancel()
        refreshTask?.cancel()
        swapResetTask?.cancel()
        pendingSwaps.forEach { $0.resetTask.cancel() }
    }

    var canSelectMore: Bool { selectedIDs.count < Self.maxSelection }

    /// 保存済みのお気に入りを読み直して、選択状態と整合させる。
    /// 保存済みのお気に入りを読み直して、選択状態と整合させる。
    func reloadFavorites() {
        applyFavorites(favoriteStore.loadAll(), triggerRefresh: false)
    }

    private func applyFavorites(_ favorites: [FavoriteLocation], triggerRefresh: Bool) {
        let favoriteIDs = Set(favorites.map(\.id))
        selectedIDs.formIntersection(favoriteIDs)

        if !didApplyInitialSelection, selectedIDs.isEmpty {
            selectedIDs = Set(favorites.prefix(Self.maxSelection).map(\.id))
        }

        if !didApplyInitialSelection {
            selectionOrder = favorites.filter { selectedIDs.contains($0.id) }.map(\.id)
        } else {
            selectionOrder.removeAll { !selectedIDs.contains($0) || !favoriteIDs.contains($0) }
            if selectionOrder.isEmpty, !selectedIDs.isEmpty {
                selectionOrder = favorites.filter { selectedIDs.contains($0.id) }.map(\.id)
            }
        }

        didApplyInitialSelection = true

        if selectedIDs.isEmpty {
            refreshTask?.cancel()
            refreshGeneration += 1
            baseMatrix = .empty
            lastError = nil
            partialWeatherFailureNotice = nil
            isRefreshing = false
        } else if triggerRefresh {
            _ = requestRefresh()
        }
    }

    func refresh(referenceDate: Date = Date()) async {
        let task = requestRefresh(referenceDate: referenceDate)
        await task.value
    }

    /// 前回の計算から時間が経った、または日付が変わったときに取り直す必要があるかを返す。
    func needsAutomaticRefresh(now: Date = Date()) -> Bool {
        guard !selectedIDs.isEmpty, !isRefreshing else { return false }
        guard let lastRefreshRequestDate else { return true }
        if now.timeIntervalSince(lastRefreshRequestDate) >= Self.automaticRefreshInterval { return true }
        // 夜をまたぐと列の日付と「今夜の観測ウィンドウ」が前日のまま残るため、暦日が変わったら間隔を待たない。
        return !Calendar.current.isDate(now, inSameDayAs: lastRefreshRequestDate)
    }

    /// 開いたままのウィンドウ向けの自動更新。必要なときだけ計算し直す。
    func refreshIfStale(now: Date = Date()) async {
        guard needsAutomaticRefresh(now: now) else { return }
        await refresh(referenceDate: now)
    }

    /// 検索欄へフォーカスを移す。
    func requestSearchFocus() {
        searchFocusTrigger += 1
    }

    /// 選択済み地点をトグルする。
    /// 選択済み地点をトグルする。
    func toggleSelection(_ id: UUID) {
        if selectedIDs.contains(id) {
            selectedIDs.remove(id)
            selectionOrder.removeAll { $0 == id }
            return
        }

        guard canSelectMore else { return }
        guard availableFavorites.contains(where: { $0.id == id }) else { return }
        selectedIDs.insert(id)
        selectionOrder.removeAll { $0 == id }
        selectionOrder.append(id)
    }

    func updateSearchText(_ text: String) {
        searchText = text
        searchController.search(query: text)
    }

    func clearSearch() {
        searchText = ""
        searchController.clear()
    }

    func existingFavorite(near mapItem: MKMapItem) -> FavoriteLocation? {
        existingFavorite(near: coordinate(for: mapItem))
    }

    func registerAndSelect(_ mapItem: MKMapItem) -> RegistrationOutcome {
        let details = MapItemLocationDetailsExtractor.details(from: mapItem)
        let name = Self.displayName(for: mapItem)
        return registerAndSelect(
            coordinate: coordinate(for: mapItem),
            name: name,
            timeZoneIdentifier: details.timeZoneIdentifier
        )
    }

    /// 新しいお気に入りを登録し、そのまま比較対象に含める。
    /// 新しいお気に入りを登録し、そのまま比較対象に含める。
    func registerAndSelect(
        coordinate: CLLocationCoordinate2D,
        name: String,
        timeZoneIdentifier: String?
    ) -> RegistrationOutcome {
        if let existing = existingFavorite(near: coordinate) {
            _ = selectFavorite(id: existing.id, name: existing.name, allowSwap: true)
            _ = requestRefresh()
            return .alreadyExisted(existingID: existing.id)
        }

        let favorite = FavoriteLocation(
            name: name,
            latitude: coordinate.latitude,
            longitude: coordinate.longitude,
            timeZoneIdentifier: timeZoneIdentifier ?? ApproximateTimeZoneResolver.provisionalIdentifier(for: coordinate)
        )
        let swap = selectFavorite(id: favorite.id, name: favorite.name, allowSwap: true)
        favoriteStore.save(availableFavorites + [favorite])
        return .registered(newID: favorite.id, swap: swap)
    }

    /// 検索結果の表示名。名前が無ければ住所、それも無ければ座標を使う。
    /// 「現在地」のような実態と違う名前でお気に入りへ保存しないようにする。
    static func displayName(for mapItem: MKMapItem) -> String {
        if let name = mapItem.name?.nilIfEmpty {
            return name
        }
        if let address = mapItem.address {
            if let shortAddress = address.shortAddress?.nilIfEmpty {
                return shortAddress
            }
            if let fullAddress = address.fullAddress.nilIfEmpty {
                return fullAddress
            }
        }
        let coordinate = mapItem.location.coordinate
        return DisplayFormat.coordinate(latitude: coordinate.latitude, longitude: coordinate.longitude)
    }

    func removeFavorite(_ id: UUID) {
        let updated = availableFavorites.filter { $0.id != id }
        guard updated.count != availableFavorites.count else { return }
        favoriteStore.save(updated)
    }

    /// 直近の入れ替えを取り消す。
    /// 直近の入れ替えを取り消す。
    func undoLastSwap() {
        guard let pending = pendingSwaps.popLast() else { return }
        pending.resetTask.cancel()

        let swap = pending.swap
        guard let removedFavorite = availableFavorites.first(where: { $0.id == swap.removedID }) else {
            lastSwap = pendingSwaps.last?.swap
            return
        }

        selectedIDs.remove(swap.addedID)
        selectionOrder.removeAll { $0 == swap.addedID }

        selectedIDs.insert(removedFavorite.id)
        selectionOrder.removeAll { $0 == removedFavorite.id }
        selectionOrder.insert(removedFavorite.id, at: 0)

        lastSwap = pendingSwaps.last?.swap
        _ = requestRefresh()
    }

    func sortedSelectedLocations() -> [FavoriteLocation] {
        let selectedLocations = availableFavorites.filter { selectedIDs.contains($0.id) }

        switch sortKey {
        case .score:
            // 合計点はセル探索を伴うため、比較のたびではなく地点ごとに 1 回だけ求める。
            return selectedLocations
                .map { (location: $0, score: scoreSum(for: $0)) }
                .sorted { lhs, rhs in
                    if lhs.score != rhs.score { return lhs.score > rhs.score }
                    return lhs.location.name.localizedCompare(rhs.location.name) == .orderedAscending
                }
                .map(\.location)
        case .name:
            return selectedLocations.sorted {
                $0.name.localizedCompare($1.name) == .orderedAscending
            }
        case .bestDate:
            return selectedLocations
                .map { (location: $0, date: bestScoredDate(for: $0) ?? .distantFuture) }
                .sorted { lhs, rhs in
                    if lhs.date != rhs.date { return lhs.date < rhs.date }
                    return lhs.location.name.localizedCompare(rhs.location.name) == .orderedAscending
                }
                .map(\.location)
        }
    }

    func bestLocationID(for date: Date) -> UUID? {
        // キャッシュを返す場合も baseMatrix を読み、Observation に変更を追跡させる。
        let cache = adjustedCache(base: baseMatrix, mode: observationModeProvider())
        guard let matrixDate = Self.matchingDate(for: date, in: cache.matrix) else { return nil }
        return cache.bestLocationIDByDate[matrixDate]
    }

    /// 列の日付ごとに、指数が最も高い地点を求める。同点なら地点名の順で先のものを選ぶ。
    private static func bestLocationIDs(in matrix: ComparisonMatrix) -> [Date: UUID] {
        var result: [Date: UUID] = [:]
        for date in matrix.dates {
            let scoredCells = matrix.locations.compactMap { location -> (location: FavoriteLocation, index: StarGazingIndex)? in
                let cellID = ComparisonCell.makeID(locationID: location.id, date: date)
                guard let index = matrix.cellsByID[cellID]?.index else { return nil }
                return (location: location, index: index)
            }
            // 天気を取得できなかった地点の指数は天気抜きの見込み値で、悪天候の地点より高く出やすい。
            // 天気のある地点が 1 つでもあれば、見込み値の地点を最良の候補にしない。
            let hasAnyWeather = scoredCells.contains { $0.index.hasWeatherData }
            let candidates = scoredCells.filter { !hasAnyWeather || $0.index.hasWeatherData }
            guard let highestScore = candidates.map(\.index.score).max() else { continue }
            result[date] = candidates
                .filter { $0.index.score == highestScore }
                .sorted { $0.location.name.localizedCompare($1.location.name) == .orderedAscending }
                .first?
                .location.id
        }
        return result
    }

    /// 天気を取得できず、月と光害だけで見積もった指数のセルがあるか。凡例を出すかどうかの判定に使う。
    var hasWeatherlessEstimates: Bool {
        matrix.cellsByID.values.contains { cell in
            guard let index = cell.index else { return false }
            return !index.hasWeatherData
        }
    }

    func cell(for locationID: UUID, date: Date) -> ComparisonCell? {
        let matrix = matrix
        guard let matrixDate = Self.matchingDate(for: date, in: matrix) else { return nil }
        return matrix.cellsByID[ComparisonCell.makeID(locationID: locationID, date: matrixDate)]
    }

    /// セルの読み上げに使う天気の説明。見た目で添えている夜間最低気温もここで読み上げる。
    static func weatherAccessibilityDescription(for weather: DayWeatherSummary?) -> String {
        guard let weather else { return L10n.tr("不明") }
        guard let low = weather.nightTemperatureRange?.lowerBound else { return weather.weatherLabel }
        return L10n.format("%@、夜間の最低気温 %@", weather.weatherLabel, TemperatureFormat.spoken(low))
    }

    private func scoreSum(for location: FavoriteLocation) -> Int {
        matrix.dates.reduce(0) { partialResult, date in
            partialResult + (cell(for: location.id, date: date)?.index?.score ?? 0)
        }
    }

    private func bestScoredDate(for location: FavoriteLocation) -> Date? {
        var best: (date: Date, score: Int)?

        for date in matrix.dates {
            guard let score = cell(for: location.id, date: date)?.index?.score else { continue }
            if let currentBest = best {
                if score > currentBest.score || (score == currentBest.score && date < currentBest.date) {
                    best = (date, score)
                }
            } else {
                best = (date, score)
            }
        }

        return best?.date
    }

    private static func matchingDate(for date: Date, in matrix: ComparisonMatrix) -> Date? {
        // ビューは列の日付そのものを渡すため、まず完全一致で探す（セル描画のたびに暦の比較をしない）。
        if matrix.dates.contains(date) {
            return date
        }
        // 列の日付は暦日を表すため、列を作ったタイムゾーンで同じ日かを判定する。
        return matrix.dates.first {
            ObservationTimeZone.isDate($0, inSameDayAs: date, timeZone: matrix.columnTimeZone)
        }
    }

    /// セル選択時にメインウィンドウへ渡す日付。
    /// 地点の夜の日付（その地点のタイムゾーンの 0 時）を優先し、なければ列の年月日を地点のタイムゾーンへ写す。
    func selectionDate(for locationID: UUID, columnDate: Date) -> Date {
        if let nightDate = cell(for: locationID, date: columnDate)?.nightSummary?.date {
            return nightDate
        }
        guard let location = matrix.locations.first(where: { $0.id == locationID }),
              let timeZone = TimeZone(identifier: location.timeZoneIdentifier) else {
            return columnDate
        }
        return matrix.localDay(for: columnDate, in: timeZone)
    }

    private func makeLoadingMatrix(locations: [FavoriteLocation], referenceDate: Date) -> ComparisonMatrix {
        let columnTimeZone = TimeZone.current
        // 計算結果の行列と同じ列（各地点の観測日にそろえた暦日）を使い、読み込み中に列がずれないようにする
        let dates = ComparisonController.makeDates(
            referenceDate: referenceDate,
            dayCount: Self.dayCount,
            timeZone: columnTimeZone,
            locations: locations
        )
        // 他の端末や旧版が書いた一覧に同じ ID が重なっていても落ちないよう、重複は先のものを残す。
        let cellsByID = ComparisonController.makeLoadingCells(locations: locations, dates: dates)
        return ComparisonMatrix(
            locations: locations,
            dates: dates,
            cellsByID: cellsByID,
            columnTimeZone: columnTimeZone
        )
    }

    private func selectFavorite(id: UUID, name: String, allowSwap: Bool) -> SwappedSelection? {
        if selectedIDs.contains(id) {
            selectionOrder.removeAll { $0 == id }
            selectionOrder.append(id)
            return nil
        }

        var swap: SwappedSelection?
        if allowSwap, selectedIDs.count >= Self.maxSelection, let removedFavorite = oldestSelectedFavorite() {
            selectedIDs.remove(removedFavorite.id)
            selectionOrder.removeAll { $0 == removedFavorite.id }
            let created = SwappedSelection(
                removedID: removedFavorite.id,
                removedName: removedFavorite.name,
                addedID: id,
                addedName: name
            )
            swap = created
            setLastSwap(created)
        }

        selectedIDs.insert(id)
        selectionOrder.removeAll { $0 == id }
        selectionOrder.append(id)
        return swap
    }

    private func oldestSelectedFavorite() -> FavoriteLocation? {
        if let oldestID = selectionOrder.first,
           let favorite = availableFavorites.first(where: { $0.id == oldestID }) {
            return favorite
        }
        return availableFavorites.first(where: { selectedIDs.contains($0.id) })
    }

    private func setLastSwap(_ swap: SwappedSelection) {
        // 一定時間だけ undo を許可し、期限切れ後は自動で候補を外す。
        let id = UUID()
        let resetTask = Task { [weak self] in
            try? await Task.sleep(for: Self.swapUndoDuration)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                self?.removePendingSwap(id: id)
            }
        }
        let pending = PendingSwap(id: id, swap: swap, resetTask: resetTask)
        pendingSwaps.append(pending)
        lastSwap = pendingSwaps.last?.swap
        swapResetTask = resetTask
    }

    private func removePendingSwap(id: UUID) {
        guard let index = pendingSwaps.firstIndex(where: { $0.id == id }) else { return }
        pendingSwaps[index].resetTask.cancel()
        pendingSwaps.remove(at: index)
        lastSwap = pendingSwaps.last?.swap
        if pendingSwaps.isEmpty {
            swapResetTask = nil
        }
    }

    private func requestRefresh(referenceDate: Date = Date()) -> Task<Void, Never> {
        // 連続更新では古い計算結果を捨て、最新の選択状態だけを反映する。
        refreshTask?.cancel()
        refreshGeneration += 1
        let generation = refreshGeneration
        lastRefreshRequestDate = referenceDate

        let locations = availableFavorites.filter { selectedIDs.contains($0.id) }
        if locations.isEmpty {
            baseMatrix = .empty
            lastError = nil
            partialWeatherFailureNotice = nil
            isInitialLoad = false
            isRefreshing = false
            refreshTask = nil
            return Task {}
        }

        isRefreshing = true
        if isInitialLoad {
            baseMatrix = makeLoadingMatrix(locations: locations, referenceDate: referenceDate)
        }

        let task = Task { @MainActor [weak self, locations, referenceDate] in
            guard let self else { return }
            defer {
                if generation == self.refreshGeneration {
                    self.refreshTask = nil
                    self.isRefreshing = false
                }
            }
            let computed = await self.comparisonController.computeMatrix(referenceDate: referenceDate, locations: locations)
            guard generation == self.refreshGeneration, !Task.isCancelled else { return }

            self.baseMatrix = computed
            // 計算結果が空、またはすべての地点で天気の取得に失敗したときは、再試行できるようエラーを出す。
            let didAllWeatherFail = !computed.locations.isEmpty
                && computed.locations.allSatisfy { computed.weatherFailedLocationIDs.contains($0.id) }
            self.lastError = (computed.locations.isEmpty || didAllWeatherFail)
                ? L10n.tr("ダッシュボードのデータ取得に失敗しました")
                : nil
            let didSomeWeatherFail = computed.locations.contains { computed.weatherFailedLocationIDs.contains($0.id) }
            self.partialWeatherFailureNotice = (didSomeWeatherFail && !didAllWeatherFail)
                ? L10n.tr("一部の地点の天気を取得できませんでした")
                : nil
            self.isInitialLoad = false
        }
        refreshTask = task
        return task
    }

    private func existingFavorite(near coordinate: CLLocationCoordinate2D) -> FavoriteLocation? {
        // 同期や一覧の集合演算と同じ基準（FavoriteLocation.isNear）で同一地点を判定する。
        // 基準が食い違うと、ここで別地点として登録した地点が同期時に同一扱いで片方だけ落ちる。
        availableFavorites.first {
            $0.isNear(latitude: coordinate.latitude, longitude: coordinate.longitude)
        }
    }

    private func coordinate(for mapItem: MKMapItem) -> CLLocationCoordinate2D {
        mapItem.location.coordinate
    }
}

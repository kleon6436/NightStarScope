import Foundation

/// 比較表の 1 セルに対応する、地点×日付の集計結果。
struct ComparisonCell: Identifiable {
    /// 取得状態と失敗理由を保持する。
    enum LoadState: Equatable {
        case idle
        case loading
        case loaded
        case failed(String)
    }

    let id: String
    let locationID: UUID
    let date: Date
    let nightSummary: NightSummary?
    let weather: DayWeatherSummary?
    let bortleClass: Double?
    let index: StarGazingIndex?
    let loadState: LoadState

    init(
        locationID: UUID,
        date: Date,
        nightSummary: NightSummary? = nil,
        weather: DayWeatherSummary? = nil,
        bortleClass: Double? = nil,
        index: StarGazingIndex? = nil,
        loadState: LoadState = .idle
    ) {
        self.id = ComparisonCell.makeID(locationID: locationID, date: date)
        self.locationID = locationID
        self.date = date
        self.nightSummary = nightSummary
        self.weather = weather
        self.bortleClass = bortleClass
        self.index = index
        self.loadState = loadState
    }

    /// 観測モードに合わせて星空指数を補正したセルを返す。指数や夜の情報が無いセルはそのまま返す。
    func adjusted(for mode: ObservationMode, referenceDate: Date) -> ComparisonCell {
        guard mode != .general, let index, let nightSummary else { return self }
        return ComparisonCell(
            locationID: locationID,
            date: date,
            nightSummary: nightSummary,
            weather: weather,
            bortleClass: bortleClass,
            index: index.adjusted(
                for: mode,
                nightSummary: nightSummary,
                weather: weather,
                referenceDate: referenceDate
            ),
            loadState: loadState
        )
    }

    /// 地点 ID と日付を元に安定したセル ID を生成する。
    static func makeID(locationID: UUID, date: Date) -> String {
        "\(locationID.uuidString)|\(Int(date.timeIntervalSince1970))"
    }
}

/// 観測地点と日付を二次元に並べた比較データ。
struct ComparisonMatrix {
    let locations: [FavoriteLocation]
    /// 列の日付。`columnTimeZone` の 0 時で、暦日（年月日）を表す。
    /// 各地点のセルは、その地点のタイムゾーンで同じ年月日の夜を持つ。
    let dates: [Date]
    var cellsByID: [String: ComparisonCell]
    /// 天気の取得に失敗した地点の ID。
    var weatherFailedLocationIDs: Set<UUID> = []
    /// 列の日付（暦日）を解釈するタイムゾーン。
    var columnTimeZone: TimeZone = .current

    /// 指数の計算に使った現在時刻。観測モードの補正を同じ基準時刻で行うために保持する。
    var referenceDate: Date?

    static let empty = ComparisonMatrix(locations: [], dates: [], cellsByID: [:])

    /// 全セルの星空指数を観測モードに合わせて補正した行列を返す。
    /// メイン画面の指数と同じ補正を通し、同じ地点・同じ夜の点数が画面ごとに食い違わないようにする。
    func adjusted(for mode: ObservationMode) -> ComparisonMatrix {
        guard mode != .general, let referenceDate else { return self }
        var adjusted = self
        adjusted.cellsByID = cellsByID.mapValues { $0.adjusted(for: mode, referenceDate: referenceDate) }
        return adjusted
    }

    /// 列の暦日を、指定タイムゾーンでの同じ年月日の 0 時へ写す。
    func localDay(for columnDate: Date, in timeZone: TimeZone) -> Date {
        ObservationTimeZone.preservingCalendarDay(columnDate, from: columnTimeZone, to: timeZone)
    }
}

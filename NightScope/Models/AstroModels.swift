import Foundation
import CoreLocation

// MARK: - Models

/// 1つの時刻における天文イベントの観測条件を表すモデル。
/// - Note: 各角度は度数法で保持する。
struct AstroEvent: Identifiable, Equatable {
    /// 1 夜のイベントは一定間隔のサンプルで時刻が重複しないため、時刻をそのまま識別子にする。
    var id: Date { date }
    let date: Date
    let galacticCenterAltitude: Double  // degrees above horizon
    let galacticCenterAzimuth: Double   // degrees from north, clockwise
    let sunAltitude: Double             // degrees
    let moonAltitude: Double            // degrees
    let moonPhase: Double               // 0=新月, 0.5=満月

    var isDark: Bool { sunAltitude < -18.0 }           // 天文薄明終了
    /// 根拠: 高度 < 10° では大気差・地物遮蔽により実用的な観測が困難
    var galacticCenterVisible: Bool { galacticCenterAltitude > 10.0 && isDark }
}

/// 星空マップの視野方向（サイドバーマップのオーバーレイに使用）
/// 星空マップの視野方向を表す補助モデル。
struct ViewingDirection: Equatable {
    /// 画面中心が向く方位角 (度, 0=北, 90=東)
    let azimuth: Double
    /// 水平視野角 (度)
    let fov: Double
    /// 星空マップが表示中か
    let isActive: Bool
}

// MARK: - Direction Utility

/// 方位角 (0–360°) を 16 方位名（22.5° 刻み）に変換する共通ヘルパー。
private func directionName(for azimuth: Double) -> String {
    let names = ["北","北北東","北東","東北東","東","東南東","南東","南南東","南","南南西","南西","西南西","西","西北西","北西","北北西"]
    let index = Int((azimuth + 11.25) / 22.5) % 16
    return L10n.tr(names[index])
}

/// 銀河中心が観測しやすい時間帯を表すウィンドウ。
struct ViewingWindow {
    let start: Date
    let end: Date
    let peakTime: Date
    let peakAltitude: Double
    let peakAzimuth: Double
    var duration: TimeInterval { end.timeIntervalSince(start) }

    var peakDirectionName: String { directionName(for: peakAzimuth) }

    func accessibilityDescription(timeZone: TimeZone = .current) -> String {
        let timeRange = L10n.format("%@から%@", start.nightTimeString(timeZone: timeZone), end.nightTimeString(timeZone: timeZone))
        let altitude = L10n.format("最大高度%.0f度", peakAltitude)
        let peak = L10n.format("見頃 %@", peakTime.nightTimeString(timeZone: timeZone))
        let direction = L10n.format("方角%@", peakDirectionName)
        return L10n.format("観測窓: %@、%@、%@、%@", timeRange, altitude, peak, direction)
    }
}

/// 1夜分の天文条件と観測可能時間をまとめた集計モデル。
struct NightSummary {
    private typealias WeatherByHour = [Date: HourlyWeather]

    let date: Date
    let location: CLLocationCoordinate2D
    let events: [AstroEvent]
    let viewingWindows: [ViewingWindow]
    let moonPhaseAtMidnight: Double
    /// 日付計算に使う IANA タイムゾーン識別子。
    let timeZoneIdentifier: String

    // 以下は天気に依存しない派生値。表示や星空指数の計算で何度も参照されるため生成時に 1 回だけ求める。

    /// `timeZoneIdentifier` が無効な場合は現在のタイムゾーンに退避する。
    let timeZone: TimeZone
    let totalDarkHours: Double
    /// 天文薄明中に月が地平線上（高度 > 0°）にある時間の割合 (0.0–1.0)
    /// 根拠: 月が地平線以下の時間帯は照明影響を受けないため、スコア計算で減点不要
    let moonAboveHorizonFractionDuringDark: Double
    /// 暗い時間の開始（夜全体を時刻順に見た最初の isDark イベント）。
    /// 根拠: 高緯度の夏など天文薄明が深夜0時以降に始まる夜もあるため、時刻（12時）で区切らない。
    let eveningDarkStart: Date?
    /// 暗い時間の終了（夜全体を時刻順に見た最後の isDark イベントの次の区間）。
    let morningDarkEnd: Date?
    /// isDark なイベントを含む正時の集合。
    let darkHourStarts: Set<Date>
    /// 天気データの網羅性を判定する基準の時間帯（正時の集合）。
    /// 暗時間があればその時間帯、暗時間がない夜（白夜等）は天気の夜間区間
    /// （WeatherKitService.weatherNightInterval）と同じく市民薄明終了後（太陽高度 < -6°）の正時、
    /// それも 1 つもない夜は太陽が地平線下（< 0°）の正時を基準にする。
    /// 根拠: 白夜では暗時間が空集合になり、天気が揃っていても「一部のみ」と誤判定されるため。
    ///       また -6° まで沈まない夜の天気は地平線下の区間で束ねられるため、同じ基準で判定しないと
    ///       天気があっても「データなし」になる。
    private let weatherCoverageHourStarts: Set<Date>
    private let hasDarkEvents: Bool

    init(
        date: Date,
        location: CLLocationCoordinate2D,
        events: [AstroEvent],
        viewingWindows: [ViewingWindow],
        moonPhaseAtMidnight: Double,
        timeZoneIdentifier: String = TimeZone.current.identifier
    ) {
        self.date = date
        self.location = location
        self.events = events
        self.viewingWindows = viewingWindows
        self.moonPhaseAtMidnight = moonPhaseAtMidnight
        self.timeZoneIdentifier = timeZoneIdentifier

        let timeZone = TimeZone(identifier: timeZoneIdentifier) ?? .current
        self.timeZone = timeZone
        let calendar = ObservationTimeZone.gregorianCalendar(timeZone: timeZone)
        let darkEvents = events.filter { $0.isDark }
        self.hasDarkEvents = !darkEvents.isEmpty
        self.totalDarkHours = Double(darkEvents.count) * 15.0 / 60.0
        if darkEvents.isEmpty {
            self.moonAboveHorizonFractionDuringDark = 0
        } else {
            let visibleCount = darkEvents.filter { $0.moonAltitude > 0 }.count
            self.moonAboveHorizonFractionDuringDark = Double(visibleCount) / Double(darkEvents.count)
        }
        self.eveningDarkStart = darkEvents.min { $0.date < $1.date }?.date
        self.morningDarkEnd = darkEvents.max { $0.date < $1.date }.map {
            $0.date.addingTimeInterval(MilkyWayCalculator.Constants.sampleIntervalSeconds)
        }
        let darkHourStarts = Set(darkEvents.compactMap { event in
            calendar.dateInterval(of: .hour, for: event.date)?.start
        })
        self.darkHourStarts = darkHourStarts
        self.weatherCoverageHourStarts = Self.makeWeatherCoverageHourStarts(
            events: events,
            darkHourStarts: darkHourStarts,
            calendar: calendar
        )
    }

    private var bestWindow: ViewingWindow? {
        viewingWindows.max(by: { $0.peakAltitude < $1.peakAltitude })
    }
    var bestViewingWindow: ViewingWindow? { bestWindow }
    var bestViewingTime: Date?  { bestWindow?.peakTime }
    var maxAltitude: Double?    { bestWindow?.peakAltitude }
    var bestDirection: String?  { bestWindow?.peakDirectionName }
    var totalViewingHours: Double {
        viewingWindows.reduce(0) { $0 + $1.duration } / 3600
    }

    var moonPhaseName: String { MoonPhase.name(phase: moonPhaseAtMidnight) }

    /// 南半球では月の欠ける向きが逆に見えるため、観測地の半球に合わせる。
    var moonPhaseIcon: String {
        MoonPhase.icon(phase: moonPhaseAtMidnight, isSouthernHemisphere: location.latitude < 0)
    }

    var moonIllumination: Double { MoonPhase.illumination(phase: moonPhaseAtMidnight) }

    /// 天気を考慮した最長連続観測可能ウィンドウ（暗闇 + 晴れ間）
    /// - Parameter nighttimeHours: DayWeatherSummary.nighttimeHours
    /// - Returns: (start, end) または nil（観測可能な時間帯なし）
    func weatherAwareObservableWindow(
        nighttimeHours: [HourlyWeather],
        referenceDate: Date = Date()
    ) -> (start: Date, end: Date)? {
        let clearDarkEvents = weatherFilteredDarkEvents(
            nighttimeHours: nighttimeHours,
            referenceDate: referenceDate,
            includeMoonFilter: true
        )
        guard let clearDarkEvents, !clearDarkEvents.isEmpty else { return nil }
        return longestMergedWindow(
            from: clearDarkEvents.map(\.date),
            mergeGap: MilkyWayCalculator.Constants.windowMergeGapSeconds
        )
    }

    /// 天気を考慮した観測可能時間帯の範囲文字列（例: "22:00 〜 04:15"）
    /// - Returns:
    ///   - nil    : 天気データなし（呼び出し元で天文学的時間にフォールバック）
    ///   - ""     : 天候不良で観測不可
    ///   - "月明かりが強い": 天気は良好だが月が明るすぎる
    ///   - その他 : 観測可能な時間帯文字列
    func weatherAwareRangeText(
        nighttimeHours: [HourlyWeather],
        referenceDate: Date = Date()
    ) -> String? {
        // 暗時間がない夜（白夜等）は観測可能時間帯を評価できないため、天文学的時間の表示に任せる
        guard hasDarkEvents,
              hasUsableWeatherData(nighttimeHours: nighttimeHours, referenceDate: referenceDate) else { return nil }
        if let w = weatherAwareObservableWindow(nighttimeHours: nighttimeHours, referenceDate: referenceDate) {
            return DateFormatters.nightTimeRangeString(from: w.start, to: w.end, timeZone: timeZone)
        }
        // 観測可能ウィンドウなし — 月フィルタなしで再チェックし原因を判定
        let weatherOnlyClearEvents = weatherFilteredDarkEvents(
            nighttimeHours: nighttimeHours,
            referenceDate: referenceDate,
            includeMoonFilter: false
        )
        let hasWeatherClearDarkHour = weatherOnlyClearEvents.map { !$0.isEmpty } ?? false
        return hasWeatherClearDarkHour ? L10n.tr("月明かりが強い") : ""
    }

    /// 天気フィルタを適用した暗いイベントを返す（共通ヘルパー）
    /// - Returns: nil = 天気データ不十分, [] = 条件を満たすイベントなし
    private func weatherFilteredDarkEvents(
        nighttimeHours: [HourlyWeather],
        referenceDate: Date,
        includeMoonFilter: Bool
    ) -> [AstroEvent]? {
        guard let context = usableWeatherContext(
            nighttimeHours: nighttimeHours,
            referenceDate: referenceDate
        ) else {
            return nil
        }
        let calendar = ObservationTimeZone.gregorianCalendar(timeZone: timeZone)
        let weatherByHour = makeWeatherByHour(nighttimeHours: context.weather.nighttimeHours, calendar: calendar)
        let coveredEvents = coveredDarkEvents(nighttimeHours: context.weather.nighttimeHours, calendar: calendar)
        return filteredDarkEvents(
            events: coveredEvents,
            weatherByHour: weatherByHour,
            calendar: calendar,
            includeMoonFilter: includeMoonFilter
        )
    }

    func hasReliableWeatherData(nighttimeHours: [HourlyWeather]) -> Bool {
        let coverage = darkWeatherCoverage(nighttimeHours: nighttimeHours)
        return coverage.hasFullCoverage && !coverage.hours.isEmpty
    }

    func hasUsableWeatherData(
        nighttimeHours: [HourlyWeather],
        referenceDate: Date = Date()
    ) -> Bool {
        usableWeatherContext(nighttimeHours: nighttimeHours, referenceDate: referenceDate) != nil
    }

    func usableWeatherContext(
        nighttimeHours: [HourlyWeather],
        referenceDate: Date = Date()
    ) -> (summary: NightSummary, weather: DayWeatherSummary, isPartial: Bool)? {
        let coverage = darkWeatherCoverage(nighttimeHours: nighttimeHours)
        guard !coverage.hours.isEmpty else { return nil }

        if coverage.hasFullCoverage {
            return (
                self,
                DayWeatherSummary(date: date, nighttimeHours: coverage.hours),
                false
            )
        }

        guard isTonight(referenceDate: referenceDate),
              let partialSummary = clippedToCoveredDarkHours(coverage.hours) else {
            return nil
        }

        return (
            partialSummary,
            DayWeatherSummary(date: date, nighttimeHours: coverage.hours),
            true
        )
    }

    /// この夜が `referenceDate` 時点の「今夜」かを返す。深夜〜明け方は進行中の前夜も今夜とみなす。
    private func isTonight(referenceDate: Date) -> Bool {
        if ObservationTimeZone.isDateInToday(date, timeZone: timeZone, referenceDate: referenceDate) {
            return true
        }
        guard let nextDay = ObservationTimeZone.date(byAdding: .day, value: 1, to: date, timeZone: timeZone),
              ObservationTimeZone.isDate(nextDay, inSameDayAs: referenceDate, timeZone: timeZone),
              let lastNightEvent = events.last(where: {
                  $0.sunAltitude < MilkyWayCalculator.standardSunsetAltitude
              }) else {
            return false
        }
        // アプリ全体の「今日」と同じく日の出で切り替える
        let nightEnd = lastNightEvent.date.addingTimeInterval(MilkyWayCalculator.Constants.sampleIntervalSeconds)
        return referenceDate < nightEnd
    }

    private func makeWeatherByHour(nighttimeHours: [HourlyWeather], calendar: Calendar) -> WeatherByHour {
        Dictionary(
            nighttimeHours.compactMap { weather in
                guard let hourStart = calendar.dateInterval(of: .hour, for: weather.date)?.start else {
                    return nil
                }
                return (hourStart, weather)
            },
            // 同一時刻が重複しても trap させず、先頭のエントリを採用する
            uniquingKeysWith: { first, _ in first }
        )
    }

    private func darkWeatherCoverage(nighttimeHours: [HourlyWeather]) -> (hours: [HourlyWeather], hasFullCoverage: Bool) {
        let expectedHourStarts = weatherCoverageHourStarts
        guard !expectedHourStarts.isEmpty else {
            return ([], false)
        }

        let calendar = ObservationTimeZone.gregorianCalendar(timeZone: timeZone)
        // 正時の算出は天気 1 件につき 1 回に抑える。
        var matchedHours: [HourlyWeather] = []
        var matchedHourStarts = Set<Date>()
        for weather in nighttimeHours {
            guard let hourStart = calendar.dateInterval(of: .hour, for: weather.date)?.start,
                  expectedHourStarts.contains(hourStart) else {
                continue
            }
            matchedHours.append(weather)
            matchedHourStarts.insert(hourStart)
        }

        return (
            matchedHours.sorted { $0.date < $1.date },
            matchedHourStarts == expectedHourStarts
        )
    }

    private static func makeWeatherCoverageHourStarts(
        events: [AstroEvent],
        darkHourStarts: Set<Date>,
        calendar: Calendar
    ) -> Set<Date> {
        guard darkHourStarts.isEmpty else { return darkHourStarts }
        let civilHours = onTheHourStarts(
            events: events,
            sunAltitudeBelow: MilkyWayCalculator.civilTwilightSunAltitude,
            calendar: calendar
        )
        guard civilHours.isEmpty else { return civilHours }
        return onTheHourStarts(
            events: events,
            sunAltitudeBelow: MilkyWayCalculator.horizonSunAltitude,
            calendar: calendar
        )
    }

    /// 太陽高度が `threshold` 未満となる正時のイベント時刻の集合。
    private static func onTheHourStarts(
        events: [AstroEvent],
        sunAltitudeBelow threshold: Double,
        calendar: Calendar
    ) -> Set<Date> {
        Set(events.compactMap { event in
            guard event.sunAltitude < threshold,
                  let hourStart = calendar.dateInterval(of: .hour, for: event.date)?.start,
                  hourStart == event.date else {
                return nil
            }
            return hourStart
        })
    }

    private func coveredDarkEvents(nighttimeHours: [HourlyWeather], calendar: Calendar) -> [AstroEvent] {
        let coveredHourStarts = Set(nighttimeHours.compactMap { weather in
            calendar.dateInterval(of: .hour, for: weather.date)?.start
        })
        return events.filter { event in
            guard event.isDark,
                  let hourStart = calendar.dateInterval(of: .hour, for: event.date)?.start else {
                return false
            }
            return coveredHourStarts.contains(hourStart)
        }
    }

    private func clippedToCoveredDarkHours(_ nighttimeHours: [HourlyWeather]) -> NightSummary? {
        let calendar = ObservationTimeZone.gregorianCalendar(timeZone: timeZone)
        let coveredEvents = coveredDarkEvents(nighttimeHours: nighttimeHours, calendar: calendar)
        guard !coveredEvents.isEmpty else { return nil }

        return NightSummary(
            date: date,
            location: location,
            events: coveredEvents,
            viewingWindows: MilkyWayCalculator.findViewingWindows(events: coveredEvents),
            moonPhaseAtMidnight: moonPhaseAtMidnight,
            timeZoneIdentifier: timeZoneIdentifier
        )
    }

    private func filteredDarkEvents(
        events: [AstroEvent],
        weatherByHour: WeatherByHour,
        calendar: Calendar,
        includeMoonFilter: Bool
    ) -> [AstroEvent] {
        events.filter { event in
            guard passesWeatherFilter(event: event, weatherByHour: weatherByHour, calendar: calendar) else {
                return false
            }
            if includeMoonFilter {
                return passesMoonFilter(event: event)
            }
            return true
        }
    }

    private func passesWeatherFilter(event: AstroEvent, weatherByHour: WeatherByHour, calendar: Calendar) -> Bool {
        guard let hourStart = calendar.dateInterval(of: .hour, for: event.date)?.start else {
            return true
        }
        guard let weather = weatherByHour[hourStart] else {
            return true
        }
        // 根拠: 75% 未満が星空指数の雲量スコアで 0点 超（≥75% = 完全不可）の境界
        //       星空指数は夜間全体の平均を使うが、ここは1時間ごとのチェックのため
        //       より緩い 75% を適用して一貫性を保つ
        return weather.cloudCoverPercent < 75
        && weather.precipitationMM < 0.1
        && weather.weatherCode < 45
    }

    private func passesMoonFilter(event: AstroEvent) -> Bool {
        // ── 月フィルタ（星空指数と同一基準） ──
        // illumination = (1 - cos(phase × 2π)) / 2
        // 根拠: Krisciunas & Schaefer (1991): illumination ≥ 0.30（上弦付近）で
        //       空輝度が自然夜空の30〜50倍に達し観測不可
        let illumination = (1.0 - cos(event.moonPhase * 2.0 * .pi)) / 2.0
        return !(event.moonAltitude > 0 && illumination >= 0.30)
    }

    private func longestMergedWindow(
        from dates: [Date],
        mergeGap: TimeInterval
    ) -> (start: Date, end: Date)? {
        let sorted = dates.sorted()
        guard let first = sorted.first else { return nil }

        var bestStart = first
        var bestEnd = first
        var currentStart = first
        var currentEnd = first

        for index in 1..<sorted.count {
            let previous = sorted[index - 1]
            let current = sorted[index]

            if current.timeIntervalSince(previous) <= mergeGap {
                currentEnd = current
                continue
            }

            if currentEnd.timeIntervalSince(currentStart) > bestEnd.timeIntervalSince(bestStart) {
                bestStart = currentStart
                bestEnd = currentEnd
            }
            currentStart = current
            currentEnd = current
        }

        if currentEnd.timeIntervalSince(currentStart) > bestEnd.timeIntervalSince(bestStart) {
            bestStart = currentStart
            bestEnd = currentEnd
        }

        return (start: bestStart, end: bestEnd.addingTimeInterval(MilkyWayCalculator.Constants.sampleIntervalSeconds))
    }

    /// 暗い観測時間帯の範囲文字列（例: "21:00 〜 03:30"）
    var darkRangeText: String {
        // 開始と終了は同じ暗夜イベント列から求めるため、片方だけが取れることはない。
        guard let eStart = eveningDarkStart, let mEnd = morningDarkEnd else { return "" }
        return DateFormatters.nightTimeRangeString(from: eStart, to: mEnd, timeZone: timeZone)
    }

    /// スケルトン表示用のプレースホルダー
    static var placeholder: NightSummary {
        NightSummary(
            date: Date(),
            location: CLLocationCoordinate2D(latitude: 35.6762, longitude: 139.6503),
            events: [],
            viewingWindows: [],
            moonPhaseAtMidnight: 0.0
        )
    }
}

// MARK: - Altitude Sample

/// 夜間高度チャート用の 1 サンプル。
struct AltitudeSample {
    let time: Date
    let altitude: Double
}

// MARK: - Planet Night Summary

/// 1夜分の惑星可視情報。
struct PlanetNightSummary: Identifiable {
    /// 惑星名（L10n キーとして使用）
    let name: String
    /// 地平線通過（負→正）時刻。夜間 (18:00–06:00) 内に通過しなければ nil
    let riseTime: Date?
    /// 南中（最大高度）時刻。空が暗い時間帯（太陽高度 < -6°）があればその中で評価する
    let transitTime: Date?
    /// 地平線通過（正→負、transit より後の最後）時刻。夜間内に通過しなければ nil
    let setTime: Date?
    /// 夜間内の最大高度 (度)。空が暗い時間帯（太陽高度 < -6°）があればその中で評価する
    let peakAltitude: Double
    /// 南中時（南中なければ最大高度時）の等級
    let magnitude: Double
    /// 出時の方位角 (0–360°)。夜間に出ない場合は nil
    let riseAzimuth: Double?
    /// 南中（最大高度）時の方位角 (0–360°)。高度サンプルが得られない場合は nil
    let transitAzimuth: Double?
    /// 没時の方位角 (0–360°)。夜間に没しない場合は nil
    let setAzimuth: Double?
    /// 18:00–06:00 の高度サンプル列（グラフ用）
    let altitudeSamples: [AltitudeSample]
    /// 夜間に太陽高度が -6° 未満（市民薄明終了後）のサンプルが存在するか。
    /// false の場合（白夜など）、空が明るく惑星は観測可能とみなさない。
    let hasDarkSkySamples: Bool

    init(
        name: String,
        riseTime: Date?,
        transitTime: Date?,
        setTime: Date?,
        peakAltitude: Double,
        magnitude: Double,
        riseAzimuth: Double?          = nil,
        transitAzimuth: Double?       = nil,
        setAzimuth: Double?           = nil,
        altitudeSamples: [AltitudeSample] = [],
        hasDarkSkySamples: Bool = true
    ) {
        self.name            = name
        self.riseTime        = riseTime
        self.transitTime     = transitTime
        self.setTime         = setTime
        self.peakAltitude    = peakAltitude
        self.magnitude       = magnitude
        self.riseAzimuth     = riseAzimuth
        self.transitAzimuth  = transitAzimuth
        self.setAzimuth      = setAzimuth
        self.altitudeSamples = altitudeSamples
        self.hasDarkSkySamples = hasDarkSkySamples
    }

    var id: String { name }
    var localizedName: String { L10n.tr(name) }
    /// 実用的な観測可能判定: 空が暗い時間帯（太陽高度 < -6°）に 10° 超の高度に達する
    var isVisibleTonight: Bool { hasDarkSkySamples && peakAltitude > 10.0 }

    /// 南中方位の 16 方位名。高度サンプルが得られない場合は nil
    var transitDirectionName: String? { transitAzimuth.map { directionName(for: $0) } }
    /// 出方位の 16 方位名。夜間に出ない場合は nil
    var riseDirectionName: String? { riseAzimuth.map { directionName(for: $0) } }
    /// 没方位の 16 方位名。夜間に没しない場合は nil
    var setDirectionName: String? { setAzimuth.map { directionName(for: $0) } }

    /// 方位角を整数の度へ四捨五入する。359.7° は 0° と表示する（切り捨てると「359°」になる）。
    static func roundedAzimuthDegrees(_ azimuth: Double) -> Int {
        let rounded = Int(azimuth.rounded()) % 360
        return rounded < 0 ? rounded + 360 : rounded
    }

    /// 出方位の表示用文字列。夜間に出ない場合は `"—"` を返す。
    func riseAzimuthLabel() -> String {
        guard let az = riseAzimuth, let dir = riseDirectionName else { return Placeholder.dash }
        return L10n.format("%d° %@", Self.roundedAzimuthDegrees(az), dir)
    }

    /// 南中方位の表示用文字列。サンプルがない場合は `"—"` を返す。
    func transitAzimuthLabel() -> String {
        guard let az = transitAzimuth, let dir = transitDirectionName else { return Placeholder.dash }
        return L10n.format("%d° %@", Self.roundedAzimuthDegrees(az), dir)
    }

    /// 没方位の表示用文字列。夜間に没しない場合は `"—"` を返す。
    func setAzimuthLabel() -> String {
        guard let az = setAzimuth, let dir = setDirectionName else { return Placeholder.dash }
        return L10n.format("%d° %@", Self.roundedAzimuthDegrees(az), dir)
    }

    var observationDifficulty: ObservationDifficulty {
        guard isVisibleTonight else { return .telescope }
        if magnitude <= 0.5 && peakAltitude >= 25 { return .nakedEye }
        if magnitude <= 2.0 && peakAltitude >= 15 { return .nakedEye }
        if magnitude <= 4.0 && peakAltitude >= 10 { return .binoculars }
        return .telescope
    }
}

enum ObservationDifficulty: Sendable, Equatable {
    case nakedEye
    case binoculars
    case telescope

    var systemImage: String {
        switch self {
        case .nakedEye: return "eye.fill"
        case .binoculars: return "binoculars.fill"
        case .telescope: return "viewfinder"
        }
    }

    var localizedLabel: String {
        switch self {
        case .nakedEye: return L10n.tr("肉眼")
        case .binoculars: return L10n.tr("双眼鏡")
        case .telescope: return L10n.tr("望遠鏡")
        }
    }
}

// MARK: - Planet Position

/// 太陽系天体の見かけの位置と光度を表すモデル。
struct PlanetPosition: Identifiable {
    let name: String
    let altitude: Double          // degrees (-90〜90)
    let azimuth: Double           // degrees (0=北, 90=東)
    let magnitude: Double         // apparent magnitude
    let geocentricDistAU: Double  // geocentric distance in AU
    var id: String { name }

    var localizedName: String {
        L10n.tr(name)
    }
}

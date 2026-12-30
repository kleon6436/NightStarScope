import Foundation

// MARK: - Night Verdict

/// 「今夜は星を見に行くべきか」を見出しと理由の 2 点で伝える表示モデル。
/// - Note: 純粋な値型。入力が同じなら常に同じ文字列を返す（I/O も現在時刻依存もなし）。
struct NightVerdictPresentation {
    /// 段階に応じた見出し。指数が未計算の場合は「計算中」。
    let headline: String
    /// 見出しを補足する一文。最大 2 節を「。」で連結する。
    let reason: String

    init(
        index: StarGazingIndex?,
        summary: NightSummary,
        weather: DayWeatherSummary?,
        hasReliableWeather: Bool,
        isTonight: Bool = true
    ) {
        let tier = index?.tier
        self.headline = Self.makeHeadline(tier: tier, isTonight: isTonight)
        self.reason = Self.makeReason(
            tier: tier,
            summary: summary,
            weather: weather,
            hasReliableWeather: hasReliableWeather
        )
    }

    // MARK: - Headline

    /// - Parameter isTonight: 選択中の夜が「今夜」か。予報から別の夜を選んだ場合は「今夜」を使わない。
    private static func makeHeadline(tier: StarGazingIndex.Tier?, isTonight: Bool) -> String {
        guard let tier else { return L10n.tr("計算中") }
        switch tier {
        case .excellent: return L10n.tr("絶好の星空日和")
        case .good:      return L10n.tr(isTonight ? "今夜は星見向き" : "この夜は星見向き")
        case .fair:      return L10n.tr("条件はまずまず")
        case .poor:      return L10n.tr(isTonight ? "今夜はやや不向き" : "この夜はやや不向き")
        case .bad:       return L10n.tr(isTonight ? "今夜は星見に不向き" : "この夜は星見に不向き")
        }
    }

    // MARK: - Reason

    /// 優先度順（暗い時間なし → 天気 → 月 → 結露）に節を集め、先頭 2 節だけを採用する。
    /// 根拠: 3 節以上は読み飛ばされるため、判断に効く情報だけを残す。
    private static func makeReason(
        tier: StarGazingIndex.Tier?,
        summary: NightSummary,
        weather: DayWeatherSummary?,
        hasReliableWeather: Bool
    ) -> String {
        var clauses: [String] = []

        // 暗い時間が無い夜は指数が 0 になる。快晴でも不向きと出る理由を最初に伝える。
        if summary.totalDarkHours <= 0 {
            clauses.append(L10n.tr("暗い時間なし"))
        }

        if hasReliableWeather, let weather {
            clauses.append(weatherClause(weather))
        } else {
            clauses.append(L10n.tr("天気データなし"))
        }

        if let moonClause = moonClause(summary: summary, tier: tier) {
            clauses.append(moonClause)
        }

        // 結露リスクは天気データ由来のため、信頼できる予報がある場合のみ言及する。
        if hasReliableWeather, weather?.dewRiskLevel == .high {
            clauses.append(L10n.tr("結露リスク高"))
        }

        return clauses.prefix(2).joined(separator: L10n.tr("reason.separator"))
    }

    private static func weatherClause(_ weather: DayWeatherSummary) -> String {
        let cloud = L10n.percent(weather.avgCloudCover)
        if weather.maxPrecipitation > 0 {
            return L10n.format("%@で雲量%@", weather.weatherLabel, cloud)
        }
        return L10n.format("%@・雲量%@", weather.weatherLabel, cloud)
    }

    /// 月に触れる価値があるのは「明るすぎる」か「条件が良い夜に月がほぼない」ときだけ。
    private static func moonClause(summary: NightSummary, tier: StarGazingIndex.Tier?) -> String? {
        let illumination = summary.moonIllumination
        if illumination >= MoonPhase.brightIlluminationThreshold {
            return L10n.tr("明るい月明かりあり")
        }
        let isFavorableTier = tier == .excellent || tier == .good
        if illumination < MoonPhase.darkIlluminationThreshold, isFavorableTier {
            return L10n.tr("月明かりはほぼなし")
        }
        return nil
    }
}

// MARK: - Night Timeline

/// その夜の日没〜日の出を 0.0〜1.0 の比率に写像する、夜間タイムライン描画用モデル。
/// - Note: 比率はすべて軸の左端を 0.0、右端を 1.0 とする。
struct NightTimelineModel {
    /// 軸の左端。日没を含む正時（日没が取れない夜は summary.date の 18:00）。
    let axisStart: Date
    /// 軸の右端。日の出を含む次の正時（日の出が取れない夜は翌日の 06:00）。
    let axisEnd: Date

    /// 時計の切りのよい時刻に置く目盛り（18:00〜06:00 の夜なら 18:00 / 21:00 / 00:00 / 03:00 / 06:00）。
    /// 夜の長さに応じて 1〜6 時間刻みになる。描画中に何度も参照されるため生成時に 1 回だけ組み立てる。
    let tickLabels: [(fraction: Double, text: String)]

    /// 軸内に収まる時間別天気サンプル（時刻順）。
    /// 凡例・読み上げ・描画から何度も参照されるため生成時に 1 回だけ絞り込む。
    let cloudSamples: [(fraction: Double, cloudCoverPercent: Double, precipitationMM: Double)]

    private let summary: NightSummary
    private let timeZone: TimeZone

    /// - Parameters:
    ///   - axisStartHour: 軸の左端の時刻（時）。nil ならその夜の日没から決める。
    ///   - axisEndHour: 軸の右端の時刻（時）。nil ならその夜の日の出から決める。
    init(
        summary: NightSummary,
        nighttimeHours: [HourlyWeather],
        axisStartHour: Int? = nil,
        axisEndHour: Int? = nil
    ) {
        self.summary = summary
        let timeZone = summary.timeZone
        self.timeZone = timeZone

        let calendar = ObservationTimeZone.gregorianCalendar(timeZone: timeZone)
        let axis = Self.fixedAxis(
            startHour: axisStartHour,
            endHour: axisEndHour,
            date: summary.date,
            calendar: calendar
        ) ?? Self.nightAxis(events: summary.events, calendar: calendar)
            ?? Self.fallbackAxis(date: summary.date, calendar: calendar)
        self.axisStart = axis.start
        self.axisEnd = axis.end
        self.tickLabels = Self.makeTickLabels(
            axisStart: axis.start,
            axisEnd: axis.end,
            calendar: calendar,
            timeZone: timeZone
        )
        let totalSeconds = axis.end.timeIntervalSince(axis.start)
        self.cloudSamples = nighttimeHours
            .filter { $0.date >= axis.start && $0.date <= axis.end }
            .sorted { $0.date < $1.date }
            .map { hour in
                let fraction = totalSeconds > 0
                    ? min(max(hour.date.timeIntervalSince(axis.start) / totalSeconds, 0), 1)
                    : 0
                return (fraction, hour.cloudCoverPercent, hour.precipitationMM)
            }
    }

    // MARK: - Axis

    /// 時刻を明示された場合の軸。どちらかが nil なら nil。
    private static func fixedAxis(
        startHour: Int?,
        endHour: Int?,
        date: Date,
        calendar: Calendar
    ) -> (start: Date, end: Date)? {
        guard let startHour, let endHour else { return nil }
        let dayStart = calendar.startOfDay(for: date)
        // 壁時計の時刻で指す。DST の切り替え日に `.hour` 加算だと 1 時間ずれる。
        let start = calendar.date(bySettingHour: startHour, minute: 0, second: 0, of: dayStart) ?? dayStart
        // 終端の時刻が開始以下なら翌日に回り込む（18:00 → 翌 06:00）。
        let endDayOffset = endHour <= startHour ? 1 : 0
        let endDayStart = calendar.date(byAdding: .day, value: endDayOffset, to: dayStart) ?? dayStart
        let end = calendar.date(bySettingHour: endHour, minute: 0, second: 0, of: endDayStart) ?? start
        return (start, end)
    }

    /// 太陽が地平線下にある区間（日没〜日の出）を、外側の正時へ広げた軸。
    /// 根拠: 18:00〜06:00 固定だと、高緯度の冬は帯の全面が暗夜になって薄明が見えず、
    ///       夏は帯のほとんどが明るい時間になる。06:00 以降の天の川ウィンドウも切れる。
    /// 太陽が沈まない夜は nil。
    private static func nightAxis(events: [AstroEvent], calendar: Calendar) -> (start: Date, end: Date)? {
        let nightEvents = events.filter { $0.sunAltitude < MilkyWayCalculator.standardSunsetAltitude }
        guard let first = nightEvents.map(\.date).min(), let last = nightEvents.map(\.date).max() else {
            return nil
        }
        let nightEnd = last.addingTimeInterval(MilkyWayCalculator.Constants.sampleIntervalSeconds)
        guard let start = calendar.dateInterval(of: .hour, for: first)?.start,
              let endHour = calendar.dateInterval(of: .hour, for: nightEnd) else { return nil }
        // ちょうど正時に終わる夜は、その正時を右端にする。
        let end = endHour.start == nightEnd ? nightEnd : endHour.end
        guard end > start else { return nil }
        return (start, end)
    }

    private static func fallbackAxis(date: Date, calendar: Calendar) -> (start: Date, end: Date) {
        fixedAxis(
            startHour: Constants.fallbackStartHour,
            endHour: Constants.fallbackEndHour,
            date: date,
            calendar: calendar
        ) ?? (date, date)
    }

    var totalSeconds: TimeInterval { axisEnd.timeIntervalSince(axisStart) }

    /// 日時を軸上の比率へ変換する。軸の外側は 0.0 / 1.0 に丸める。
    func fraction(of date: Date) -> Double {
        guard totalSeconds > 0 else { return 0 }
        return min(max(date.timeIntervalSince(axisStart) / totalSeconds, 0), 1)
    }

    /// 天文薄明が終わっている区間。夕方側・早朝側のどちらかが欠けている場合は nil。
    var darkSegment: (startFraction: Double, endFraction: Double)? {
        guard let start = summary.eveningDarkStart,
              let end = summary.morningDarkEnd else { return nil }
        let startFraction = fraction(of: start)
        let endFraction = fraction(of: end)
        guard startFraction < endFraction else { return nil }
        return (startFraction, endFraction)
    }

    /// 暗夜区間の外側（薄明帯）。暗夜が取れない夜は軸全体を薄明として返す。
    var twilightSegments: [(start: Double, end: Double)] {
        guard let dark = darkSegment else { return [(0, 1)] }
        var segments: [(start: Double, end: Double)] = []
        if dark.startFraction > 0 { segments.append((0, dark.startFraction)) }
        if dark.endFraction < 1 { segments.append((dark.endFraction, 1)) }
        return segments
    }

    /// 銀河中心の最適観測ウィンドウ。
    var milkyWaySegment: (start: Double, end: Double, peak: Double)? {
        guard let window = summary.bestViewingWindow else { return nil }
        return (
            fraction(of: window.start),
            fraction(of: window.end),
            fraction(of: window.peakTime)
        )
    }

    /// 降水が見込まれる時間帯があるか。帯では雲の色が降水色に変わるため、凡例と読み上げで知らせる。
    var hasPrecipitation: Bool {
        cloudSamples.contains { $0.precipitationMM > 0 }
    }

    /// 現在時刻が軸の内側にあれば、その位置の比率を返す。別の夜や日中は nil。
    func currentTimeFraction(at now: Date) -> Double? {
        guard totalSeconds > 0, now >= axisStart, now <= axisEnd else { return nil }
        return fraction(of: now)
    }

    /// 雲ストリップの塗り区間。各サンプルはその時刻の前後 30 分だけを覆う。
    /// 根拠: 予報の無い時間帯まで最初・最後の値で塗ると、値があるように見えてしまう。
    ///       今夜の途中から開いた場合や予報期間の端では、覆えない時間帯を空けておく。
    var cloudSegments: [(start: Double, end: Double, cloudCoverPercent: Double, precipitationMM: Double)] {
        guard totalSeconds > 0 else { return [] }
        let halfWidth = Constants.cloudSampleHalfWidthSeconds / totalSeconds
        let samples = cloudSamples
        return samples.indices.map { index in
            let sample = samples[index]
            var start = sample.fraction - halfWidth
            var end = sample.fraction + halfWidth
            // 隣のサンプルが 1 時間より近い場合は中点で分け、重ね塗りを避ける。
            if index > samples.startIndex {
                start = max(start, (samples[index - 1].fraction + sample.fraction) / 2)
            }
            if index < samples.index(before: samples.endIndex) {
                end = min(end, (sample.fraction + samples[index + 1].fraction) / 2)
            }
            return (max(start, 0), min(end, 1), sample.cloudCoverPercent, sample.precipitationMM)
        }
    }

    /// 軸の両端の時刻表記（目盛りを間引く文字サイズで使う）。
    var axisStartText: String { axisStart.nightTimeString(timeZone: timeZone) }
    var axisEndText: String { axisEnd.nightTimeString(timeZone: timeZone) }

    /// 軸の長さに合う目盛り間隔（時間）。区間数が `maximumTickIntervals` 以下になる最小の刻みを選ぶ。
    static func tickStepHours(totalSeconds: TimeInterval) -> Int {
        let hours = totalSeconds / 3600
        return Constants.tickStepCandidates.first { hours / Double($0) <= Double(Constants.maximumTickIntervals) }
            ?? Constants.tickStepCandidates.last ?? 6
    }

    /// 時計の時刻が刻みの倍数になる正時に目盛りを置く（3 時間刻みなら 0・3・6…時）。
    private static func makeTickLabels(
        axisStart: Date,
        axisEnd: Date,
        calendar: Calendar,
        timeZone: TimeZone
    ) -> [(fraction: Double, text: String)] {
        let totalSeconds = axisEnd.timeIntervalSince(axisStart)
        guard totalSeconds > 0 else { return [] }
        let step = tickStepHours(totalSeconds: totalSeconds)
        var ticks: [(fraction: Double, text: String)] = []
        var cursor = calendar.dateInterval(of: .hour, for: axisStart)?.start ?? axisStart
        // 軸は最長でも 1 日強なので、念のための上限で無限ループを防ぐ。
        for _ in 0...Constants.maximumAxisHours {
            guard cursor <= axisEnd else { break }
            if cursor >= axisStart, calendar.component(.hour, from: cursor) % step == 0 {
                ticks.append((cursor.timeIntervalSince(axisStart) / totalSeconds, cursor.nightTimeString(timeZone: timeZone)))
            }
            guard let next = calendar.date(byAdding: .hour, value: 1, to: cursor) else { break }
            cursor = next
        }
        return ticks
    }

    /// 暗夜の時間帯表記。暗い時間が無い夜は nil。
    var darkRangeText: String? { summary.darkRangeText.nilIfEmpty }

    /// 天の川ウィンドウの時間帯表記（例: "22:00 〜 02:00"）。ウィンドウが無い夜は nil。
    var milkyWayRangeText: String? {
        guard let window = summary.bestViewingWindow else { return nil }
        return DateFormatters.nightTimeRangeString(from: window.start, to: window.end, timeZone: timeZone)
    }

    /// 暗夜の長さ（例: "9.0時間"）。
    var darkHoursText: String {
        DisplayFormat.hours(summary.totalDarkHours)
    }

    private enum Constants {
        static let fallbackStartHour = 18
        static let fallbackEndHour = 6
        static let tickStepCandidates = [1, 2, 3, 4, 6]
        /// 目盛りの区間数の上限（ラベルは最大でこれ + 1 個）。帯の幅に 5〜6 個までなら重ならない。
        static let maximumTickIntervals = 5
        static let maximumAxisHours = 48
        /// 時間別予報 1 件が代表する時間幅の半分。
        static let cloudSampleHalfWidthSeconds: TimeInterval = 1800
    }
}

// MARK: - Best Night

/// 数夜の候補から「一番の狙い目」を 1 つ選んだ結果。
struct BestNightPick {
    let summary: NightSummary
    let index: StarGazingIndex
    /// 天気を考慮した観測可能時間帯（例: "21:00 〜 03:30"）。算出できない場合は nil。
    let windowText: String?
    /// 選定理由の短文（例: "雲量18%・暗夜9.0時間"）。
    let reasonText: String
    /// UI で強調表示する価値があるか。条件が並の夜を過度に推さないための判定。
    let isWorthHighlighting: Bool
}

/// 予報中の各夜を比較して、最も条件の良い夜を選ぶ純粋ロジック。
struct BestNightPicker {
    typealias Candidate = (
        summary: NightSummary,
        index: StarGazingIndex,
        weather: DayWeatherSummary?,
        isReliableWeather: Bool
    )

    /// 判定に渡す入力。指数が未計算の夜も含められる。
    typealias Input = (
        summary: NightSummary,
        index: StarGazingIndex?,
        weather: DayWeatherSummary?,
        isReliableWeather: Bool
    )

    /// 星空指数が最も高い夜を選ぶ。同点なら観測可能時間が長い夜、それも同じなら早い日付。
    /// - Parameter referenceDate: 部分的な予報カバレッジ判定に使う基準時刻（テスト用に差し替え可能）。
    static func pick(
        nights: [Input],
        referenceDate: Date = Date()
    ) -> BestNightPick? {
        let candidates: [Candidate] = nights.compactMap { night in
            guard let index = night.index else { return nil }
            return (night.summary, index, night.weather, night.isReliableWeather)
        }
        guard !candidates.isEmpty else { return nil }

        // 観測可能時間帯の算出は重いため、比較関数の外で候補ごとに 1 回だけ求める。
        let ranked = candidates.enumerated().map { offset, candidate in
            (
                offset: offset,
                element: candidate,
                window: observableWindow(candidate, referenceDate: referenceDate)
            )
        }
        // sorted(by:) は安定ソートではないため、最後に元の並び順で決着させる。
        .sorted { lhs, rhs in
            if lhs.element.index.score != rhs.element.index.score {
                return lhs.element.index.score > rhs.element.index.score
            }
            let lhsDuration = windowDuration(lhs.window)
            let rhsDuration = windowDuration(rhs.window)
            if lhsDuration != rhsDuration { return lhsDuration > rhsDuration }
            if lhs.element.summary.date != rhs.element.summary.date {
                return lhs.element.summary.date < rhs.element.summary.date
            }
            return lhs.offset < rhs.offset
        }

        guard let first = ranked.first else { return nil }
        let winner = first.element
        let otherScores = ranked.dropFirst().map(\.element.index.score)

        return BestNightPick(
            summary: winner.summary,
            index: winner.index,
            windowText: windowText(first.window, timeZone: winner.summary.timeZone),
            reasonText: reasonText(winner),
            isWorthHighlighting: isWorthHighlighting(winner: winner, otherScores: otherScores)
        )
    }

    // MARK: - Helpers

    private static func windowDuration(_ window: (start: Date, end: Date)?) -> TimeInterval {
        guard let window else { return 0 }
        return window.end.timeIntervalSince(window.start)
    }

    private static func observableWindow(
        _ candidate: Candidate,
        referenceDate: Date
    ) -> (start: Date, end: Date)? {
        guard let weather = candidate.weather else { return nil }
        return candidate.summary.weatherAwareObservableWindow(
            nighttimeHours: weather.nighttimeHours,
            referenceDate: referenceDate
        )
    }

    /// 天気込みの観測可能時間帯を "HH:mm 〜 HH:mm" で返す。
    /// - Note: `weatherAwareRangeText` は「観測不可」「月明かり」といった非時刻の値も返すため、
    ///         時刻レンジだけが欲しいここではウィンドウから直接組み立てる。
    private static func windowText(_ window: (start: Date, end: Date)?, timeZone: TimeZone) -> String? {
        guard let window else { return nil }
        return DateFormatters.nightTimeRangeString(from: window.start, to: window.end, timeZone: timeZone)
    }

    private static func reasonText(_ candidate: Candidate) -> String {
        let darkHours = DisplayFormat.hours(candidate.summary.totalDarkHours)
        if candidate.isReliableWeather, let weather = candidate.weather {
            return L10n.format("雲量%@・暗夜%@", L10n.percent(weather.avgCloudCover), darkHours)
        }
        return L10n.format("暗夜%@", darkHours)
    }

    private static func isWorthHighlighting(winner: Candidate, otherScores: [Int]) -> Bool {
        switch winner.index.tier {
        case .excellent, .good, .fair:
            return true
        case .poor, .bad:
            // 比較対象が無ければ「抜けている」とは言えないので推さない。
            guard !otherScores.isEmpty else { return false }
            // 条件自体は良くなくても、他の夜より明確に抜けているなら推す価値がある。
            return otherScores.allSatisfy { winner.index.score - $0 >= Constants.dominantScoreMargin }
        }
    }

    private enum Constants {
        /// 他の夜に対してこの点差以上あれば「相対的に狙い目」とみなす。
        static let dominantScoreMargin = 10
    }
}

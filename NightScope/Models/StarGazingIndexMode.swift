import Foundation

extension StarGazingIndex {
    /// 観測モードに合わせて既存の星空指数を再重み付けする。
    /// - Parameter referenceDate: 「今日」の判定に使う基準時刻。ベース指数の `compute` と同じ値を渡す。
    func adjusted(
        for mode: ObservationMode,
        nightSummary: NightSummary,
        weather: DayWeatherSummary?,
        referenceDate: Date = Date()
    ) -> StarGazingIndex {
        guard mode != .general else { return self }

        // ベース指数と同じ usableWeatherContext（同じ referenceDate）で評価対象の天気を絞る。
        // context が取得できない場合はベース指数も天気を評価していないため、天気由来のキャップは掛けない。
        let darkWeather: DayWeatherSummary? = weather.flatMap {
            nightSummary.usableWeatherContext(
                nighttimeHours: $0.nighttimeHours,
                referenceDate: referenceDate
            )?.weather
        }

        var adjustedScore = Self.modeWeightedScore(for: mode, index: self) + Self.modeBonus(for: mode, nightSummary: nightSummary)
        adjustedScore = min(adjustedScore, Self.confidenceCap(for: self))
        if let baseScoreCap = Self.baseScoreCap(for: mode, index: self) {
            adjustedScore = min(adjustedScore, baseScoreCap)
        }
        if let weatherCap = Self.weatherSafetyCap(for: darkWeather, nightSummary: nightSummary) {
            adjustedScore = min(adjustedScore, weatherCap)
        }
        if let modeCap = Self.modeCap(for: mode, nightSummary: nightSummary, weather: darkWeather) {
            adjustedScore = min(adjustedScore, modeCap)
        }

        return replacingScore(max(0, min(100, adjustedScore)))
    }

    private static func modeWeightedScore(for mode: ObservationMode, index: StarGazingIndex) -> Int {
        let weights = mode.weights
        var components: [(value: Double, weight: Double)] = [
            (Double(index.constellationScore) / Double(Self.maxConstellationScore), weights.constellation),
            (Double(index.milkyWayScore) / Double(Self.maxMilkyWayScore), weights.milkyWay)
        ]
        if index.hasWeatherData {
            components.append((Double(index.weatherScore) / Double(Self.maxWeatherScore), weights.weather))
        }
        if index.hasLightPollutionData {
            components.append((Double(index.lightPollutionScore) / Double(Self.maxLightPollutionScore), weights.lightPollution))
        }

        let totalWeight = components.reduce(0) { $0 + $1.weight }
        guard totalWeight > 0 else { return 0 }
        let normalized = components.reduce(0) { $0 + ($1.value * $1.weight) } / totalWeight
        return Int((normalized * 100).rounded())
    }

    private static func baseScoreCap(for mode: ObservationMode, index: StarGazingIndex) -> Int? {
        switch mode {
        case .moon, .planetary:
            return nil
        default:
            return index.score
        }
    }

    private static func confidenceCap(for index: StarGazingIndex) -> Int {
        switch (index.hasWeatherData, index.hasLightPollutionData) {
        case (false, false): return 54
        case (false, true): return 74
        default: return 100
        }
    }

    /// 悪天候のときのモード補正後の上限。
    /// 総合指数（applyBadWeatherCap）と同じく、観測不可の時間が占める割合で判定する。
    /// 根拠: 夜間の最悪の 1 時間（弱い霧雨が 1 時間だけ等）で判定すると、総合 80 点の夜が
    ///       月・惑星モードだけ 34 点に落ち、同じ夜の評価が大きく食い違う。
    /// - 全時間が観測不可、または平均雲量 75% 以上 → 観測困難（34）
    /// - 1/4 以上が観測不可、または平均雲量 55% 以上 → 不向き（49）
    private static func weatherSafetyCap(for weather: DayWeatherSummary?, nightSummary: NightSummary) -> Int? {
        guard let weather else { return nil }
        // 暗時間のない夜（白夜等）は、評価対象の夜間予報全体で割合を求める。
        let blockedFraction = blockedFractionDuringDarkTime(nightSummary: nightSummary, weather: weather)
            ?? blockedFraction(of: weather.nighttimeHours)
            ?? 0
        if blockedFraction >= blockedFractionForBadCap
            || weather.avgCloudCover >= ModeConstants.overcastCloudCover {
            return badWeatherCapScore
        }
        if blockedFraction >= blockedFractionForPoorCap
            || weather.avgCloudCover >= ModeConstants.mostlyCloudyCloudCover {
            return poorWeatherCapScore
        }
        return nil
    }

    private enum ModeConstants {
        /// 平均雲量がこれ以上なら、時間帯の分布によらず観測困難とみなす（雲量スコアが 0 点になる境界と同じ）。
        static let overcastCloudCover = 75.0
        /// 平均雲量がこれ以上なら不向きとみなす（雲量スコアが 2 点以下になる境界と同じ）。
        static let mostlyCloudyCloudCover = 55.0

        /// 月モード: 月を観測対象として数える最低高度（度）。
        /// 根拠: 10° 未満は大気減光と地物の遮蔽が大きく、惑星の可視判定（PlanetNightSummary）も同じ値を使う。
        static let moonObservableAltitude = 10.0
        /// 月モード: 月が夜間に一度も観測できる高さへ昇らない夜の上限（観測困難）。
        static let moonNotObservableCap = 34
        /// 月モード: 月がほぼ見えない細さの夜の上限（不向き）。
        /// 根拠: 輝面比 5% 未満（月齢 1.3 日以下 / 28.2 日以上）は太陽に近く、薄明の低空でしか見えない。
        static let moonTooThinCap = 49
        static let moonTooThinIllumination = 0.05
        /// 月モード: 月が観測できる高さにある時間が夜のこの割合に満たない夜の上限（不向き）。
        /// 根拠: 15 分刻みのサンプルで 10% は、10 時間の夜で 1 時間に満たない。出てすぐ沈む月は観測の機会が乏しい。
        static let moonBrieflyObservableCap = 49
        static let moonBrieflyObservableFraction = 0.10
    }

    /// 夜間（市民薄明後。そこまで沈まない夜は日没後）のうち、月が観測できる高さにある時間の割合。
    /// 夜間のサンプルが 1 つもなければ nil。
    static func moonObservableFraction(for nightSummary: NightSummary) -> Double? {
        var nightEvents = nightSummary.events.filter {
            $0.sunAltitude < MilkyWayCalculator.civilTwilightSunAltitude
        }
        if nightEvents.isEmpty {
            nightEvents = nightSummary.events.filter { $0.sunAltitude < MilkyWayCalculator.horizonSunAltitude }
        }
        guard !nightEvents.isEmpty else { return nil }
        let observableCount = nightEvents.filter { $0.moonAltitude > ModeConstants.moonObservableAltitude }.count
        return Double(observableCount) / Double(nightEvents.count)
    }

    /// 月モードの上限。月そのものが見えない夜に、天気と光害だけで高得点が出ないようにする。
    private static func moonModeCap(nightSummary: NightSummary, illumination: Double) -> Int? {
        guard let fraction = moonObservableFraction(for: nightSummary) else { return nil }
        if fraction <= 0 {
            return ModeConstants.moonNotObservableCap
        }
        if illumination < ModeConstants.moonTooThinIllumination {
            return ModeConstants.moonTooThinCap
        }
        if fraction < ModeConstants.moonBrieflyObservableFraction {
            return ModeConstants.moonBrieflyObservableCap
        }
        return nil
    }

    private static func modeBonus(for mode: ObservationMode, nightSummary: NightSummary) -> Int {
        guard mode == .moon else { return 0 }
        return Int((moonIllumination(for: nightSummary.moonPhaseAtMidnight) * 15).rounded())
    }

    private static func modeCap(for mode: ObservationMode, nightSummary: NightSummary, weather: DayWeatherSummary?) -> Int? {
        let illumination = moonIllumination(for: nightSummary.moonPhaseAtMidnight)
        let moonFraction = nightSummary.moonAboveHorizonFractionDuringDark

        switch mode {
        case .moon:
            return moonModeCap(nightSummary: nightSummary, illumination: illumination)
        case .milkyWay where illumination >= 0.15 && moonFraction >= 0.35:
            return 49
        case .planetary where (weather?.avgCloudCover ?? 0) >= 45 || (weather?.avgWindSpeed ?? 0) >= 20 || (weather?.maxWindGusts ?? 0) >= 35:
            return 64
        case .photography where (weather?.avgCloudCover ?? 0) >= 45 || (weather?.avgWindSpeed ?? 0) >= 20 || (weather?.maxWindGusts ?? 0) >= 35:
            return 64
        default:
            return nil
        }
    }

    private static func moonIllumination(for phase: Double) -> Double {
        (1.0 - cos(phase * 2.0 * .pi)) / 2.0
    }
}

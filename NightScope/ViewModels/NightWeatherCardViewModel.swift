import SwiftUI

/// 夜間天気カードの表示ロジックと設定同期を担う ViewModel。
@MainActor
@Observable
final class NightWeatherCardViewModel {
    /// ユーザー設定に追従する風速単位。
    @ObservationIgnored @AppStorage(AppSettingsKeys.windSpeedUnit) private var windSpeedUnitRaw: String = WindSpeedUnit.kmh.rawValue
    private(set) var windSpeedUnit: WindSpeedUnit
    @ObservationIgnored private var userDefaultsObservationTask: Task<Void, Never>?

    /// 保存済みの単位を初期化し、設定変更通知も購読する。
    init() {
        let storedValue = UserDefaults.standard.string(forKey: AppSettingsKeys.windSpeedUnit) ?? WindSpeedUnit.kmh.rawValue
        self.windSpeedUnit = WindSpeedUnit(rawValue: storedValue) ?? .kmh
        // AppStorage 以外の経路で設定が変わっても、表示単位を即時に追従させる。
        let changes = NotificationCenter.default.userDefaultsChanges()
        userDefaultsObservationTask = Task { [weak self] in
            for await _ in changes {
                guard let self else { return }
                self.syncWindSpeedUnit()
            }
        }
    }

    deinit {
        userDefaultsObservationTask?.cancel()
    }

    /// UserDefaults 上の値を現在の表示単位へ反映する。
    private func syncWindSpeedUnit() {
        let updatedUnit = WindSpeedUnit(rawValue: windSpeedUnitRaw) ?? .kmh
        guard updatedUnit != windSpeedUnit else { return }
        windSpeedUnit = updatedUnit
    }

    // MARK: - Formatting Methods

    /// 天気サマリーの主ラベルを返す。
    func weatherLabel(_ weather: DayWeatherSummary) -> String {
        WeatherPresentation.primaryLabel(for: weather)
    }

    /// 雲量をパーセント表記に整形する。
    func formatCloudCover(_ value: Double) -> String {
        L10n.format("weather.cloudCover.label", L10n.percent(value))
    }

    /// 降水量を mm 単位で整形する。
    func formatPrecipitation(_ value: Double) -> String {
        L10n.format("降水 %.1f mm", value)
    }

    /// 降水量と雲量を 1 行にまとめる。降水が無い夜は雲量だけにして、狭いカードで行が省略されないようにする。
    func formatMetrics(precipitation: Double, cloudCover: Double) -> String {
        guard precipitation >= Self.minimumDisplayedPrecipitation else { return formatCloudCover(cloudCover) }
        return L10n.format("%@ ・ %@", formatPrecipitation(precipitation), formatCloudCover(cloudCover))
    }

    /// 小数 1 桁の表示で 0.0 mm にならない最小の降水量。
    private static let minimumDisplayedPrecipitation = 0.05

    /// 選択済み単位で風速を整形する。
    func formatWindSpeed(_ value: Double) -> String {
        windSpeedUnit.format(value)
    }

    /// 風速行に夜間の最高/最低気温を連結する（例: `風速 8 km/h ・ 12°/6°`）。行数を増やさないため 1 行にまとめる。
    func formatWindAndTemperature(wind: Double, weather: DayWeatherSummary) -> String {
        let windText = formatWindSpeed(wind)
        guard let range = weather.nightTemperatureRange else { return windText }
        return L10n.format(
            "%@ ・ %@",
            windText,
            TemperatureFormat.range(high: range.upperBound, low: range.lowerBound)
        )
    }

    func unavailableTitle(isForecastOutOfRange: Bool) -> String {
        isForecastOutOfRange ? L10n.tr("予報対象外") : L10n.tr("天気データなし")
    }

    func unavailablePrimaryText(isForecastOutOfRange: Bool) -> String {
        isForecastOutOfRange ? L10n.tr("この日は天気予報の対象外です") : L10n.tr("予報は10日先までです")
    }

    /// 2 行目の補足。データが無いだけの状態では 1 行目で言い切るため nil。
    func unavailableSecondaryText(isForecastOutOfRange: Bool) -> String? {
        isForecastOutOfRange ? L10n.tr("天文情報のみ表示しています") : nil
    }

    func partialCoverageTitle() -> String {
        L10n.tr("予報一部のみ")
    }

    func partialCoveragePrimaryText() -> String {
        L10n.tr("夜間を最後まで評価できません")
    }

    func partialCoverageSecondaryText() -> String {
        L10n.tr("星空指数には反映していません")
    }

    func errorTitle() -> String {
        L10n.tr("取得失敗")
    }

    /// カードには短い定型文だけを出す。詳しい原因と再試行は画面下のエラーバナーが担う。
    func errorPrimaryText() -> String {
        L10n.tr("天気を取得できませんでした")
    }

    func errorSecondaryText() -> String {
        L10n.tr("再試行してください")
    }

    // MARK: - Dew Risk

    /// 天気サマリーの結露リスクレベルを返す。データなし時のみ nil。
    func dewRisk(_ weather: DayWeatherSummary?) -> DewRiskLevel? {
        weather?.dewRiskLevel
    }

    func showDewRiskWarning(_ weather: DayWeatherSummary?) -> Bool {
        dewRisk(weather) != nil
    }

    func dewRiskLabel(_ weather: DayWeatherSummary?) -> String {
        switch dewRisk(weather) {
        case .high:   return L10n.tr("dew.risk.high")
        case .medium: return L10n.tr("dew.risk.medium")
        case .low:    return L10n.tr("dew.risk.low")
        default:      return ""
        }
    }

    func dewRiskIconName(_ weather: DayWeatherSummary?) -> String {
        "drop.triangle.fill"
    }

    func dewRiskColor(_ weather: DayWeatherSummary?) -> Color {
        switch dewRisk(weather) {
        case .high:   return Color(red: 0.9, green: 0.2, blue: 0.2)
        case .medium: return .orange
        case .low:    return .green
        default:      return .secondary
        }
    }

    func dewRiskAccessibilityLabel(_ weather: DayWeatherSummary?) -> String {
        switch dewRisk(weather) {
        case .high:   return L10n.tr("dew.risk.accessibility.high")
        case .medium: return L10n.tr("dew.risk.accessibility.medium")
        case .low:    return L10n.tr("dew.risk.accessibility.low")
        default:      return ""
        }
    }

    /// 状態に応じた VoiceOver 用説明文を組み立てる。
    func accessibilityDescription(
        weather: DayWeatherSummary?,
        isLoading: Bool,
        isForecastOutOfRange: Bool,
        isCoverageIncomplete: Bool,
        errorMessage: String? = nil
    ) -> String {
        // 判定順はカードの表示（NightWeatherCard）と同じにする。再取得中でも値が出ていれば値を読む。
        if isCoverageIncomplete {
            return L10n.tr("天気 夜間: 予報一部のみ、夜間を最後まで評価できません、星空指数には反映していません")
        }
        if weather == nil, isLoading { return L10n.tr("天気 夜間: 取得中") }
        if let errorMessage, weather == nil {
            return L10n.format("天気 夜間: 取得失敗、%@、再試行してください", errorMessage)
        }
        guard let w = weather else {
            return isForecastOutOfRange
                ? L10n.tr("天気 夜間: 予報対象外、この日は天気予報の対象外です、天文情報のみ表示しています")
                : L10n.tr("天気 夜間: 天気データなし、予報は10日先までです")
        }
        return L10n.format(
            "weather.night.accessibility.metrics",
            weatherLabel(w),
            L10n.format("weather.precipitation.compact", L10n.number(w.maxPrecipitation, fractionDigits: 1)),
            L10n.format("weather.cloudCover.compact", L10n.percent(w.avgCloudCover)),
            formatWindSpeed(w.avgWindSpeed)
        )
            + (w.nightTemperatureRange.map {
                L10n.tr("reason.separator")
                    + TemperatureFormat.accessibilityRange(high: $0.upperBound, low: $0.lowerBound)
            } ?? "")
            + (showDewRiskWarning(w) ? L10n.tr("reason.separator") + dewRiskAccessibilityLabel(w) : "")
    }
}

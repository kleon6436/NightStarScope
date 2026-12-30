import SwiftUI

/// 暗夜時間帯カードの表示文言を組み立てる ViewModel。
///
/// `NightSummary` と天気データを突き合わせて、UI 用の短いラベルと補助文を返す。
/// 観測可能な時間帯の算出は夜のイベント列を走査するため、生成時に 1 回だけ求めて値として持つ。
struct DarkTimeCardViewModel {
    let summary: NightSummary
    let weather: DayWeatherSummary?

    /// カード本文に表示する文言。観測できる夜は時間帯、できない夜はその理由。
    let displayText: String
    /// 現在の条件でカードを「利用不可」とみなすか。
    let isUnavailable: Bool
    /// 天候の有無に応じた補助説明。
    let supportingText: String

    /// - Parameter referenceDate: 部分的な予報カバレッジ判定に使う現在時刻（テスト用に差し替え可能）。
    init(summary: NightSummary, weather: DayWeatherSummary?, referenceDate: Date = Date()) {
        self.summary = summary
        self.weather = weather

        let hasReliableWeatherCoverage = weather.map {
            summary.hasUsableWeatherData(nighttimeHours: $0.nighttimeHours, referenceDate: referenceDate)
        } ?? false
        // nil = 天気を考慮できない（天文学的な暗夜にフォールバック）、"" = 天候不良。
        let weatherAwareText = weather.flatMap {
            summary.weatherAwareRangeText(nighttimeHours: $0.nighttimeHours, referenceDate: referenceDate)
        }
        let darkRangeText = summary.darkRangeText

        if hasReliableWeatherCoverage, let weatherAwareText {
            displayText = weatherAwareText.isEmpty ? L10n.tr("天候不良") : weatherAwareText
        } else {
            displayText = darkRangeText.isEmpty ? L10n.tr("暗い時間なし") : darkRangeText
        }

        // 表示文字列の中身ではなく、観測可能な時間帯が実際に取れたかで判定する（区切り文字は言語で変わる）。
        if let weather, weatherAwareText != nil {
            isUnavailable = summary.weatherAwareObservableWindow(
                nighttimeHours: weather.nighttimeHours,
                referenceDate: referenceDate
            ) == nil
        } else {
            isUnavailable = darkRangeText.isEmpty
        }

        if weather == nil {
            supportingText = L10n.tr("天文学的な暗夜時間")
        } else {
            supportingText = hasReliableWeatherCoverage
                ? L10n.tr("天候・月明かりを考慮")
                : L10n.tr("天気データ不足のため暗夜時間を表示")
        }
    }

    /// 天文薄明が終わっている時間の長さ（例: "暗い時間 9.0時間"）。暗い時間が無い夜は nil。
    /// 本文の時間帯は天気と月で短くなるため、何の長さかが分かるよう必ず見出しを付けて出す。
    var darkHoursText: String? {
        guard summary.totalDarkHours > 0 else { return nil }
        return L10n.format("暗い時間 %@", DisplayFormat.hours(summary.totalDarkHours))
    }

    /// VoiceOver 向けに、カードの要点を読み上げやすい形で返す。
    var accessibilityLabel: String {
        var parts = [L10n.format("観測可能時間: %@", displayText)]
        if let darkHoursText {
            parts.append(darkHoursText)
        }
        return parts.joined(separator: L10n.tr("list.separator"))
    }
}

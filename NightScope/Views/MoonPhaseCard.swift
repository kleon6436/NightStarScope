import SwiftUI

/// 月相と月齢から観測への影響を示すカード。
struct MoonPhaseCard: View {
    let summary: NightSummary
    var style: SummaryCardStyle = .regular
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    /// 月齢は朔の探索を伴うため、描画のたびに計算し直さないよう生成時に 1 回だけ求める。
    /// 親の再描画で生成し直されても、探索結果は `LunarCalendar.cachedMoonAge(at:)` が夜ごとに使い回す。
    private let moonAgeDays: Double

    init(summary: NightSummary, style: SummaryCardStyle = .regular) {
        self.summary = summary
        self.style = style
        self.moonAgeDays = summary.moonAge
    }

    /// 月齢カレンダーと同じく、南半球の地点では光る側を左右反転して見せる。
    private var moonPhaseIcon: String {
        MoonPhase.icon(phase: summary.moonPhaseAtMidnight, isSouthernHemisphere: summary.location.latitude < 0)
    }

    private var moonRecommendationText: String {
        summary.moonlightLevel.label
    }

    var body: some View {
        switch style {
        case .regular: regularBody
        case .compact: compactBody
        }
    }

    // MARK: - Compact

    private var compactBody: some View {
        MetricCard(icon: moonPhaseIcon, title: "月の状態", tint: .indigo) {
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(summary.moonPhaseName)
                    .font(.title3.weight(.semibold))
                    .lineLimit(style.textLineLimit(for: dynamicTypeSize))
                    .minimumScaleFactor(0.75)
                Text(ageAndIlluminationText)
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(style.textLineLimit(for: dynamicTypeSize))
                    .minimumScaleFactor(0.75)
                Text(moonRecommendationText)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(style.textLineLimit(for: dynamicTypeSize))
                    .minimumScaleFactor(0.75)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabel)
    }

    // MARK: - Regular

    private var regularBody: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            CardHeader(icon: moonPhaseIcon, iconColor: .indigo, title: "月の状態")
            HStack(alignment: .center, spacing: Spacing.sm) {
                Image(systemName: moonPhaseIcon)
                    .font(.system(size: CardVisual.moonIconSize))
                    .foregroundStyle(.indigo)
                    .summaryCardMetricVisualFrame()
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    Text(summary.moonPhaseName)
                        .font(.headline)
                        .lineLimit(1)
                        .panelTooltip(summary.moonPhaseName)
                    HStack(spacing: Spacing.xs) {
                        Text("月齢")
                            .font(.body)
                            .foregroundStyle(.secondary)
                        Text(L10n.format("%.1f日", moonAgeDays))
                            .font(.body.monospacedDigit())
                            .fontWeight(.semibold)
                            .foregroundStyle(.secondary)
                    }
                    Text(illuminationText)
                        .font(.body.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Text(moonRecommendationText)
                        .font(.body)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .panelTooltip(moonRecommendationText)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(minHeight: CardVisual.metricVisualHeight, alignment: .leading)
        }
        .contentCard()
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityLabel)
    }

    private var illuminationPercentText: String {
        L10n.percent(summary.moonIllumination * 100)
    }

    /// 月齢カレンダーの詳細と同じ「輝面比」。
    private var illuminationText: String {
        L10n.format("輝面比 %@", illuminationPercentText)
    }

    /// 狭いカードに 1 行で収めるための短い表記（例: "月齢 21.6日・輝面 52%"）。
    private var ageAndIlluminationText: String {
        L10n.format(
            "moon.card.ageAndIllumination",
            L10n.number(moonAgeDays, fractionDigits: 1),
            illuminationPercentText
        )
    }

    private var accessibilityLabel: String {
        L10n.format(
            "月の状態: %@、月齢%.1f日。%@",
            summary.moonPhaseName,
            moonAgeDays,
            illuminationText
        ) + L10n.tr("reason.separator") + moonRecommendationText
    }
}

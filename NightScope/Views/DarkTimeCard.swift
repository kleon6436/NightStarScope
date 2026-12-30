import SwiftUI

/// 観測できる時間帯と、暗い時間の長さをまとめて示すカード。
struct DarkTimeCard: View {
    let summary: NightSummary
    let weather: DayWeatherSummary?
    var style: SummaryCardStyle = .regular
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    /// 観測可能な時間帯の算出は夜のイベント列を走査するため、描画のたびに求め直さないよう生成時に 1 回だけ組み立てる。
    private let viewModel: DarkTimeCardViewModel

    /// - Parameter referenceDate: 部分的な予報カバレッジ判定に使う現在時刻。
    init(
        summary: NightSummary,
        weather: DayWeatherSummary?,
        style: SummaryCardStyle = .regular,
        referenceDate: Date = Date()
    ) {
        self.summary = summary
        self.weather = weather
        self.style = style
        self.viewModel = DarkTimeCardViewModel(summary: summary, weather: weather, referenceDate: referenceDate)
    }

    var body: some View {
        switch style {
        case .regular: regularBody
        case .compact: compactBody
        }
    }

    // MARK: - Compact

    /// 主表示は見出しどおり「観測できる時間帯」。暗い時間の長さは別の量なので、見出しを付けて補助行に回す。
    private var compactBody: some View {
        MetricCard(icon: AppIcons.Observation.clock, title: "観測可能時間", tint: .green) {
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(viewModel.displayText)
                    .font(.title3.weight(.semibold).monospacedDigit())
                    .foregroundStyle(viewModel.isUnavailable ? .secondary : .primary)
                    .lineLimit(style.textLineLimit(for: dynamicTypeSize))
                    .minimumScaleFactor(Self.compactMinimumScaleFactor)
                if let darkHoursText = viewModel.darkHoursText {
                    Text(darkHoursText)
                        .font(.footnote.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(style.textLineLimit(for: dynamicTypeSize))
                        .minimumScaleFactor(Self.compactMinimumScaleFactor)
                }
                Text(viewModel.supportingText)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(style.textLineLimit(for: dynamicTypeSize))
                    .minimumScaleFactor(Self.compactMinimumScaleFactor)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(viewModel.accessibilityLabel)
    }

    /// 他の要約カードと同じ縮小率。
    private static let compactMinimumScaleFactor: CGFloat = 0.75

    // MARK: - Regular

    @ViewBuilder
    private var regularBody: some View {
        let totalDarkHoursText = DisplayFormat.hours(summary.totalDarkHours)

        VStack(alignment: .leading, spacing: Spacing.xs) {
            CardHeader(icon: AppIcons.Observation.clock, iconColor: .green, title: "観測可能時間")
            HStack(alignment: .center, spacing: Spacing.sm) {
                DarkTimeArc(darkHours: summary.totalDarkHours)
                    .frame(width: CardVisual.width, height: CardVisual.arcHeight)
                    .summaryCardMetricVisualFrame()
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    Text(viewModel.displayText)
                        .font(.headline)
                        .foregroundStyle(viewModel.isUnavailable ? .secondary : .primary)
                        .lineLimit(1)
                        .panelTooltip(viewModel.displayText)
                    if !viewModel.isUnavailable {
                        HStack(alignment: .firstTextBaseline, spacing: Spacing.xxs) {
                            Text("暗い時間")
                                .font(.body)
                                .foregroundStyle(.secondary)
                            Text(totalDarkHoursText)
                                .font(.body.monospacedDigit())
                                .fontWeight(.semibold)
                                .foregroundStyle(.secondary)
                                .panelTooltip(totalDarkHoursText)
                        }
                        Text(viewModel.supportingText)
                            .font(.body)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .panelTooltip(viewModel.supportingText)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(minHeight: CardVisual.metricVisualHeight, alignment: .leading)
        }
        .contentCard()
        .accessibilityElement(children: .combine)
        .accessibilityLabel(viewModel.accessibilityLabel)
    }
}

// MARK: - Dark Time Arc Gauge
/// 暗い時間の総量を半円ゲージで可視化する補助ビュー。
private struct DarkTimeArc: View {
    let darkHours: Double

    var body: some View {
        Canvas { ctx, size in
            let cx = size.width / 2, cy = size.height
            let r = min(size.width, size.height * 2) * DarkTimeArcStyle.radiusRatio
            let lineW = CardVisual.strokeWidth

            var track = Path()
            track.addArc(center: CGPoint(x: cx, y: cy),
                         radius: r, startAngle: .degrees(180), endAngle: .degrees(0),
                         clockwise: false)
            ctx.stroke(track,
                       with: .color(Color.primary.opacity(CardVisual.trackOpacity)),
                       style: StrokeStyle(lineWidth: lineW, lineCap: .round))

            let fraction = min(max(darkHours / DarkTimeArcStyle.fullScaleHours, 0), 1)
            let deg = 180.0 * fraction
            var prog = Path()
            prog.addArc(center: CGPoint(x: cx, y: cy),
                        radius: r, startAngle: .degrees(180),
                        endAngle: .degrees(180 + deg), clockwise: false)
            let color: Color = darkHours >= DarkTimeArcStyle.longNightHours ? .green
                : darkHours >= DarkTimeArcStyle.mediumNightHours ? .teal : .orange
            ctx.stroke(prog,
                       with: .color(color.opacity(DarkTimeArcStyle.progressOpacity)),
                       style: StrokeStyle(lineWidth: lineW, lineCap: .round))

            ctx.draw(
                Text(DisplayFormat.hours(darkHours))
                    .font(.caption2.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.secondary),
                at: CGPoint(x: cx, y: cy - r * DarkTimeArcStyle.labelOffsetRatio)
            )
        }
    }
}

/// 暗い時間の半円ゲージの描画寸法と色分けのしきい値。
private enum DarkTimeArcStyle {
    /// 半径（描画領域に対する比率）。
    static let radiusRatio: CGFloat = 0.44
    /// ゲージが満杯になる暗い時間の長さ。
    static let fullScaleHours: Double = 12
    static let longNightHours: Double = 8
    static let mediumNightHours: Double = 5
    static let progressOpacity: Double = 0.9
    /// 中央の文字を弧の中心から持ち上げる量（半径に対する比率）。
    static let labelOffsetRatio: CGFloat = 0.35
}

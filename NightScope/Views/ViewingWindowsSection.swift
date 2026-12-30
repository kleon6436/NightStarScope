import SwiftUI

/// 天の川のベストウィンドウだけを抜き出す要約カード。
struct MilkyWaySummaryCard: View {
    let summary: NightSummary
    var style: SummaryCardStyle = .regular
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private let viewModel = ViewingWindowsSectionViewModel()
    private var bestWindow: ViewingWindow? { summary.bestViewingWindow }

    var body: some View {
        switch style {
        case .regular: regularBody
        case .compact: compactBody
        }
    }

    // MARK: - Compact

    private var compactBody: some View {
        MetricCard(icon: AppIcons.Astronomy.sparkles, title: "天の川", tint: .indigo) {
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                if let window = bestWindow {
                    Text(viewModel.directionText(window))
                        .font(.title3.weight(.semibold))
                        .lineLimit(style.textLineLimit(for: dynamicTypeSize))
                        .minimumScaleFactor(0.75)
                    Text(viewModel.windowTimeText(window, timeZone: summary.timeZone))
                        .font(.footnote.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(style.textLineLimit(for: dynamicTypeSize))
                        .minimumScaleFactor(0.7)
                    Text(viewModel.altitudeText(window))
                        .font(.footnote.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(style.textLineLimit(for: dynamicTypeSize))
                } else {
                    Text(L10n.tr("見えません"))
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .lineLimit(style.textLineLimit(for: dynamicTypeSize))
                        .minimumScaleFactor(0.75)
                    Text(unavailableReasonText)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabel)
    }

    // MARK: - Regular

    private var regularBody: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            CardHeader(icon: AppIcons.Astronomy.sparkles, iconColor: .indigo, title: "天の川")
            if let window = bestWindow {
                ViewingWindowCardContent(window: window, timeZone: summary.timeZone, viewModel: viewModel)
            } else {
                ViewingWindowsEmptyStateCardContent()
            }
        }
        .contentCard()
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityLabel)
    }

    /// 天の川が見えない夜の理由。暗い時間そのものが無いのか、銀河中心が暗いうちに昇らないのかを分ける。
    private var unavailableReasonText: String {
        summary.totalDarkHours <= 0
            ? L10n.tr("暗い時間なし")
            : L10n.tr("暗い時間に銀河中心が昇りません")
    }

    private var accessibilityLabel: String {
        bestWindow.map { viewModel.accessibilityDescription(for: $0, timeZone: summary.timeZone) }
            ?? L10n.tr("観測に適した時間帯がありません") + L10n.tr("list.separator") + unavailableReasonText
    }
}

/// 時刻・仰角・方角を横並びで表示する共通カード内容。
struct ViewingWindowCardContent: View {
    let window: ViewingWindow
    let timeZone: TimeZone
    let viewModel: ViewingWindowsSectionViewModel

    var body: some View {
        let timeAndPeakText = viewModel.timeAndPeakText(window, timeZone: timeZone)
        let altitudeText = viewModel.altitudeText(window)
        let directionText = viewModel.directionText(window)

        HStack(alignment: .center, spacing: Spacing.sm) {
            DirectionIndicator(azimuth: window.peakAzimuth)
                .summaryCardMetricVisualFrame()
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Spacing.xs) {
                Text(timeAndPeakText)
                    .font(.headline.monospacedDigit())
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .panelTooltip(timeAndPeakText)
                Text(altitudeText)
                    .font(.body.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .panelTooltip(altitudeText)
                Text(directionText)
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .panelTooltip(directionText)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(minHeight: CardVisual.metricVisualHeight, alignment: .leading)
    }
}

/// 観測に適した時間帯がない場合の空状態カード内容。
/// 見出し (CardHeader) は埋め込み先のカードが描くため、ここでは描かない。
struct ViewingWindowsEmptyStateCardContent: View {
    var body: some View {
        ContentUnavailableView(
            L10n.tr("観測に適した時間帯がありません"),
            systemImage: AppIcons.Status.warning,
            description: Text(L10n.tr("銀河系中心が地平線上にある時間帯と天文薄明が重なりませんでした"))
        )
    }
}

// MARK: - Direction Indicator (Compass)

/// 方角とピーク方位の関係をコンパスで示す。
private struct DirectionIndicator: View {
    let azimuth: Double

    var body: some View {
        Canvas { ctx, size in
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let radius = min(size.width, size.height) / 2 - CompassStyle.ringInset
            let tickLen = CompassStyle.tickLength

            // Outer ring
            var ring = Path()
            ring.addEllipse(in: CGRect(
                x: center.x - radius, y: center.y - radius,
                width: radius * 2, height: radius * 2
            ))
            ctx.stroke(ring,
                       with: .color(Color.primary.opacity(CardVisual.trackOpacity)),
                       style: StrokeStyle(lineWidth: CompassStyle.ringLineWidth))

            // Cardinal tick marks (N/E/S/W)
            for deg in stride(from: 0.0, to: 360.0, by: 90.0) {
                let angle = Angle.degrees(deg - 90)
                let outerPt = CGPoint(
                    x: center.x + radius * cos(angle.radians),
                    y: center.y + radius * sin(angle.radians)
                )
                let innerPt = CGPoint(
                    x: center.x + (radius - tickLen) * cos(angle.radians),
                    y: center.y + (radius - tickLen) * sin(angle.radians)
                )
                var tick = Path()
                tick.move(to: outerPt)
                tick.addLine(to: innerPt)
                let isNorth = deg == 0
                ctx.stroke(tick,
                           with: .color(Color.primary.opacity(isNorth ? CompassStyle.northTickOpacity : CompassStyle.tickOpacity)),
                           style: StrokeStyle(
                               lineWidth: isNorth ? CompassStyle.northTickLineWidth : CompassStyle.tickLineWidth,
                               lineCap: .round
                           ))
            }

            // Direction arrow
            let arrowAngle = Angle.degrees(azimuth - 90)
            let arrowLen = radius * CompassStyle.arrowLengthRatio
            let arrowEnd = CGPoint(
                x: center.x + arrowLen * cos(arrowAngle.radians),
                y: center.y + arrowLen * sin(arrowAngle.radians)
            )
            var arrow = Path()
            arrow.move(to: center)
            arrow.addLine(to: arrowEnd)
            ctx.stroke(arrow,
                       with: .color(Color.indigo.opacity(CompassStyle.arrowOpacity)),
                       style: StrokeStyle(lineWidth: CompassStyle.arrowLineWidth, lineCap: .round))

            // Arrowhead
            let headSize = CompassStyle.arrowHeadSize
            let headAngle1 = Angle.degrees(azimuth - 90 + CompassStyle.arrowHeadSpreadDegrees)
            let headAngle2 = Angle.degrees(azimuth - 90 - CompassStyle.arrowHeadSpreadDegrees)
            let head1 = CGPoint(
                x: arrowEnd.x + headSize * cos(headAngle1.radians),
                y: arrowEnd.y + headSize * sin(headAngle1.radians)
            )
            let head2 = CGPoint(
                x: arrowEnd.x + headSize * cos(headAngle2.radians),
                y: arrowEnd.y + headSize * sin(headAngle2.radians)
            )
            var headPath = Path()
            headPath.move(to: head1)
            headPath.addLine(to: arrowEnd)
            headPath.addLine(to: head2)
            ctx.stroke(headPath,
                       with: .color(Color.indigo.opacity(CompassStyle.arrowOpacity)),
                       style: StrokeStyle(lineWidth: CompassStyle.arrowHeadLineWidth, lineCap: .round, lineJoin: .round))

            // Center dot
            var dot = Path()
            let dotRadius = CompassStyle.centerDotRadius
            dot.addEllipse(in: CGRect(
                x: center.x - dotRadius, y: center.y - dotRadius,
                width: dotRadius * 2, height: dotRadius * 2
            ))
            ctx.fill(dot, with: .color(Color.primary.opacity(CompassStyle.centerDotOpacity)))
        }
    }
}

/// コンパスの描画寸法。
private enum CompassStyle {
    static let ringInset: CGFloat = 2
    static let ringLineWidth: CGFloat = 1.5
    static let tickLength: CGFloat = 4
    static let tickLineWidth: CGFloat = 1
    static let northTickLineWidth: CGFloat = 2
    static let tickOpacity: Double = 0.3
    static let northTickOpacity: Double = 0.6
    /// 矢印の長さ（半径に対する比率）。
    static let arrowLengthRatio: CGFloat = 0.65
    static let arrowLineWidth: CGFloat = 2.5
    static let arrowOpacity: Double = 0.9
    static let arrowHeadSize: CGFloat = 5
    static let arrowHeadLineWidth: CGFloat = 2
    /// 矢じりの開き（矢の向きから測った角度）。
    static let arrowHeadSpreadDegrees: Double = 150
    static let centerDotRadius: CGFloat = 2
    static let centerDotOpacity: Double = 0.5
}

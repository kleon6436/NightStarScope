import SwiftUI

/// その夜の日没〜日の出を 1 本の帯にして、薄明・暗夜・天の川・雲の重なりを一目で見せる。
struct NightTimelineView: View {
    /// 敷かれている面に合わせて配色を切り替える。
    enum Style {
        /// 空のグラデーションの上（明色を前提とする）。
        case onSky
        /// カード面の上（システムのセマンティックカラーに従う）。
        case onSurface
    }

    let model: NightTimelineModel
    var style: Style = .onSurface
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    /// 目盛りの枠は「18:00」が 1 行に収まる幅・高さ。文字サイズに合わせて広げる。
    @ScaledMetric(relativeTo: .caption2) private var tickSlotWidth: CGFloat = Metrics.tickSlotWidth
    @ScaledMetric(relativeTo: .caption2) private var tickRowHeight: CGFloat = Metrics.tickRowHeight

    /// アクセシビリティ文字サイズでは目盛りが重なるため、両端だけを示す。
    private var isAccessibilitySize: Bool { dynamicTypeSize.isAccessibilitySize }

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.rowSpacing) {
            if isAccessibilitySize {
                edgeTickLabels
            } else {
                GeometryReader { proxy in
                    tickLabels(width: proxy.size.width)
                }
                .frame(height: tickRowHeight)
            }

            track

            legend
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabel)
    }

    // MARK: - Tick Labels

    /// 両端の目盛りだけを左右に配置する（アクセシビリティ文字サイズ用）。
    private var edgeTickLabels: some View {
        HStack {
            Text(verbatim: model.axisStartText)
            Spacer(minLength: Spacing.xs)
            Text(verbatim: model.axisEndText)
        }
        .font(.caption2.monospacedDigit())
        .foregroundStyle(secondaryColor)
    }

    private func tickLabels(width: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach(Array(model.tickLabels.enumerated()), id: \.offset) { _, tick in
                Text(tick.text)
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(secondaryColor)
                    .lineLimit(1)
                    .frame(width: tickSlotWidth)
                    .offset(x: tickOffset(fraction: tick.fraction, width: width))
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    /// 目盛りラベルを比率の位置に中央寄せしつつ、両端で帯からはみ出さないよう丸める。
    private func tickOffset(fraction: Double, width: CGFloat) -> CGFloat {
        let centered = width * fraction - tickSlotWidth / 2
        let maxOffset = max(width - tickSlotWidth, 0)
        return min(max(centered, 0), maxOffset)
    }

    // MARK: - Track

    /// 進行中の夜では現在時刻の線を引く。分が変わるたびに描き直せば足りる。
    private var track: some View {
        TimelineView(.everyMinute) { timeline in
            trackCanvas(now: timeline.date)
        }
        .frame(height: Metrics.trackHeight)
        .overlay {
            RoundedRectangle(cornerRadius: Layout.innerCornerRadius, style: .continuous)
                .strokeBorder(borderColor, lineWidth: Metrics.hairline)
        }
    }

    private func trackCanvas(now: Date) -> some View {
        Canvas { context, size in
            let shape = Path(
                roundedRect: CGRect(origin: .zero, size: size),
                cornerRadius: Layout.innerCornerRadius,
                style: .continuous
            )
            context.clip(to: shape)
            drawTwilight(in: &context, size: size)
            drawDarkSegment(in: &context, size: size)
            drawTickMarks(in: context, size: size)
            drawMilkyWayBand(in: &context, size: size)
            drawCloudStrip(in: &context, size: size)
            drawCurrentTimeMarker(in: context, size: size, now: now)
        }
    }

    /// 現在時刻の縦線。目盛り線と見分けられるよう太くし、上端に小さな印を付ける。
    private func drawCurrentTimeMarker(in context: GraphicsContext, size: CGSize, now: Date) {
        guard let fraction = model.currentTimeFraction(at: now) else { return }
        // 帯の端では線の半分がクリップで欠けるため、内側へ寄せる。
        let halfWidth = Metrics.currentTimeLineWidth / 2
        let x = min(max(fraction * size.width, halfWidth), size.width - halfWidth)
        var line = Path()
        line.move(to: CGPoint(x: x, y: 0))
        line.addLine(to: CGPoint(x: x, y: size.height))
        context.stroke(line, with: .color(currentTimeColor), lineWidth: Metrics.currentTimeLineWidth)

        let radius = Metrics.currentTimeDotRadius
        let dot = CGRect(x: x - radius, y: 0, width: radius * 2, height: radius * 2)
        context.fill(Path(ellipseIn: dot), with: .color(currentTimeColor))
    }

    /// 目盛りの時刻が帯のどこを指すかを細い縦線で示す。
    /// 軸の両端は日没・日の出に合わせて動くため、線が無いと最初のラベルが左端の時刻に見える。
    private func drawTickMarks(in context: GraphicsContext, size: CGSize) {
        var marks = Path()
        for tick in model.tickLabels where tick.fraction > 0 && tick.fraction < 1 {
            let x = tick.fraction * size.width
            marks.move(to: CGPoint(x: x, y: 0))
            marks.addLine(to: CGPoint(x: x, y: size.height))
        }
        context.stroke(marks, with: .color(borderColor), lineWidth: Metrics.hairline)
    }

    private func drawTwilight(in context: inout GraphicsContext, size: CGSize) {
        for segment in model.twilightSegments {
            let rect = CGRect(
                x: segment.start * size.width,
                y: 0,
                width: max((segment.end - segment.start) * size.width, 0),
                height: size.height
            )
            context.fill(Path(rect), with: .color(twilightFill))
            drawHatching(in: context, rect: rect)
        }
    }

    /// 薄明帯は塗りだけだと暗夜との差が出にくいため、斜線を重ねて「まだ明るい」と伝える。
    private func drawHatching(in context: GraphicsContext, rect: CGRect) {
        // クリップは呼び出し元の context に残さないよう、複製した文脈へ適用する。
        var stripeContext = context
        var stripes = Path()
        var x = rect.minX - rect.height
        while x < rect.maxX {
            stripes.move(to: CGPoint(x: x, y: rect.maxY))
            stripes.addLine(to: CGPoint(x: x + rect.height, y: rect.minY))
            x += Metrics.hatchingSpacing
        }
        stripeContext.clip(to: Path(rect))
        stripeContext.stroke(
            stripes,
            with: .color(twilightStripe),
            style: StrokeStyle(lineWidth: Metrics.hairline)
        )
    }

    private func drawDarkSegment(in context: inout GraphicsContext, size: CGSize) {
        guard let dark = model.darkSegment else { return }
        let rect = CGRect(
            x: dark.startFraction * size.width,
            y: 0,
            width: max((dark.endFraction - dark.startFraction) * size.width, 0),
            height: size.height
        )
        context.fill(Path(rect), with: .color(Metrics.darkFill))

        for x in [rect.minX, rect.maxX] {
            var edge = Path()
            edge.move(to: CGPoint(x: x, y: rect.minY))
            edge.addLine(to: CGPoint(x: x, y: rect.maxY))
            context.stroke(
                edge,
                with: .color(borderColor),
                style: StrokeStyle(lineWidth: Metrics.hairline)
            )
        }
    }

    private func drawMilkyWayBand(in context: inout GraphicsContext, size: CGSize) {
        guard let segment = model.milkyWaySegment else { return }
        let rect = CGRect(
            x: segment.start * size.width,
            y: 0,
            width: max((segment.end - segment.start) * size.width, 0),
            height: Metrics.bandHeight
        )
        context.fill(Path(rect), with: .color(Metrics.milkyWayColor))

        // 銀河中心がもっとも高くなる時刻を、バンドの下に小さな三角で示す。
        let peakX = segment.peak * size.width
        let half = Metrics.peakMarkerHalfWidth
        var marker = Path()
        marker.move(to: CGPoint(x: peakX - half, y: Metrics.bandHeight))
        marker.addLine(to: CGPoint(x: peakX + half, y: Metrics.bandHeight))
        marker.addLine(to: CGPoint(x: peakX, y: Metrics.bandHeight + Metrics.peakMarkerHeight))
        marker.closeSubpath()
        context.fill(marker, with: .color(Metrics.milkyWayColor))
    }

    /// 時間別サンプルをその時刻の前後の矩形に割り付け、雲量を濃さで表す。予報の無い時間帯は塗らない。
    private func drawCloudStrip(in context: inout GraphicsContext, size: CGSize) {
        for segment in model.cloudSegments {
            let rect = CGRect(
                x: segment.start * size.width,
                y: size.height - Metrics.bandHeight,
                width: max((segment.end - segment.start) * size.width, 0),
                height: Metrics.bandHeight
            )
            let color: Color = segment.precipitationMM > 0 ? Metrics.precipitationColor : cloudColor
            context.fill(
                Path(rect),
                with: .color(color.opacity(min(max(segment.cloudCoverPercent / 100, 0), 1)))
            )
        }
    }

    // MARK: - Legend

    @ViewBuilder
    private var legend: some View {
        if isAccessibilitySize {
            // 大きな文字では 1 行に収まらないので縦に並べ、折り返しも許す。
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                ForEach(legendItems) { item in
                    legendLabel(item)
                }
            }
            .font(.caption)
            .foregroundStyle(secondaryColor)
        } else {
            // 1 行に収まらない幅では、項目を縦に積まず、収まる分だけ並べて次の行へ送る。
            LegendFlowLayout(horizontalSpacing: Spacing.xs, verticalSpacing: Spacing.xxs) {
                ForEach(legendItems) { item in
                    legendLabel(item)
                }
            }
            .font(.caption)
            .foregroundStyle(secondaryColor)
            .lineLimit(1)
        }
    }

    /// 帯のどの色が何を表すかを示すため、文言の前に帯と同じ色の見本を付ける。
    private func legendLabel(_ item: LegendItem) -> some View {
        HStack(spacing: Spacing.xxs) {
            legendSwatch(item.kind)
                .frame(width: Metrics.swatchWidth, height: Metrics.swatchHeight)
            Text(item.text)
        }
    }

    @ViewBuilder
    private func legendSwatch(_ kind: LegendItem.Kind) -> some View {
        let shape = RoundedRectangle(cornerRadius: Metrics.swatchCornerRadius, style: .continuous)
        switch kind {
        case .dark:
            shape.fill(Metrics.darkFill)
                .overlay { shape.strokeBorder(swatchBorderColor, lineWidth: Metrics.hairline) }
        case .milkyWay:
            shape.fill(Metrics.milkyWayColor)
                .overlay { shape.strokeBorder(swatchBorderColor, lineWidth: Metrics.hairline) }
        case .cloud:
            shape.fill(cloudColor.opacity(Metrics.cloudSwatchOpacity))
        case .precipitation:
            shape.fill(Metrics.precipitationColor)
        case .twilight:
            // 帯と同じ斜線にして、凡例と帯の対応を見た目でたどれるようにする。
            Canvas { context, size in
                let rect = CGRect(origin: .zero, size: size)
                context.fill(Path(rect), with: .color(twilightFill))
                drawHatching(in: context, rect: rect)
            }
            .clipShape(shape)
            .overlay { shape.strokeBorder(swatchBorderColor, lineWidth: Metrics.hairline) }
        }
    }

    private struct LegendItem: Identifiable {
        enum Kind { case dark, milkyWay, cloud, precipitation, twilight }
        let kind: Kind
        let text: String
        var id: Kind { kind }
    }

    private var legendItems: [LegendItem] {
        var items: [LegendItem] = []
        if let range = model.darkRangeText {
            items.append(LegendItem(kind: .dark, text: L10n.format("暗夜 %@（%@）", range, model.darkHoursText)))
        }
        if let milkyWay = model.milkyWayRangeText {
            items.append(LegendItem(kind: .milkyWay, text: L10n.format("天の川 %@", milkyWay)))
        }
        if let average = Self.averageCloudPercent(samples: model.cloudSamples) {
            items.append(LegendItem(kind: .cloud, text: L10n.format("雲 %@", L10n.percent(average))))
        }
        // 雨や雪の時間帯は雲の帯が青に変わる。色の意味を凡例でも示す。
        if model.hasPrecipitation {
            items.append(LegendItem(kind: .precipitation, text: L10n.tr("降水")))
        }
        if !model.twilightSegments.isEmpty {
            items.append(LegendItem(kind: .twilight, text: L10n.tr("薄明")))
        }
        return items
    }

    /// 時間別サンプルの平均雲量。サンプルが無ければ nil。
    static func averageCloudPercent(
        samples: [(fraction: Double, cloudCoverPercent: Double, precipitationMM: Double)]
    ) -> Double? {
        guard !samples.isEmpty else { return nil }
        let total = samples.reduce(0) { $0 + $1.cloudCoverPercent }
        return total / Double(samples.count)
    }

    // MARK: - Style

    private var secondaryColor: Color {
        switch style {
        case .onSky:     return .white.opacity(0.82)
        case .onSurface: return .secondary
        }
    }

    private var borderColor: Color {
        switch style {
        case .onSky:     return .white.opacity(0.22)
        case .onSurface: return .primary.opacity(0.12)
        }
    }

    /// 濃紺・藍の見本が空のグラデーションやカード面に溶け込まないよう、細い縁を付ける。
    private var swatchBorderColor: Color {
        switch style {
        case .onSky:     return .white.opacity(0.6)
        case .onSurface: return .primary.opacity(0.3)
        }
    }

    private var twilightFill: Color {
        switch style {
        case .onSky:     return .white.opacity(0.12)
        case .onSurface: return .primary.opacity(0.06)
        }
    }

    private var twilightStripe: Color {
        switch style {
        case .onSky:     return .white.opacity(0.18)
        case .onSurface: return .primary.opacity(0.12)
        }
    }

    private var cloudColor: Color {
        switch style {
        case .onSky:     return .white
        case .onSurface: return .secondary
        }
    }

    private var currentTimeColor: Color {
        switch style {
        case .onSky:     return .white
        case .onSurface: return .accentColor
        }
    }

    // MARK: - Accessibility

    private var accessibilityLabel: String {
        // 暗い時間が無い夜は「暗夜 暗い時間なし」と重ねず、そのまま伝える。
        var parts = [
            model.darkRangeText.map { L10n.format("暗夜 %@", $0) } ?? L10n.tr("暗い時間なし")
        ]
        if let milkyWay = model.milkyWayRangeText {
            parts.append(L10n.format("天の川 %@", milkyWay))
        }
        if let average = Self.averageCloudPercent(samples: model.cloudSamples) {
            parts.append(L10n.format("雲 %@", L10n.percent(average)))
        }
        if model.hasPrecipitation {
            parts.append(L10n.tr("降水の見込みあり"))
        }
        let separator = L10n.tr("reason.separator")
        return L10n.tr("夜のタイムライン") + separator + parts.joined(separator: separator)
    }

    private enum Metrics {
        static let trackHeight: CGFloat = 40
        static let tickRowHeight: CGFloat = 14
        static let tickSlotWidth: CGFloat = 44
        static let rowSpacing: CGFloat = 6
        static let swatchWidth: CGFloat = 12
        static let swatchHeight: CGFloat = 8
        static let swatchCornerRadius: CGFloat = 2
        static let cloudSwatchOpacity: Double = 0.7
        static let precipitationColor = Color.blue
        static let bandHeight: CGFloat = 6
        static let hairline: CGFloat = 1
        static let hatchingSpacing: CGFloat = 8
        static let currentTimeLineWidth: CGFloat = 2
        static let currentTimeDotRadius: CGFloat = 3
        static let peakMarkerHalfWidth: CGFloat = 4
        static let peakMarkerHeight: CGFloat = 4
        /// 天文薄明が終わった時間帯。星図の夜空と同系の濃紺。
        static let darkFill = Color(red: 0.04, green: 0.07, blue: 0.19)
        /// 天の川バンド。要約カードのアクセントと合わせる。
        static let milkyWayColor = Color.indigo.opacity(0.9)
    }
}

/// 凡例の項目を左から並べ、幅を超える項目から次の行へ送るレイアウト。
private struct LegendFlowLayout: SwiftUI.Layout {
    let horizontalSpacing: CGFloat
    let verticalSpacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: LayoutSubviews, cache: inout Void) -> CGSize {
        let rows = arrange(subviews: subviews, maxWidth: proposal.width ?? .infinity)
        return CGSize(width: rows.width, height: rows.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: LayoutSubviews, cache: inout Void) {
        let rows = arrange(subviews: subviews, maxWidth: bounds.width)
        for (subview, origin) in zip(subviews, rows.origins) {
            subview.place(
                at: CGPoint(x: bounds.minX + origin.x, y: bounds.minY + origin.y),
                proposal: ProposedViewSize(width: bounds.width, height: nil)
            )
        }
    }

    private func arrange(subviews: LayoutSubviews, maxWidth: CGFloat) -> (origins: [CGPoint], width: CGFloat, height: CGFloat) {
        var origins: [CGPoint] = []
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var usedWidth: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > maxWidth {
                x = 0
                y += rowHeight + verticalSpacing
                rowHeight = 0
            }
            origins.append(CGPoint(x: x, y: y))
            x += size.width + horizontalSpacing
            rowHeight = max(rowHeight, size.height)
            usedWidth = max(usedWidth, x - horizontalSpacing)
        }
        return (origins, usedWidth, y + rowHeight)
    }
}

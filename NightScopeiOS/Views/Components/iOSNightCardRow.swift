import SwiftUI

/// 9日予報の 1 行分を表示するカード。
/// 日付・雲量・星空指数・薄明開始を固定幅の列に並べ、行をまたいで数値が縦に揃うようにする。
struct iOSNightCardRow: View {
    let night: NightSummary
    let index: StarGazingIndex?
    let weather: DayWeatherSummary?
    let isReliableWeather: Bool
    let hasPartialWeather: Bool
    let isForecastOutOfRange: Bool
    let hasWeatherLoadError: Bool
    let isSelected: Bool
    /// true のとき時間別の雲量ストリップを行の下に開く。
    var showsHourlyStrip: Bool = false
    /// アプリ全体の「今夜」にあたる観測日。nil なら暦日の今日で「今夜」「明夜」を判定する。
    var currentObservationDate: Date? = nil
    /// 渡すと、行の下に「詳細を見る」ボタンを出す（開いた行だけに渡す）。
    var onShowDetail: (() -> Void)? = nil
    /// 渡すと、行全体を押して夜を選べるようにし、押している間は行を沈ませる（未選択の行だけに渡す）。
    var onSelect: (() -> Void)? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// 列幅は既定の文字サイズで決めた値を Dynamic Type に合わせて広げる。
    @ScaledMetric(relativeTo: .subheadline) private var dateColumnWidth = IOSDesignTokens.NightRow.dateColumnWidth
    @ScaledMetric(relativeTo: .subheadline) private var cloudColumnWidth = IOSDesignTokens.NightRow.cloudColumnWidth
    @ScaledMetric(relativeTo: .footnote) private var trailingColumnWidth = IOSDesignTokens.NightRow.trailingColumnWidth

    /// 大きな文字サイズでは列幅を広げても 4 列が 1 行に収まらないため、2 段組みに切り替える。
    private var usesStackedLayout: Bool {
        dynamicTypeSize >= IOSDesignTokens.NightRow.stackedLayoutMinimumTypeSize
    }

    private var presentation: ForecastCardPresentation {
        ForecastCardPresentation(
            night: night,
            weather: weather,
            timeZone: night.timeZone,
            isReliableWeather: isReliableWeather,
            hasPartialWeather: hasPartialWeather,
            isForecastOutOfRange: isForecastOutOfRange,
            hasWeatherLoadError: hasWeatherLoadError,
            currentObservationDate: currentObservationDate
        )
    }

    private var stripHours: [HourlyWeather]? {
        guard showsHourlyStrip, let hours = weather?.nighttimeHours, !hours.isEmpty else { return nil }
        return hours
    }

    private var cardShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: Layout.cardCornerRadius, style: .continuous)
    }

    var body: some View {
        // 行そのものをボタンにして押下の手応えを出す。「詳細を見る」はボタンの入れ子を避けるため、
        // カードの中には同じ大きさの場所だけを取り、実体は上に重ねる。
        Button(action: onSelect ?? {}) {
            card
        }
        .buttonStyle(iOSPressableCardButtonStyle(isPressable: onSelect != nil))
        .overlay(alignment: .bottomTrailing) {
            if let onShowDetail {
                detailButton(action: onShowDetail)
                    .padding(.horizontal, IOSDesignTokens.NightRow.cardHorizontalPadding)
                    .padding(.vertical, IOSDesignTokens.NightRow.cardVerticalPadding)
            }
        }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: IOSDesignTokens.NightRow.contentSpacing) {
            mainRow
            if let hours = stripHours {
                hourlyStrip(hours)
            }
            if onShowDetail != nil {
                expandedFooter
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, IOSDesignTokens.NightRow.cardHorizontalPadding)
        .padding(.vertical, IOSDesignTokens.NightRow.cardVerticalPadding)
        .frame(
            maxWidth: .infinity,
            minHeight: IOSDesignTokens.NightRow.cardMinHeight,
            alignment: .center
        )
        // 選択色はカード面より上・本文より下に重なるよう、cardSurface より内側で敷く。
        .background(
            cardShape.fill(
                Color.accentColor.opacity(isSelected ? IOSDesignTokens.NightRow.selectionTintOpacity : 0)
            )
        )
        .cardSurface()
        .overlay(
            cardShape.stroke(
                isSelected ? Color.accentColor : Color.clear,
                lineWidth: IOSDesignTokens.NightRow.selectionBorderWidth
            )
        )
        .animation(reduceMotion ? nil : .standard, value: showsHourlyStrip)
        .animation(reduceMotion ? nil : .standard, value: onShowDetail != nil)
    }

    // MARK: - Expanded Footer

    /// 開いた行の最下段。左に帯の色の凡例、右に「詳細を見る」を並べ、帯の下に余白だけが残らないようにする。
    private var expandedFooter: some View {
        HStack(spacing: Spacing.xs) {
            if let hours = stripHours {
                hourlyLegend(hasPrecipitation: hours.contains { $0.precipitationMM > 0 })
            }
            Spacer(minLength: 0)
            // 実体は body の overlay に重ねる。ここでは同じ大きさの場所だけを確保する。
            detailButton(action: {})
                .hidden()
                .accessibilityHidden(true)
        }
    }

    /// 帯の色の意味を文字でも示す（色だけに頼らない）。
    private func hourlyLegend(hasPrecipitation: Bool) -> some View {
        HStack(spacing: Spacing.xs) {
            legendItem(color: .secondary, title: L10n.tr("雲量"))
            if hasPrecipitation {
                legendItem(color: .blue, title: L10n.tr("降水"))
            }
        }
        .font(.caption2)
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .accessibilityHidden(true)
    }

    private func legendItem(color: Color, title: String) -> some View {
        HStack(spacing: IOSDesignTokens.NightRow.metadataIconSpacing) {
            RoundedRectangle(cornerRadius: IOSDesignTokens.NightRow.tierSquareCornerRadius, style: .continuous)
                .fill(color)
                .frame(
                    width: IOSDesignTokens.NightRow.legendSwatchSize,
                    height: IOSDesignTokens.NightRow.legendSwatchSize
                )
            Text(title)
        }
    }

    // MARK: - Detail Button

    /// 開いた行から空模様タブの詳細へ進むボタン。見た目は小さなカプセル、当たり判定は 44pt。
    private func detailButton(action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: IOSDesignTokens.NightRow.metadataIconSpacing) {
                Text(L10n.tr("詳細を見る"))
                Image(systemName: AppIcons.Controls.chevronRight)
                    .font(.caption2.weight(.semibold))
                    .accessibilityHidden(true)
            }
            .font(.footnote.weight(.semibold))
            .foregroundStyle(Color.accentColor)
            .lineLimit(1)
            .padding(.horizontal, Spacing.xs)
            .padding(.vertical, Spacing.xxs)
            .background(
                Color.accentColor.opacity(IOSDesignTokens.Forecast.calloutTintOpacity),
                in: Capsule()
            )
            .frame(minHeight: IOSDesignTokens.minimumTapTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // 当たり判定は 44pt のまま、行の高さはカプセルの見た目ぶんだけにする。
        .padding(.vertical, -IOSDesignTokens.NightRow.detailButtonHitSlop)
    }

    // MARK: - Main Row

    @ViewBuilder
    private var mainRow: some View {
        if usesStackedLayout {
            VStack(alignment: .leading, spacing: IOSDesignTokens.NightRow.contentSpacing) {
                HStack(alignment: .firstTextBaseline, spacing: Spacing.xs) {
                    dateColumn
                    Spacer(minLength: Spacing.xs)
                    trailingColumn
                }
                HStack(alignment: .center, spacing: Spacing.sm) {
                    cloudColumn
                    indexColumn
                }
            }
        } else {
            HStack(alignment: .center, spacing: Spacing.xs) {
                dateColumn
                cloudColumn
                indexColumn
                trailingColumn
            }
        }
    }

    private var dateColumn: some View {
        // 見えない幅取り用の文字を同じ ZStack に入れ、列の幅をそれに合わせる。
        ZStack(alignment: .leading) {
            if !usesStackedLayout {
                dateColumnSizingTexts
            }
            dateColumnContent
        }
        .frame(minWidth: usesStackedLayout ? nil : dateColumnWidth, alignment: .leading)
        .fixedSize(horizontal: true, vertical: false)
    }

    private var dateColumnContent: some View {
        VStack(alignment: .leading, spacing: IOSDesignTokens.NightRow.tightLineSpacing) {
            Text(presentation.shortDateLabel)
                .font(Self.dateFont)
                .lineLimit(1)
            if let label = presentation.relativeNightLabel {
                Text(label)
                    .font(Self.relativeNightFont)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }

    /// 日付列の幅を決めるための見えない文字。
    /// 曜日の表記が長い言語では既定の列幅に収まらず省略されるため、列を内容に合わせて広げる。
    /// どの行も同じ幅になるよう、行ごとの文字ではなく「いちばん長くなりうる表記」で幅を取る。
    private var dateColumnSizingTexts: some View {
        ZStack(alignment: .leading) {
            ForEach(Self.widestDateLabelCandidates(timeZone: night.timeZone), id: \.self) { label in
                Text(label).font(Self.dateFont)
            }
            Text(L10n.tr("今夜")).font(Self.relativeNightFont)
            Text(L10n.tr("明夜")).font(Self.relativeNightFont)
        }
        .lineLimit(1)
        .fixedSize()
        .hidden()
        .accessibilityHidden(true)
    }

    private static let dateFont = Font.subheadline.weight(.semibold).monospacedDigit()
    private static let relativeNightFont = Font.caption2

    /// 7 つの曜日すべての短縮日付。数字は等幅なので、月・日とも 2 桁の週で曜日を一巡させれば最大幅が得られる。
    /// 行の日付から作ると月をまたぐ一覧で行ごとに幅が変わるため、固定の週（12 月 22〜28 日）を使う。
    private static func widestDateLabelCandidates(timeZone: TimeZone) -> [String] {
        let calendar = ObservationTimeZone.gregorianCalendar(timeZone: timeZone)
        let formatter = FormatterFactory.localizedDate(template: ForecastCardPresentation.shortDateTemplate(), timeZone: timeZone)
        return (22...28).compactMap { day in
            calendar.date(from: DateComponents(year: 2025, month: 12, day: day, hour: 12))
                .map(formatter.string(from:))
        }
    }

    private var cloudColumn: some View {
        HStack(spacing: IOSDesignTokens.NightRow.metadataIconSpacing) {
            Image(systemName: AppIcons.Weather.cloud)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text(presentation.cloudCoverText)
                .font(.subheadline.monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(IOSDesignTokens.NightRow.metadataMinimumScaleFactor)
        }
        .frame(width: usesStackedLayout ? nil : cloudColumnWidth, alignment: .leading)
    }

    @ViewBuilder
    private var indexColumn: some View {
        HStack(spacing: IOSDesignTokens.NightRow.contentSpacing) {
            if let index {
                // 幅の狭い端末や長い訳語では横並びに収まらないため、その行だけ評価名をスクエアの下へ回す。
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: IOSDesignTokens.NightRow.contentSpacing) {
                        tierSquares(for: index)
                        tierLabel(for: index)
                    }
                    VStack(alignment: .leading, spacing: IOSDesignTokens.NightRow.tightLineSpacing) {
                        tierSquares(for: index)
                        tierLabel(for: index)
                            .minimumScaleFactor(IOSDesignTokens.NightRow.metadataMinimumScaleFactor)
                    }
                }
            } else {
                Text(Placeholder.dash)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func tierLabel(for index: StarGazingIndex) -> some View {
        Text(index.label)
            .font(.footnote.weight(.semibold))
            .foregroundStyle(index.tier.color)
            .lineLimit(1)
    }

    private func tierSquares(for index: StarGazingIndex) -> some View {
        HStack(spacing: IOSDesignTokens.NightRow.tierSquareSpacing) {
            ForEach(0..<IOSDesignTokens.NightRow.tierSquareCount, id: \.self) { position in
                RoundedRectangle(
                    cornerRadius: IOSDesignTokens.NightRow.tierSquareCornerRadius,
                    style: .continuous
                )
                .fill(
                    position < index.starCount
                    ? AnyShapeStyle(index.tier.color)
                    : AnyShapeStyle(HierarchicalShapeStyle.quaternary)
                )
                .frame(
                    width: IOSDesignTokens.NightRow.tierSquareSize,
                    height: IOSDesignTokens.NightRow.tierSquareSize
                )
            }
        }
        .accessibilityHidden(true)
    }

    private var trailingColumn: some View {
        VStack(alignment: .trailing, spacing: IOSDesignTokens.NightRow.tightLineSpacing) {
            // 時刻だけでは何の時刻か分からないため、暗夜の始まりを表す記号を添える（雲量列の雲と同じ流儀）。
            HStack(spacing: IOSDesignTokens.NightRow.metadataIconSpacing) {
                Image(systemName: AppIcons.Astronomy.moonStars)
                    .font(.caption2)
                    .accessibilityHidden(true)
                Text(presentation.darkStartText ?? Placeholder.dash)
                    .font(.footnote.monospacedDigit())
            }
            .foregroundStyle(.secondary)
            .lineLimit(1)
            if let detailText = presentation.weatherDetailText {
                // 夜間の最高/最低気温は天気ラベルの後ろに添え、行数を増やさない。
                // 92pt 列に縮小込みで収めるため、区切りは「 ・ 」ではなく空白 1 つにする
                Text([detailText, presentation.temperatureRangeText].compactMap { $0 }.joined(separator: " "))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(IOSDesignTokens.NightRow.metadataMinimumScaleFactor)
            }
        }
        .frame(width: usesStackedLayout ? nil : trailingColumnWidth, alignment: .trailing)
    }

    // MARK: - Hourly Strip

    /// 選択中の夜だけ、1 時間ごとの雲量を帯で示す。
    /// 濃さ＝雲量、青み＝降水ありとし、両端と日付が変わる位置に時刻を添えて帯の範囲を読めるようにする。
    private func hourlyStrip(_ hours: [HourlyWeather]) -> some View {
        let stripShape = RoundedRectangle(
            cornerRadius: IOSDesignTokens.NightRow.hourlyStripCornerRadius,
            style: .continuous
        )

        return VStack(alignment: .leading, spacing: IOSDesignTokens.NightRow.tightLineSpacing) {
            // 1 時間ごとの区切りが読めるよう、マスの間に細い隙間を空ける。
            HStack(spacing: IOSDesignTokens.NightRow.hourlyStripCellSpacing) {
                ForEach(hours.indices, id: \.self) { position in
                    Rectangle()
                        // 快晴の時間帯は帯が透明になるため、下にトラックを敷いて「帯はあるが雲が無い」と読めるようにする。
                        .fill(.quaternary)
                        .overlay(hourColor(hours[position]))
                        .frame(maxWidth: .infinity)
                }
            }
            .frame(height: IOSDesignTokens.NightRow.hourlyStripHeight)
            .clipShape(stripShape)

            hourlyAxisLabels(hours)
        }
        .accessibilityHidden(true)
    }

    /// 帯の下の時刻。両端に加え、日付が変わる 0 時が両端から離れていればその位置にも出す。
    @ViewBuilder
    private func hourlyAxisLabels(_ hours: [HourlyWeather]) -> some View {
        if let first = hours.first, let last = hours.last {
            HStack(spacing: 0) {
                Text(first.date.nightTimeString(timeZone: night.timeZone))
                Spacer(minLength: 0)
                Text(last.date.nightTimeString(timeZone: night.timeZone))
            }
            .overlay {
                if let midnightIndex = Self.midnightLabelIndex(in: hours, timeZone: night.timeZone) {
                    // 帯と同じ等分割の中で、0 時のマスの左端に時刻を置く。
                    HStack(spacing: IOSDesignTokens.NightRow.hourlyStripCellSpacing) {
                        ForEach(hours.indices, id: \.self) { position in
                            Color.clear
                                .frame(maxWidth: .infinity)
                                .overlay(alignment: .leading) {
                                    if position == midnightIndex {
                                        Text(hours[position].date.nightTimeString(timeZone: night.timeZone))
                                            .fixedSize()
                                    }
                                }
                        }
                    }
                }
            }
            .font(.caption2.monospacedDigit())
            .foregroundStyle(.secondary)
            .lineLimit(1)
        }
    }

    /// 0 時のマスの位置。両端の時刻と重なる位置（帯の両端 4 分の 1）にあるときは nil。
    static func midnightLabelIndex(in hours: [HourlyWeather], timeZone: TimeZone) -> Int? {
        let calendar = ObservationTimeZone.gregorianCalendar(timeZone: timeZone)
        guard let index = hours.firstIndex(where: { calendar.component(.hour, from: $0.date) == 0 }) else {
            return nil
        }
        let lowerBound = hours.count / 4
        let upperBound = hours.count - hours.count / 4
        return (lowerBound...upperBound).contains(index) && lowerBound > 0 ? index : nil
    }

    private func hourColor(_ hour: HourlyWeather) -> Color {
        let fraction = min(max(hour.cloudCoverPercent / 100, 0), 1)
        guard fraction > 0 else { return .clear }
        let base: Color = hour.precipitationMM > 0 ? .blue : .secondary
        return base.opacity(max(fraction, IOSDesignTokens.NightRow.hourlyStripMinimumOpacity))
    }

    /// 時間別雲量の帯と同じ内容を文章にする（VoiceOver 用）。時間別データが無ければ nil。
    static func hourlySummaryText(for hours: [HourlyWeather]) -> String? {
        let cloudCovers = hours.map(\.cloudCoverPercent)
        guard let lowest = cloudCovers.min(), let highest = cloudCovers.max() else { return nil }
        let lowestPercent = Int(lowest.rounded())
        let highestPercent = Int(highest.rounded())
        // 最小と最大が同じ夜は「30〜30%」にならないよう、値を 1 つだけ読み上げる。
        let rangeText = lowestPercent == highestPercent
            ? L10n.format("夜間の雲量 %d%%", lowestPercent)
            : L10n.format("夜間の雲量 %d〜%d%%", lowestPercent, highestPercent)
        guard hours.contains(where: { $0.precipitationMM > 0 }) else { return rangeText }
        return [rangeText, L10n.tr("降水の見込みあり")].joined(separator: "、")
    }
}

/// カード状の行を押している間、わずかに沈ませて押下の手応えを出すボタンスタイル。
struct iOSPressableCardButtonStyle: ButtonStyle {
    /// false のときは押しても見た目を変えない（すでに開いている行など、押しても何も起きない場合）。
    var isPressable = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        let isPressed = isPressable && configuration.isPressed
        configuration.label
            .scaleEffect(isPressed ? IOSDesignTokens.Forecast.pressedScale : 1)
            .opacity(isPressed ? IOSDesignTokens.Forecast.pressedOpacity : 1)
            .animation(
                reduceMotion ? .none : .spring(duration: IOSDesignTokens.Forecast.pressAnimationDuration),
                value: isPressed
            )
    }
}

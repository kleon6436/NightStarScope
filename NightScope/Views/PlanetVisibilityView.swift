import SwiftUI
import CoreLocation
#if os(iOS)
import Charts
#endif

// MARK: - PlanetVisibilityView

/// 今夜の惑星可視情報セクション（macOS / iOS 共通）。
struct PlanetVisibilityView: View {
    let selectedDate: Date
    let location: CLLocationCoordinate2D
    let timeZone: TimeZone
    /// 選択中の夜が「今夜」か。false のときは見出しに「今夜」を使わない。
    var isTonight: Bool = true

    var body: some View {
        PlanetVisibilityContent(
            selectedDate: selectedDate,
            location: location,
            timeZone: timeZone,
            isTonight: isTonight
        )
            // 出・南中・没の時刻を横に並べる表のため、これ以上大きくすると 2 段組みでも収まらない。
            // 内側の @ScaledMetric にも上限を効かせるため、中身全体の外側で指定する。
            .dynamicTypeSize(...PlanetStyle.maximumTypeSize)
    }
}

private struct PlanetVisibilityContent: View {
    let selectedDate: Date
    let location: CLLocationCoordinate2D
    let timeZone: TimeZone
    let isTonight: Bool

    @State private var summaries: [PlanetNightSummary] = []
    @State private var isLoading = true
    @ScaledMetric(relativeTo: .subheadline) private var rowHeight: CGFloat = PlanetStyle.rowHeight

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            sectionHeader
            if isLoading {
                loadingCard
            } else {
                planetsCard
            }
        }
        .task(id: taskID) {
            // 計算は一瞬で終わるため、日付や地点を変えるたびにスピナーへ差し替えるとカードが点滅する。
            // スピナーは初回だけにして、再計算中は前の結果を出したままにする。
            // Sendable 境界を越えるため値をローカルにコピー
            let capturedDate     = selectedDate
            let capturedLocation = location
            let capturedTimeZone = timeZone
            let result = await Task.detached(priority: .userInitiated) {
                MilkyWayCalculator.planetNightSummaries(
                    date: capturedDate,
                    location: capturedLocation,
                    timeZone: capturedTimeZone
                )
            }.value
            // .task(id:) の取り消しは detached タスクへ伝わらないため、
            // 入力が変わった後に古い結果で上書きしないよう確認する。
            // 取り消された場合は次の実行が結果を入れる。
            guard !Task.isCancelled else { return }
            summaries = result
            isLoading = false
        }
    }

    // MARK: - Private Subviews

    private var sectionHeader: some View {
        // 見出しと日付が 1 行に並ばない文字サイズでは、日付を見出しの下へ回す。
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline) {
                sectionTitle
                Spacer()
                sectionCaption
            }
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                sectionTitle
                sectionCaption
            }
        }
    }

    private var sectionTitle: some View {
        Text(L10n.tr(isTonight ? "今夜の惑星" : "この夜の惑星"))
            .font(.title3.bold())
    }

    private var sectionCaption: some View {
        Text(nightDateLabel)
            .font(.caption)
            .foregroundStyle(.secondary)
    }

    private var planetsCard: some View {
        VStack(spacing: 0) {
            PlanetColumnHeader()
            Divider()
                .padding(.horizontal, Spacing.xs)
            ForEach(summaries) { summary in
                PlanetRow(summary: summary, timeZone: timeZone, isTonight: isTonight)
                    .frame(minHeight: rowHeight)
                if summary.id != summaries.last?.id {
                    Divider()
                        .opacity(0.4)
                        .padding(.horizontal, Spacing.xs)
                }
            }
        }
        .padding(.vertical, Spacing.xs)
        .cardSurface()
    }

    private var loadingCard: some View {
        HStack {
            Spacer()
            ProgressView()
            Spacer()
        }
        .frame(height: rowHeight * 5 + Spacing.xs * 2)
        .cardSurface()
    }

    // MARK: - Helpers

    /// 再計算を起動するキー。日付・緯度・経度・タイムゾーンが変わったら変化する。
    private var taskID: String {
        "\(selectedDate.timeIntervalSinceReferenceDate)-\(location.latitude)-\(location.longitude)-\(timeZone.identifier)"
    }

    private var nightDateLabel: String {
        DateFormatters.monthDayString(from: selectedDate, timeZone: timeZone)
    }
}

// MARK: - PlanetColumnHeader

/// 出・南中・没・高度の列見出し。行の記号（↑ ▲ ↓）の意味もここで示す。
private struct PlanetColumnHeader: View {
    @ScaledMetric(relativeTo: .subheadline) private var timeWidth: CGFloat = PlanetStyle.timeWidth
    @ScaledMetric(relativeTo: .subheadline) private var altWidth: CGFloat = PlanetStyle.altWidth

    var body: some View {
        // 行が 2 段組みになる文字サイズでは列がそろわないため、記号の凡例として 1 行に並べる。
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Spacing.xs) {
                Spacer()
                timeHeading(symbol: PlanetStyle.riseSymbol, title: "出")
                timeHeading(symbol: PlanetStyle.transitSymbol, title: "南中")
                timeHeading(symbol: PlanetStyle.setSymbol, title: "没")
                Text(L10n.tr("最大高度"))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .frame(width: altWidth, alignment: .trailing)
            }
            HStack(spacing: Spacing.xs) {
                heading(symbol: PlanetStyle.riseSymbol, title: "出")
                heading(symbol: PlanetStyle.transitSymbol, title: "南中")
                heading(symbol: PlanetStyle.setSymbol, title: "没")
                Spacer(minLength: 0)
            }
        }
        .font(.caption2)
        .foregroundStyle(.secondary)
        .padding(.horizontal, Spacing.xs)
        .padding(.bottom, Spacing.xxs)
        // 各行の読み上げに項目名が入っているため、見出しは読み上げない。
        .accessibilityHidden(true)
    }

    private func timeHeading(symbol: String, title: String) -> some View {
        heading(symbol: symbol, title: title)
            .frame(width: timeWidth, alignment: .leading)
    }

    private func heading(symbol: String, title: String) -> some View {
        Text(verbatim: "\(symbol) \(L10n.tr(title))")
            .lineLimit(1)
            .minimumScaleFactor(0.7)
    }
}

// MARK: - PlanetRow

private struct PlanetRow: View {
    let summary: PlanetNightSummary
    let timeZone: TimeZone
    let isTonight: Bool

    @State private var isHovered = false
    @ScaledMetric(relativeTo: .callout) private var nameWidth: CGFloat = PlanetStyle.nameWidth
    @ScaledMetric(relativeTo: .subheadline) private var timeWidth: CGFloat = PlanetStyle.timeWidth
    @ScaledMetric(relativeTo: .subheadline) private var altWidth: CGFloat = PlanetStyle.altWidth
    @ScaledMetric(relativeTo: .callout) private var difficultyIconSize: CGFloat = PlanetStyle.difficultyIconSize

    var body: some View {
        // 1 行に収まらない文字サイズでは、名前と高度の行・時刻の行の 2 段に分ける。
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Spacing.xs) {
                nameLabel
                Spacer()
                timeEntries
                altitudeText
            }
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                HStack(spacing: Spacing.xs) {
                    nameLabel
                    Spacer()
                    altitudeText
                }
                HStack(spacing: Spacing.xs) {
                    Spacer()
                    timeEntries
                }
            }
            .padding(.vertical, Spacing.xxs)
        }
        .padding(.horizontal, Spacing.xs)
        .contentShape(Rectangle())
        .background(isHovered ? Color.primary.opacity(0.06) : Color.clear)
        .detailPopoverOrTapSheet(isHovered: $isHovered) {
            detailPopover
        } sheet: {
            PlanetDetailSheet(summary: summary, timeZone: timeZone)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityDescription)
        .accessibilityAddTraits(.isButton)
    }

    // MARK: Components

    private var nameLabel: some View {
        HStack(spacing: Spacing.xs) {
            Image(systemName: summary.observationDifficulty.systemImage)
                .font(.system(size: difficultyIconSize))
                .foregroundStyle(summary.observationDifficulty.color)
                .opacity(summary.isVisibleTonight ? 1 : PlanetStyle.hiddenPlanetIconOpacity)
            Text(summary.localizedName)
                .font(.callout)
                .foregroundStyle(summary.isVisibleTonight ? .primary : .secondary)
                .lineLimit(1)
                // 幅を固定すると "Mercury" のような長い名前が省略されるため、最小幅だけ決めて列をそろえる。
                .fixedSize(horizontal: true, vertical: false)
                .frame(minWidth: nameWidth, alignment: .leading)
        }
    }

    /// 今夜見えない惑星は、薄く描くだけでなく文言でも伝える（色の濃淡だけに頼らない）。
    @ViewBuilder
    private var timeEntries: some View {
        if summary.isVisibleTonight {
            timeEntry(symbol: PlanetStyle.riseSymbol, date: summary.riseTime)
            timeEntry(symbol: PlanetStyle.transitSymbol, date: summary.transitTime)
            timeEntry(symbol: PlanetStyle.setSymbol, date: summary.setTime)
        } else {
            Text(notVisibleText)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
    }

    private var altitudeText: some View {
        Text(altitudeLabel)
            .font(.subheadline.monospacedDigit())
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .frame(width: altWidth, alignment: .trailing)
    }

    private func timeEntry(symbol: String, date: Date?) -> some View {
        HStack(spacing: 2) {
            Text(symbol)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(date.map { $0.nightTimeString(timeZone: timeZone) } ?? Placeholder.dash)
                .font(.subheadline.monospacedDigit())
                .lineLimit(1)
        }
        .frame(width: timeWidth, alignment: .leading)
    }

    // MARK: Detail Popover (macOS)

    private var detailPopover: some View {
        VStack(alignment: .leading, spacing: Spacing.xxs) {
            Text(summary.localizedName)
                .font(.headline)
            HStack(spacing: Spacing.xxs) {
                Image(systemName: "circle.fill")
                    .imageScale(.small)
                    .foregroundStyle(iconColor)
                    .accessibilityHidden(true)
                Text(L10n.format("等級 %.1f", summary.magnitude))
            }
            .font(.subheadline)
            HStack(spacing: Spacing.xxs) {
                Image(systemName: summary.observationDifficulty.systemImage)
                    .foregroundStyle(summary.observationDifficulty.color)
                    .accessibilityHidden(true)
                Text(summary.observationDifficulty.localizedLabel)
            }
            .font(.subheadline)
            Text(L10n.format("最大高度 %.1f°", summary.peakAltitude))
                .font(.footnote)
                .foregroundStyle(.secondary)
            Text(summary.transitAzimuthLabel())
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .padding(Spacing.sm)
        .fixedSize()
    }

    // MARK: Helpers

    private var notVisibleText: String {
        L10n.tr(isTonight ? "今夜は見えません" : "この夜は見えません")
    }

    private var iconColor: Color {
        switch summary.name {
        case "水星": return .gray
        case "金星": return .yellow
        case "火星": return .red
        case "木星": return .orange
        case "土星": return .blue
        default:     return .primary
        }
    }

    private var altitudeLabel: String {
        DisplayFormat.degrees(summary.peakAltitude)
    }

    private var accessibilityDescription: String {
        let rise    = summary.riseTime?.nightTimeString(timeZone: timeZone)    ?? Placeholder.dash
        let transit = summary.transitTime?.nightTimeString(timeZone: timeZone) ?? Placeholder.dash
        let set     = summary.setTime?.nightTimeString(timeZone: timeZone)     ?? Placeholder.dash
        let alt     = L10n.number(summary.peakAltitude, fractionDigits: 1)
        let description = L10n.format("%@、出 %@、南中 %@、没 %@、最大高度 %@度",
                                      summary.localizedName, rise, transit, set, alt)
        guard !summary.isVisibleTonight else { return description }
        return description + L10n.tr("list.separator") + notVisibleText
    }
}

// MARK: - PlanetDetailSheet (iOS)

private struct PlanetDetailSheet: View {
    let summary: PlanetNightSummary
    let timeZone: TimeZone

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: Spacing.sm) {
                Text(summary.localizedName)
                    .font(.title2.bold())
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .padding(.bottom, Spacing.xs)

                VStack(alignment: .leading, spacing: Spacing.xs + Spacing.xxs) {
                    infoRow(
                        label: "出",
                        value: summary.riseTime?.nightTimeString(timeZone: timeZone) ?? Placeholder.dash
                    )
                    infoRow(label: "出 方位", value: summary.riseAzimuthLabel())
                    infoRow(
                        label: "南中",
                        value: summary.transitTime?.nightTimeString(timeZone: timeZone) ?? Placeholder.dash
                    )
                    infoRow(label: "南中 方位", value: summary.transitAzimuthLabel())
                    infoRow(
                        label: "没",
                        value: summary.setTime?.nightTimeString(timeZone: timeZone) ?? Placeholder.dash
                    )
                    infoRow(label: "没 方位", value: summary.setAzimuthLabel())
                    infoRow(label: "最大高度", value: DisplayFormat.degrees(summary.peakAltitude))
                    infoRow(label: "等級",    value: L10n.number(summary.magnitude, fractionDigits: 1))
                    infoRow(label: "観測難易度", value: summary.observationDifficulty.localizedLabel)
                }

#if os(iOS)
                altitudeChart
#endif
            }
            .padding()
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationContentInteraction(.resizes)
    }

#if os(iOS)
    private var altitudeChart: some View {
        Chart {
            ForEach(summary.altitudeSamples, id: \.time) { sample in
                LineMark(
                    x: .value(L10n.tr("時刻"), sample.time),
                    y: .value(L10n.tr("高度"), sample.altitude)
                )
            }
            RuleMark(y: .value(L10n.tr("地平線"), 0.0))
                .foregroundStyle(.secondary)
            RuleMark(y: .value(L10n.tr("観測閾値"), 10.0))
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 2]))
                .foregroundStyle(.orange)
        }
        .chartYScale(domain: .automatic(includesZero: true))
        .chartXAxis {
            AxisMarks(values: .stride(by: .hour, count: 3)) { value in
                AxisGridLine()
                // 12 時間制の地域設定でも、同じシートの出・南中・没と同じ 24 時間表記にそろえる。
                AxisValueLabel {
                    if let date = value.as(Date.self) {
                        Text(verbatim: date.nightTimeString(timeZone: timeZone))
                    }
                }
            }
        }
        // 観測地タイムゾーンを適用して、rise/transit/set 時刻と一致させる
        .environment(\.timeZone, timeZone)
        .frame(height: PlanetStyle.chartHeight)
        .padding(.top, Spacing.xs)
    }
#endif

    private func infoRow(label: String, value: String) -> some View {
        HStack {
            Text(L10n.tr(label))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Spacer()
            Text(value)
                .font(.body.monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
    }
}

extension ObservationDifficulty {
    var color: Color {
        switch self {
        case .nakedEye: return .green
        case .binoculars: return .yellow
        case .telescope: return .orange
        }
    }
}

// MARK: - PlanetStyle

private enum PlanetStyle {
    static let rowHeight: CGFloat = 36
    static let nameWidth: CGFloat = 52
    static let timeWidth: CGFloat = 60
    static let altWidth:  CGFloat = 52
    static let difficultyIconSize: CGFloat = 11
    static let chartHeight: CGFloat = 140
    static let hiddenPlanetIconOpacity: Double = 0.5
    static let riseSymbol = "↑"
    static let transitSymbol = "▲"
    static let setSymbol = "↓"
    /// 2 段組みでも出・南中・没の時刻が 1 行に収まる上限の文字サイズ。
    static let maximumTypeSize: DynamicTypeSize = .accessibility2
}

// MARK: - Preview

#Preview {
    ScrollView {
        PlanetVisibilityView(
            selectedDate: Date(),
            location: CLLocationCoordinate2D(latitude: 35.6762, longitude: 139.6503),
            timeZone: TimeZone(identifier: "Asia/Tokyo")!
        )
        .padding()
    }
    .frame(width: 600, height: 300)
}

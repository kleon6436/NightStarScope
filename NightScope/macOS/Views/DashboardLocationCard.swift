import SwiftUI
import CoreLocation
import AppKit

/// ダッシュボード上で 1 地点分の比較結果を表示するカード。
struct DashboardLocationCard: View {
    let viewModel: DashboardViewModel
    let location: FavoriteLocation
    let dates: [Date]
    let mapSnapshotCache: MapSnapshotCache
    let onSelect: (UUID, Date) -> Void
    /// お気に入りには残したまま、ダッシュボードの比較対象から外す。
    let onRemoveFromDashboard: (UUID) -> Void
    let onDelete: (UUID) -> Void
    @ScaledMetric(relativeTo: .body) private var adaptiveMinimumCellWidth: CGFloat = 42
    @State private var showDeleteAlert = false

    private var firstNightSummary: NightSummary? {
        guard let firstDate = dates.first else { return nil }
        return viewModel.cell(for: location.id, date: firstDate)?.nightSummary
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            header
            Divider()
            dayStrip
            Divider()
            observationWindow
        }
        .contentCard()
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .contextMenu {
            if let firstDate = dates.first {
                Button {
                    onSelect(location.id, firstDate)
                } label: {
                    Label(L10n.tr("メインウィンドウで開く"), systemImage: "macwindow")
                }
            }
            Button {
                onRemoveFromDashboard(location.id)
            } label: {
                Label(L10n.tr("ダッシュボードから外す"), systemImage: "minus.circle")
            }
            Divider()
            Button(role: .destructive) {
                showDeleteAlert = true
            } label: {
                Label(L10n.tr("お気に入りから削除"), systemImage: "trash")
            }
        }
        .alert(L10n.tr("お気に入りから削除しますか？"), isPresented: $showDeleteAlert) {
            Button(L10n.tr("削除"), role: .destructive) {
                onDelete(location.id)
            }
            Button(L10n.tr("キャンセル"), role: .cancel) {}
        } message: {
            Text(L10n.format("%@ をお気に入りから削除し、ダッシュボードからも外します", location.name))
        }
        .accessibilityAction(named: Text(L10n.tr("お気に入りから削除"))) {
            showDeleteAlert = true
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: Spacing.sm) {
                DashboardMapThumbnail(
                    latitude: location.latitude,
                    longitude: location.longitude,
                    mapSnapshotCache: mapSnapshotCache
                )
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: Spacing.xxs) {
                locationNameButton

                Text(
                    DisplayFormat.coordinate(latitude: location.latitude, longitude: location.longitude)
                )
                .font(.caption2)
                .foregroundStyle(.secondary)

                DashboardBortleLabel(
                    bortleClass: firstLoadedBortleClass
                )
            }

            Spacer(minLength: 0)
        }
    }

    /// 地点名。クリックでこの地点の今夜をメインウィンドウに開く（右クリックメニューと同じ操作）。
    private var locationNameButton: some View {
        Button {
            if let firstDate = dates.first {
                onSelect(location.id, firstDate)
            }
        } label: {
            Text(location.name)
                .font(.headline)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(dates.isEmpty)
        .help(L10n.tr("メインウィンドウで開く"))
        .accessibilityHint(L10n.tr("メインウィンドウで開く"))
    }

    private var firstLoadedBortleClass: Double? {
        for date in dates {
            if let value = viewModel.cell(for: location.id, date: date)?.bortleClass {
                return value
            }
        }
        return nil
    }

    private var dayStrip: some View {
        // 天気アイコンの高さは種類で少し違う。上端でそろえ、曜日とスコアの位置が列ごとにずれないようにする。
        let columns = Array(
            repeating: GridItem(.flexible(minimum: adaptiveMinimumCellWidth), spacing: Spacing.xxs, alignment: .top),
            count: max(dates.count, 1)
        )

        return LazyVGrid(columns: columns, spacing: Spacing.xxs) {
            ForEach(Array(dates.enumerated()), id: \.offset) { offset, date in
                DashboardDayColumn(
                    location: location,
                    date: date,
                    isFirstColumn: offset == 0,
                    viewModel: viewModel,
                    columnTimeZone: viewModel.matrix.columnTimeZone,
                    onSelect: onSelect
                )
            }
        }
    }

    private var observationWindow: some View {
        let windowText: String
        if let summary = firstNightSummary, !summary.darkRangeText.isEmpty {
            windowText = summary.darkRangeText
        } else {
            windowText = Placeholder.dash
        }

        return VStack(alignment: .leading, spacing: Spacing.xxs / 2) {
            Text(L10n.tr("今夜の観測ウィンドウ"))
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(windowText)
                .font(.callout.monospacedDigit())
                .lineLimit(1)
                .panelTooltip(windowText)
        }
    }
}

/// 地点の周辺を静的サムネイルで示すマップ画像。
private struct DashboardMapThumbnail: View {
    let latitude: Double
    let longitude: Double
    let mapSnapshotCache: MapSnapshotCache

    @Environment(\.colorScheme) private var colorScheme
    @State private var snapshot: NSImage?
    @State private var didFail = false
    @State private var isLoading = false
    @ScaledMetric(relativeTo: .body) private var thumbSize: CGFloat = 96
    private let spanDegrees = 0.4

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: Layout.smallCornerRadius)
                .fill(Color.secondary.opacity(0.12))

            if let snapshot {
                Image(nsImage: snapshot)
                    .resizable()
                    .scaledToFill()
            } else if isLoading {
                ProgressView()
                    .controlSize(.small)
            } else {
                Image(systemName: "map")
                    .font(.title3)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: thumbSize, height: thumbSize)
        .clipShape(RoundedRectangle(cornerRadius: Layout.smallCornerRadius))
        .overlay(
            RoundedRectangle(cornerRadius: Layout.smallCornerRadius)
                .strokeBorder(Color.secondary.opacity(0.15), lineWidth: 1)
        )
        .panelTooltip(didFail ? L10n.tr("地図サムネイルの取得に失敗しました") : nil)
        .task(id: taskID) {
            await loadSnapshot()
        }
        .accessibilityLabel(L10n.tr("地図サムネイル"))
    }

    private var appearanceName: NSAppearance.Name {
        colorScheme == .dark ? .darkAqua : .aqua
    }

    private var taskID: String {
        "\(latitude.bitPattern)-\(longitude.bitPattern)-\(Int(thumbSize))x\(Int(thumbSize))-\(spanDegrees.bitPattern)-\(appearanceName.rawValue)"
    }

    @MainActor
    private func loadSnapshot() async {
        let requestedTaskID = taskID
        isLoading = true
        didFail = false
        let image = await mapSnapshotCache.snapshot(
            latitude: latitude,
            longitude: longitude,
            sizePoints: CGSize(width: thumbSize, height: thumbSize),
            spanDegrees: spanDegrees,
            appearanceName: appearanceName
        )
        // 生成は共有の非構造化タスクで走るため、SwiftUI がこの task を取り消しても待機は戻ってくる。
        // 取り消された、または条件（座標・外観など）が変わった後の古い画像で上書きしない。
        guard !Task.isCancelled, requestedTaskID == taskID else { return }
        snapshot = image
        didFail = image == nil
        isLoading = false
    }
}

/// 各日付の比較スコアと補助情報を 1 列で示すセル。
private struct DashboardDayColumn: View {
    let location: FavoriteLocation
    let date: Date
    /// 先頭の列（今夜）か。見出しを強調する。
    let isFirstColumn: Bool
    let viewModel: DashboardViewModel
    /// 列の日付（暦日）を作ったタイムゾーン。曜日はこのタイムゾーンの年月日で表す。
    let columnTimeZone: TimeZone
    let onSelect: (UUID, Date) -> Void
    /// 天気アイコンの行の最小高。アイコンの種類で行の高さが変わり、下の月の行が列ごとにずれるのを防ぐ。
    @ScaledMetric(relativeTo: .caption) private var weatherRowMinHeight: CGFloat = 16

    private var weekdayText: String {
        // 列は暦日を表すため、地点のタイムゾーンではなく列のタイムゾーンで曜日を出す。
        // 各セルの夜は、地点のタイムゾーンで同じ年月日の夜が入っている。
        DashboardDateFormatter.weekdayString(for: date, timeZone: columnTimeZone)
    }

    /// 曜日だけでは来週の同じ曜日と紛れるため、日付の数字も添える。
    private var dayNumberText: String {
        DashboardDateFormatter.dayNumberString(for: date, timeZone: columnTimeZone)
    }

    /// 読み上げ用の日付（例: 「12月30日(水)」）。
    private var spokenDateText: String {
        DashboardDateFormatter.spokenDateString(for: date, timeZone: columnTimeZone)
    }

    var body: some View {
        // セル 1 つの描画で同じセルと最良判定を何度も引かないよう、ここで 1 回だけ取り出す。
        let cell = viewModel.cell(for: location.id, date: date)
        let isBest = viewModel.bestLocationID(for: date) == location.id

        VStack(spacing: Spacing.xxs) {
            VStack(spacing: 0) {
                Text(weekdayText)
                    .font(.caption)
                    .fontWeight(isFirstColumn ? .semibold : .regular)
                    .foregroundStyle(isFirstColumn ? .primary : .secondary)
                Text(dayNumberText)
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .lineLimit(1)
            .accessibilityHidden(true)

            DashboardScoreButton(
                cell: cell,
                isBest: isBest,
                accessibilityLabel: accessibilityLabel(for: cell, isBest: isBest),
                action: { onSelect(location.id, date) }
            )

            // 読み上げはセル全体のラベル（weatherDescription）に含めるため、ここは隠す
            HStack(spacing: Spacing.xxs) {
                Image(systemName: cell?.weather?.weatherIconName ?? "questionmark.circle")
                    .font(.caption)
                    .foregroundStyle(weatherColor(for: cell))
                // 幅が狭いため防寒判断に効く夜間最低気温だけを添える
                if let lowTemperatureText = lowTemperatureText(for: cell) {
                    Text(lowTemperatureText)
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .frame(minHeight: weatherRowMinHeight)
            .accessibilityHidden(true)

            HStack(spacing: Self.moonIconSpacing) {
                if let summary = cell?.nightSummary {
                    Image(systemName: summary.moonPhaseIcon)
                }
                Text(moonText(for: cell))
                    .lineLimit(1)
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
            .panelTooltip(moonTooltip(for: cell))
            .accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity)
    }

    /// 月相アイコンと輝面比の間隔
    private static let moonIconSpacing: CGFloat = 2

    private func moonText(for cell: ComparisonCell?) -> String {
        guard let summary = cell?.nightSummary else { return Placeholder.dash }
        let illumination = Int(round(((1 - cos(summary.moonPhaseAtMidnight * 2 * .pi)) / 2) * 100))
        return L10n.percent(Double(illumination))
    }

    /// 月の輝面比の説明。数値だけでは雲量や降水確率と見分けられないため、ツールチップで補う。
    private func moonTooltip(for cell: ComparisonCell?) -> String? {
        guard cell?.nightSummary != nil else { return nil }
        return L10n.format("輝面比 %@", moonText(for: cell))
    }

    /// 夜間最低気温（例: `6°`）。天気データのないセルでは nil。
    private func lowTemperatureText(for cell: ComparisonCell?) -> String? {
        guard let low = cell?.weather?.nightTemperatureRange?.lowerBound else { return nil }
        return TemperatureFormat.short(low)
    }

    private func weatherColor(for cell: ComparisonCell?) -> Color {
        guard let code = cell?.weather?.representativeWeatherCode else { return .secondary }
        return WeatherPresentation.color(forWeatherCode: code)
    }

    private func accessibilityLabel(for cell: ComparisonCell?, isBest: Bool) -> String {
        guard let cell else {
            return L10n.format("dashboard.cell.loadingAccessibility", location.name, spokenDateText)
        }

        switch cell.loadState {
        case .loading, .idle:
            return L10n.format("dashboard.cell.loadingAccessibility", location.name, spokenDateText)
        case .failed(let message):
            return L10n.format("dashboard.cell.failedAccessibility", location.name, spokenDateText, message)
        case .loaded:
            let weatherDescription = DashboardViewModel.weatherAccessibilityDescription(for: cell.weather)
            guard let index = cell.index else {
                return L10n.format(
                    "dashboard.cell.loadedFallbackAccessibility",
                    location.name, spokenDateText, weatherDescription
                )
            }
            var parts = [
                L10n.format(
                    "dashboard.cell.loadedAccessibility",
                    location.name, spokenDateText, index.score, weatherDescription
                )
            ]
            // 見た目の印（星・薄い数字）と同じ情報を読み上げにも入れる。
            if isBest {
                parts.append(L10n.tr("その夜の最良地点"))
            }
            if !index.hasWeatherData {
                parts.append(L10n.tr("天気なしの見込み値"))
            }
            return parts.joined(separator: L10n.tr("list.separator"))
        }
    }
}

/// スコアのセル。押すとその地点・その夜をメインウィンドウに開く。
private struct DashboardScoreButton: View {
    let cell: ComparisonCell?
    let isBest: Bool
    let accessibilityLabel: String
    let action: () -> Void

    private var loadState: ComparisonCell.LoadState {
        cell?.loadState ?? .idle
    }

    /// 天気を取得できず、月と光害だけで見積もった指数か。
    private var isWeatherlessEstimate: Bool {
        guard let index = cell?.index else { return false }
        return !index.hasWeatherData
    }

    var body: some View {
        Button(action: action) {
            content
                .frame(maxWidth: .infinity, minHeight: Self.scoreCellMinHeight)
        }
        .buttonStyle(DashboardScoreButtonStyle(isBest: isBest, isDashed: isWeatherlessEstimate))
        .disabled(loadState != .loaded)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityHint(L10n.tr("メインウィンドウで開く"))
        .panelTooltip(tooltip)
    }

    @ViewBuilder
    private var content: some View {
        switch loadState {
        case .loading, .idle:
            // 進行表示はツールバーの更新ボタンに 1 つだけ出す。セルごとには出さない。
            Text(verbatim: Placeholder.dash)
                .font(.body.monospacedDigit())
                .foregroundStyle(.secondary)
        case .failed:
            // 幅の狭いセルでは文言が折り返すため、アイコンだけにして詳細はツールチップへ回す。
            Image(systemName: "exclamationmark.circle.fill")
                .font(.body)
                .foregroundStyle(.red)
        case .loaded:
            HStack(spacing: Self.bestMarkSpacing) {
                if isBest {
                    Image(systemName: "star.fill")
                        .font(.caption2)
                        .foregroundStyle(Color.accentColor)
                }
                Text(scoreText)
                    .font(.body.monospacedDigit().bold())
                    .foregroundStyle(scoreForeground)
            }
        }
    }

    private var scoreText: String {
        guard let score = cell?.index?.score else { return Placeholder.dash }
        return "\(score)"
    }

    /// 点数は予報表・サイドバーと同じ段階色で塗る。天気なしの見込み値は控えめな色にして、実測の点数と見分ける。
    private var scoreForeground: Color {
        guard let index = cell?.index else { return .secondary }
        return index.hasWeatherData ? index.tier.color : .secondary
    }

    private var tooltip: String? {
        if let helpText = loadState.helpText {
            return helpText
        }
        guard loadState == .loaded else { return nil }
        if isWeatherlessEstimate {
            return L10n.tr("天気データがないため、月と光害だけで見積もった値です")
        }
        return isBest ? L10n.tr("比較中の地点のうち、この夜の指数が最も高い地点です") : nil
    }

    /// スコアセルの最小高
    private static let scoreCellMinHeight: CGFloat = 44
    /// 最良地点の星印とスコアの間隔
    private static let bestMarkSpacing: CGFloat = 2
}

/// スコアセルのボタンスタイル。押せることが伝わるよう、ホバー・押下中に薄い色を重ねる。
private struct DashboardScoreButtonStyle: ButtonStyle {
    let isBest: Bool
    /// 枠を破線にするか（天気なしの見込み値）。
    let isDashed: Bool

    func makeBody(configuration: Configuration) -> some View {
        DashboardScoreCellBackground(
            isBest: isBest,
            isDashed: isDashed,
            isPressed: configuration.isPressed,
            label: configuration.label
        )
    }
}

/// スコアセルの面と枠の寸法・濃さ。
private enum DashboardScoreCellMetrics {
    static let bestBackgroundOpacity: Double = 0.18
    static let normalBackgroundOpacity: Double = 0.08
    static let bestBorderOpacity: Double = 0.7
    static let normalBorderOpacity: Double = 0.15
    static let dashedBorderOpacity: Double = 0.35
    static let bestBorderWidth: CGFloat = 1.5
    static let normalBorderWidth: CGFloat = 1
    static let dashPattern: [CGFloat] = [3, 3]
    /// ホバー中に重ねる色の濃さ（予報表の行と同じ）
    static let hoverOverlayOpacity: Double = 0.06
    /// 押下中に重ねる色の濃さ（予報表の行と同じ）
    static let pressedOverlayOpacity: Double = 0.12
}

private struct DashboardScoreCellBackground<Label: View>: View {
    let isBest: Bool
    let isDashed: Bool
    let isPressed: Bool
    let label: Label
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Layout.smallCornerRadius, style: .continuous)
        label
            .background {
                shape.fill(backgroundColor)
            }
            .overlay {
                shape.fill(Color.primary.opacity(highlightOpacity))
            }
            .overlay {
                shape.strokeBorder(borderColor, style: borderStyle)
            }
            .contentShape(shape)
            .onHover { isHovered = $0 }
    }

    private var backgroundColor: Color {
        isBest
            ? Color.accentColor.opacity(DashboardScoreCellMetrics.bestBackgroundOpacity)
            : Color.secondary.opacity(DashboardScoreCellMetrics.normalBackgroundOpacity)
    }

    private var borderColor: Color {
        if isBest { return Color.accentColor.opacity(DashboardScoreCellMetrics.bestBorderOpacity) }
        return Color.secondary.opacity(isDashed ? DashboardScoreCellMetrics.dashedBorderOpacity : DashboardScoreCellMetrics.normalBorderOpacity)
    }

    private var borderStyle: StrokeStyle {
        StrokeStyle(
            lineWidth: isBest ? DashboardScoreCellMetrics.bestBorderWidth : DashboardScoreCellMetrics.normalBorderWidth,
            dash: isDashed && !isBest ? DashboardScoreCellMetrics.dashPattern : []
        )
    }

    private var highlightOpacity: Double {
        guard isEnabled else { return 0 }
        if isPressed { return DashboardScoreCellMetrics.pressedOverlayOpacity }
        if isHovered { return DashboardScoreCellMetrics.hoverOverlayOpacity }
        return 0
    }
}

private enum DashboardDateFormatter {
    static func weekdayString(for date: Date, timeZone: TimeZone) -> String {
        FormatterFactory.localizedDate(template: "E", timeZone: timeZone).string(from: date)
    }

    static func dayNumberString(for date: Date, timeZone: TimeZone) -> String {
        let calendar = ObservationTimeZone.gregorianCalendar(timeZone: timeZone)
        return "\(calendar.component(.day, from: date))"
    }

    static func spokenDateString(for date: Date, timeZone: TimeZone) -> String {
        FormatterFactory.localizedDate(template: "MMMdE", timeZone: timeZone).string(from: date)
    }
}

private struct DashboardBortleLabel: View {
    let bortleClass: Double?

    var body: some View {
        Group {
            if let bortleClass {
                HStack(spacing: Spacing.xxs) {
                    BortleDot(bortleClass: bortleClass)
                    Text(L10n.format("Bortle %@", DisplayFormat.bortle(bortleClass)))
                        .font(.caption)
                        .fontWeight(.semibold)
                        .monospacedDigit()
                        .foregroundStyle(.primary)
                }
            } else {
                Text(L10n.tr("光害データなし"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityLabel(
            bortleClass.map { L10n.format("光害レベル: %@", DisplayFormat.bortle($0)) }
                ?? L10n.tr("光害データなし")
        )
    }
}

private extension ComparisonCell.LoadState {
    var helpText: String? {
        switch self {
        case .failed(let message):
            return message
        case .loading:
            return L10n.tr("取得中...")
        case .idle, .loaded:
            return nil
        }
    }
}

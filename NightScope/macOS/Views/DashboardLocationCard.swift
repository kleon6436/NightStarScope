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

            VStack(alignment: .leading, spacing: 4) {
                Text(location.name)
                    .font(.headline)
                    .lineLimit(2)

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

    private var firstLoadedBortleClass: Double? {
        for date in dates {
            if let value = viewModel.cell(for: location.id, date: date)?.bortleClass {
                return value
            }
        }
        return nil
    }

    private var dayStrip: some View {
        let columns = Array(repeating: GridItem(.flexible(minimum: adaptiveMinimumCellWidth), spacing: Spacing.xxs), count: max(dates.count, 1))

        return LazyVGrid(columns: columns, spacing: Spacing.xxs) {
            ForEach(Array(dates.enumerated()), id: \.offset) { _, date in
                DashboardDayColumn(
                    location: location,
                    date: date,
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

        return VStack(alignment: .leading, spacing: 2) {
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
    let viewModel: DashboardViewModel
    /// 列の日付（暦日）を作ったタイムゾーン。曜日はこのタイムゾーンの年月日で表す。
    let columnTimeZone: TimeZone
    let onSelect: (UUID, Date) -> Void

    private var weekdayText: String {
        // 列は暦日を表すため、地点のタイムゾーンではなく列のタイムゾーンで曜日を出す。
        // 各セルの夜は、地点のタイムゾーンで同じ年月日の夜が入っている。
        DashboardDateFormatter.weekdayString(for: date, timeZone: columnTimeZone)
    }

    private var cell: ComparisonCell? {
        viewModel.cell(for: location.id, date: date)
    }

    private var isBest: Bool {
        viewModel.bestLocationID(for: date) == location.id
    }

    private var scoreText: String {
        guard let score = cell?.index?.score else { return Placeholder.dash }
        return "\(score)"
    }

    private var weatherSymbol: String {
        guard let code = cell?.weather?.representativeWeatherCode else {
            return "questionmark.circle"
        }
        return DashboardWeatherSymbol.symbol(for: code)
    }

    private var moonText: String {
        guard let summary = cell?.nightSummary else { return Placeholder.dash }
        let illumination = Int(round(((1 - cos(summary.moonPhaseAtMidnight * 2 * .pi)) / 2) * 100))
        return L10n.percent(Double(illumination))
    }

    /// 月の輝面比の説明。数値だけでは雲量や降水確率と見分けられないため、ツールチップで補う。
    private var moonTooltip: String? {
        guard cell?.nightSummary != nil else { return nil }
        return L10n.format("輝面比 %@", moonText)
    }

    /// 夜間最低気温（例: `6°`）。天気データのないセルでは nil。
    private var lowTemperatureText: String? {
        guard let low = cell?.weather?.nightTemperatureRange?.lowerBound else { return nil }
        return TemperatureFormat.short(low)
    }

    private var weatherDescription: String {
        DashboardViewModel.weatherAccessibilityDescription(for: cell?.weather)
    }

    private var accessibilityLabel: String {
        guard let cell else {
            return L10n.format("dashboard.cell.loadingAccessibility", location.name, weekdayText)
        }

        switch cell.loadState {
        case .loading:
            return L10n.format("dashboard.cell.loadingAccessibility", location.name, weekdayText)
        case .failed(let message):
            return L10n.format("dashboard.cell.failedAccessibility", location.name, weekdayText, message)
        case .idle:
            return L10n.format("dashboard.cell.loadingAccessibility", location.name, weekdayText)
        case .loaded:
            if let score = cell.index?.score {
                return L10n.format("dashboard.cell.loadedAccessibility", location.name, weekdayText, score, weatherDescription)
            }
            return L10n.format("dashboard.cell.loadedFallbackAccessibility", location.name, weekdayText, weatherDescription)
        }
    }

    var body: some View {
        VStack(spacing: 4) {
            Text(weekdayText)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)

            scoreButton

            // 読み上げはセル全体のラベル（weatherDescription）に含めるため、ここは隠す
            HStack(spacing: Spacing.xxs) {
                Image(systemName: weatherSymbol)
                    .font(.caption)
                    .foregroundStyle(weatherColor)
                // 幅が狭いため防寒判断に効く夜間最低気温だけを添える
                if let lowTemperatureText {
                    Text(lowTemperatureText)
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .accessibilityHidden(true)

            HStack(spacing: Self.moonIconSpacing) {
                if let summary = cell?.nightSummary {
                    Image(systemName: summary.moonPhaseIcon)
                }
                Text(moonText)
                    .lineLimit(1)
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
            .panelTooltip(moonTooltip)
            .accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity)
    }

    private var weatherColor: Color {
        guard let code = cell?.weather?.representativeWeatherCode else { return .secondary }
        return WeatherPresentation.color(forWeatherCode: code)
    }

    private var scoreButton: some View {
        Button {
            onSelect(location.id, date)
        } label: {
            ZStack {
                RoundedRectangle(cornerRadius: Layout.smallCornerRadius)
                    .fill(backgroundColor)

                RoundedRectangle(cornerRadius: Layout.smallCornerRadius)
                    .strokeBorder(borderColor, lineWidth: isBest ? 1.5 : 1)

                switch cell?.loadState ?? .idle {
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
                        }
                        Text(scoreText)
                            .font(.body.monospacedDigit().bold())
                    }
                    .foregroundStyle(scoreForeground)
                }
            }
            .frame(minHeight: Self.scoreCellMinHeight)
        }
        .buttonStyle(.plain)
        .disabled((cell?.loadState ?? .idle) != .loaded)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityHint(L10n.tr("メインウィンドウで開く"))
        .panelTooltip(loadStateHelpText)
    }

    /// スコアセルの最小高
    private static let scoreCellMinHeight: CGFloat = 44
    /// 最良地点の星印とスコアの間隔
    private static let bestMarkSpacing: CGFloat = 2
    /// 月相アイコンと輝面比の間隔
    private static let moonIconSpacing: CGFloat = 2

    private var backgroundColor: Color {
        isBest ? Color.accentColor.opacity(0.18) : Color.secondary.opacity(0.08)
    }

    private var borderColor: Color {
        isBest ? Color.accentColor.opacity(0.7) : Color.secondary.opacity(0.15)
    }

    private var scoreForeground: Color {
        isBest ? .accentColor : .primary
    }

    private var loadStateHelpText: String? {
        cell?.loadState.helpText
    }
}

private enum DashboardDateFormatter {
    static func weekdayString(for date: Date, timeZone: TimeZone) -> String {
        FormatterFactory.localizedDate(template: "E", timeZone: timeZone).string(from: date)
    }
}

private enum DashboardWeatherSymbol {
    static func symbol(for weatherCode: Int) -> String {
        // DayWeatherSummary.weatherIconName / weatherLabel と同じ WMO コードの区分に揃える
        switch weatherCode {
        case ..<4: return "sun.max"
        case ..<49: return "cloud"
        case ..<68: return "cloud.rain"
        case 68: return "cloud.sleet"
        case ..<78: return "cloud.snow"
        case 80...82: return "cloud.rain"
        case 85, 86: return "cloud.snow"
        case 95...99: return "cloud.bolt"
        default: return "cloud"
        }
    }
}

private struct DashboardBortleLabel: View {
    let bortleClass: Double?

    var body: some View {
        Group {
            if let bortleClass {
                HStack(spacing: 4) {
                    Circle()
                        .fill(color(for: bortleClass))
                        .frame(width: 8, height: 8)
                        .padding(4)
                        .background(
                            Circle().fill(Color.accentColor.opacity(0.15))
                        )
                    Text(L10n.format("Bortle %@", L10n.number(bortleClass, fractionDigits: 1)))
                        .font(.caption)
                        .fontWeight(.semibold)
                        .foregroundStyle(.primary)
                }
            } else {
                Text(L10n.tr("光害データなし"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityLabel(
            bortleClass.map { L10n.format("光害レベル: %@", L10n.number($0, fractionDigits: 1)) }
                ?? L10n.tr("光害データなし")
        )
    }

    private func color(for bortleClass: Double) -> Color {
        BortleScale.color(for: bortleClass)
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

import SwiftUI

/// 今後 9 日分の夜間条件を 1 行 1 夜の表で並べるビュー。
/// - Note: 表は天気データを含むため、スクロール位置に関わらず見えるよう見出し行にも帰属表示を置く。
struct UpcomingNightsGrid: View {
    let viewModel: UpcomingNightsGridViewModel
    private let placeholderRowCount = 5

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            sectionHeader
            content
        }
    }

    // MARK: - Section Header

    private var sectionHeader: some View {
        HStack(spacing: Spacing.xs) {
            Text("今後9日間の予報")
                .font(.title3.bold())
            if viewModel.isLoading {
                ProgressView()
                    .controlSize(.small)
                    .accessibilityLabel(L10n.tr("今後9日間の予報を更新中"))
            }
            if let highlight = viewModel.display.bestNightHighlightText {
                Text(highlight)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.accentColor)
                    .lineLimit(1)
                    .panelTooltip(highlight)
            }
            Spacer()
            if !viewModel.isSelectedDateToday() {
                Button("今日") { viewModel.selectToday() }
                    // 表の見出しはコンテンツ層なので、ガラスではなく通常のボタンにする。
                    .buttonStyle(.bordered)
                    .accessibilityLabel(L10n.tr("今日に移動"))
            }
            if !viewModel.weatherByDate.isEmpty {
                if let updated = viewModel.weatherLastUpdatedText {
                    Text(updated)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                WeatherAttributionBadge(size: .headline)
            }
        }
    }

    // MARK: - Table

    @ViewBuilder
    private var content: some View {
        let displayNights = viewModel.displayNights

        if viewModel.isLoading && displayNights.isEmpty {
            table(rows: viewModel.rows(for: (0..<placeholderRowCount).map(viewModel.placeholderNight(at:))))
                .redacted(reason: .placeholder)
                .allowsHitTesting(false)
        } else if displayNights.isEmpty {
            ContentUnavailableView(
                "予報データがありません",
                systemImage: AppIcons.Astronomy.moonZzz,
                description: Text("今後9日間の夜間予報を表示できませんでした")
            )
        } else {
            table(rows: viewModel.display.rows)
        }
    }

    /// 幅に応じて列を減らした構成へ切り替え、どれも収まらないときだけ横スクロールへ退避する。
    private func table(rows: [UpcomingNightRow]) -> some View {
        ViewThatFits(in: .horizontal) {
            tableBody(rows: rows, density: .full)
            tableBody(rows: rows, density: .medium)
            tableBody(rows: rows, density: .compact)
            ScrollView(.horizontal) {
                tableBody(rows: rows, density: .compact)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }

    private func tableBody(rows: [UpcomingNightRow], density: TableDensity) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xxs) {
            headerRow(density: density)
            LazyVStack(alignment: .leading, spacing: TableMetrics.rowSpacing) {
                ForEach(rows) { rowValue in
                    row(rowValue, density: density)
                    if rowValue.id != rows.last?.id {
                        Divider()
                    }
                }
            }
        }
        // 可変列の理想幅は内容で変わるため、収まるかどうかは最小幅で判定させる。
        .frame(
            minWidth: density.minimumWidth,
            idealWidth: density.minimumWidth,
            maxWidth: .infinity,
            alignment: .leading
        )
    }

    private func headerRow(density: TableDensity) -> some View {
        HStack(spacing: Spacing.xs) {
            Text("夜")
                .frame(width: density.dateColumnWidth, alignment: .leading)
            Text("星空指数")
                .forecastIndexColumn(density: density)
            if density.showsCloudColumn {
                Text("雲量")
                    .frame(width: LayoutMacOS.forecastCloudColumn, alignment: .leading)
            }
            Text("天気")
                .forecastWeatherColumn(density: density)
            Text("月")
                .forecastMoonColumn(density: density)
            if density.showsNightTimeColumns {
                Text("暗夜開始")
                    .frame(width: LayoutMacOS.forecastDarkColumn, alignment: .leading)
                Text("天の川ピーク")
                    .frame(width: LayoutMacOS.forecastMilkyWayColumn, alignment: .leading)
            }
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .padding(.horizontal, Spacing.xs)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityHidden(true)
    }

    // MARK: - Row

    private func row(_ rowValue: UpcomingNightRow, density: TableDensity) -> some View {
        let isSelected = rowValue.isSelected

        // Button にして、キーボード操作・押下中の表示・VoiceOver のボタン扱いを標準の挙動に任せる。
        // 読み上げは列構成によらず、全項目を含む accessibilityLabel を使う。
        return Button {
            viewModel.setSelectedDate(rowValue.night.date)
        } label: {
            rowLabel(rowValue, density: density)
        }
        .buttonStyle(ForecastRowButtonStyle(isSelected: isSelected))
        .accessibilityLabel(rowValue.accessibilityLabel)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func rowLabel(_ rowValue: UpcomingNightRow, density: TableDensity) -> some View {
        let night = rowValue.night
        let presentation = rowValue.presentation

        return HStack(spacing: Spacing.xs) {
            dateCell(presentation: presentation, density: density)
            indexCell(index: rowValue.index, density: density)
            if density.showsCloudColumn {
                Text(presentation.cloudCoverText)
                    .frame(width: LayoutMacOS.forecastCloudColumn, alignment: .leading)
            }
            weatherCell(presentation: presentation, weather: rowValue.weather, density: density)
            moonCell(night: night, density: density)
            if density.showsNightTimeColumns {
                Text(presentation.darkStartText ?? Placeholder.dash)
                    .frame(width: LayoutMacOS.forecastDarkColumn, alignment: .leading)
                Text(rowValue.milkyWayPeakText)
                    .frame(width: LayoutMacOS.forecastMilkyWayColumn, alignment: .leading)
            }
        }
        .font(.subheadline.monospacedDigit())
        .lineLimit(1)
        .padding(.horizontal, Spacing.xs)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: LayoutMacOS.forecastRowHeight)
        .contentShape(Rectangle())
    }

    private func dateCell(presentation: ForecastCardPresentation, density: TableDensity) -> some View {
        // 幅の狭い構成では、相対ラベル（今夜・明夜）は日付と並べて収まるときだけ出す。
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: Spacing.xxs) {
                Text(presentation.shortDateLabel)
                if let relative = presentation.relativeNightLabel {
                    Text(relative)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Text(presentation.shortDateLabel)
        }
        .frame(width: density.dateColumnWidth, alignment: .leading)
        .panelTooltip(presentation.relativeNightLabel)
    }

    private func weatherCell(
        presentation: ForecastCardPresentation,
        weather: DayWeatherSummary?,
        density: TableDensity
    ) -> some View {
        HStack(spacing: Spacing.xxs) {
            Image(systemName: weather?.weatherIconName ?? "questionmark.circle")
                .foregroundStyle(
                    weather.map { viewModel.weatherIconColor(code: $0.representativeWeatherCode) } ?? .secondary
                )
                .accessibilityHidden(true)
            Text(presentation.weatherDetailText ?? Placeholder.dash)
            if let temperatureText = presentation.temperatureRangeText {
                Text(temperatureText)
                    .foregroundStyle(.secondary)
            }
        }
        .forecastWeatherColumn(density: density)
    }

    @ViewBuilder
    private func moonCell(night: NightSummary, density: TableDensity) -> some View {
        if density.showsMoonName {
            HStack(spacing: Spacing.xxs) {
                moonIcon(night: night)
                Text(night.moonPhaseName)
                if night.moonlightLevel == .high {
                    Text(night.moonlightLevel.label)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .forecastMoonColumn(density: density)
        } else {
            // 月相名を出す幅が無いため、アイコンだけにして名前はツールチップへ回す。
            moonIcon(night: night)
                .forecastMoonColumn(density: density)
                .panelTooltip(night.moonPhaseName)
        }
    }

    private func moonIcon(night: NightSummary) -> some View {
        Image(systemName: night.moonPhaseIcon)
            .foregroundStyle(Color.celestialAccent)
            .accessibilityHidden(true)
    }

    private func indexCell(index: StarGazingIndex?, density: TableDensity) -> some View {
        HStack(spacing: Spacing.xxs) {
            tierSquares(index: index)
            if let index {
                Text(index.label)
                    .foregroundStyle(index.tier.color)
            } else {
                Text("計算中…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .forecastIndexColumn(density: density)
    }

    /// 5 段階評価を小さな四角で示す。星アイコンより横幅が安定し、行の高さを抑えられる。
    private func tierSquares(index: StarGazingIndex?) -> some View {
        HStack(spacing: TableMetrics.tierSquareSpacing) {
            ForEach(0..<5, id: \.self) { position in
                RoundedRectangle(cornerRadius: TableMetrics.tierSquareRadius, style: .continuous)
                    .fill(tierSquareStyle(index: index, position: position))
                    .frame(width: TableMetrics.tierSquareSize, height: TableMetrics.tierSquareSize)
            }
        }
        .accessibilityHidden(true)
    }

    private func tierSquareStyle(index: StarGazingIndex?, position: Int) -> AnyShapeStyle {
        guard let index, position < index.starCount else {
            return AnyShapeStyle(.quaternary)
        }
        return AnyShapeStyle(index.tier.color)
    }

    fileprivate enum TableMetrics {
        static let rowSpacing: CGFloat = 2
        static let selectionStrokeWidth: CGFloat = 1.5
        /// ホバー中の行に敷く背景の濃さ
        static let hoverBackgroundOpacity: Double = 0.06
        /// 押下中の行に敷く背景の濃さ
        static let pressedBackgroundOpacity: Double = 0.12
        static let tierSquareSize: CGFloat = 9
        static let tierSquareSpacing: CGFloat = 3
        static let tierSquareRadius: CGFloat = 2
    }
}

// MARK: - Row Button Style

/// 予報表の行のボタンスタイル。選択行はカード面と枠、それ以外はホバー・押下中だけ薄い背景を敷く。
private struct ForecastRowButtonStyle: ButtonStyle {
    let isSelected: Bool

    func makeBody(configuration: Configuration) -> some View {
        ForecastRowBackground(
            isSelected: isSelected,
            isPressed: configuration.isPressed,
            label: configuration.label
        )
    }
}

private struct ForecastRowBackground<Label: View>: View {
    let isSelected: Bool
    let isPressed: Bool
    let label: Label
    @State private var isHovered = false

    var body: some View {
        label
            .background {
                if isSelected {
                    Color.clear
                        .cardSurface(cornerRadius: Layout.innerCornerRadius)
                        .overlay {
                            RoundedRectangle(cornerRadius: Layout.innerCornerRadius, style: .continuous)
                                .strokeBorder(
                                    Color.accentColor,
                                    lineWidth: UpcomingNightsGrid.TableMetrics.selectionStrokeWidth
                                )
                        }
                } else {
                    RoundedRectangle(cornerRadius: Layout.innerCornerRadius, style: .continuous)
                        .fill(Color.primary.opacity(highlightOpacity))
                }
            }
            .onHover { isHovered = $0 }
    }

    private var highlightOpacity: Double {
        if isPressed { return UpcomingNightsGrid.TableMetrics.pressedBackgroundOpacity }
        if isHovered { return UpcomingNightsGrid.TableMetrics.hoverBackgroundOpacity }
        return 0
    }
}

// MARK: - Table Density

/// 予報表の列構成。幅が足りないときは、判断への寄与が小さい列から外す。
private enum TableDensity {
    /// 全列
    case full
    /// 暗夜開始・天の川ピークを外す
    case medium
    /// さらに雲量を外し、月は月相アイコンだけにする
    case compact

    var showsCloudColumn: Bool { self != .compact }
    var showsMoonName: Bool { self != .compact }
    var showsNightTimeColumns: Bool { self == .full }

    var dateColumnWidth: CGFloat {
        self == .compact ? LayoutMacOS.forecastDateColumnCompact : LayoutMacOS.forecastDateColumn
    }

    var indexColumnMinWidth: CGFloat {
        self == .compact
            ? LayoutMacOS.forecastIndexColumnCompactMinWidth
            : LayoutMacOS.forecastIndexColumnMinWidth
    }

    var weatherColumnMinWidth: CGFloat {
        self == .compact
            ? LayoutMacOS.forecastWeatherColumnCompactMinWidth
            : LayoutMacOS.forecastWeatherColumnMinWidth
    }

    /// 各列の幅（可変列は最小幅）+ 列間スペース + 行の左右パディング。
    var minimumWidth: CGFloat {
        var columnWidths = [dateColumnWidth, indexColumnMinWidth, weatherColumnMinWidth]
        columnWidths.append(showsMoonName ? LayoutMacOS.forecastMoonColumnMinWidth : LayoutMacOS.forecastMoonColumnCompact)
        if showsCloudColumn {
            columnWidths.append(LayoutMacOS.forecastCloudColumn)
        }
        if showsNightTimeColumns {
            columnWidths.append(LayoutMacOS.forecastDarkColumn)
            columnWidths.append(LayoutMacOS.forecastMilkyWayColumn)
        }
        let columnSpacing = Spacing.xs * CGFloat(columnWidths.count - 1)
        let horizontalPadding = Spacing.xs * 2
        return columnWidths.reduce(0, +) + columnSpacing + horizontalPadding
    }
}

private extension View {
    /// 見出しと各行で同じ幅になるよう、可変列の枠はここで 1 か所に決める。
    func forecastIndexColumn(density: TableDensity) -> some View {
        frame(
            minWidth: density.indexColumnMinWidth,
            maxWidth: LayoutMacOS.forecastIndexColumnMaxWidth,
            alignment: .leading
        )
    }

    func forecastWeatherColumn(density: TableDensity) -> some View {
        frame(
            minWidth: density.weatherColumnMinWidth,
            maxWidth: LayoutMacOS.forecastWeatherColumnMaxWidth,
            alignment: .leading
        )
    }

    @ViewBuilder
    func forecastMoonColumn(density: TableDensity) -> some View {
        if density.showsMoonName {
            frame(
                minWidth: LayoutMacOS.forecastMoonColumnMinWidth,
                maxWidth: LayoutMacOS.forecastMoonColumnMaxWidth,
                alignment: .leading
            )
        } else {
            frame(width: LayoutMacOS.forecastMoonColumnCompact, alignment: .leading)
        }
    }
}

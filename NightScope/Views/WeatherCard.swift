import SwiftUI

/// 夜間の天気概況をまとめたカード。
struct NightWeatherCard: View {
    let weather: DayWeatherSummary?
    let isLoading: Bool
    let isForecastOutOfRange: Bool
    let isCoverageIncomplete: Bool
    let errorMessage: String?
    let viewModel: NightWeatherCardViewModel
    var style: SummaryCardStyle = .regular
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        switch style {
        case .regular: regularBody
        case .compact: compactBody
        }
    }

    // MARK: - Compact

    private var compactBody: some View {
        MetricCard(icon: compactHeaderIcon, title: "天気 (夜間)", tint: .cyan) {
            weatherTextContent
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabel)
    }

    /// 月の状態カードと同じく、見出しのアイコンでも今夜の天気を示す。値を出せない状態では雲のままにする。
    private var compactHeaderIcon: String {
        guard let weather, !isCoverageIncomplete else { return AppIcons.Weather.cloud }
        return weather.weatherIconName
    }

    // MARK: - Regular

    private var regularBody: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            CardHeader(icon: AppIcons.Weather.cloud, iconColor: .cyan, title: "天気 (夜間)")
            HStack(alignment: .center, spacing: Spacing.sm) {
                weatherVisual
                weatherTextContent
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(minHeight: CardVisual.metricVisualHeight, alignment: .leading)
        }
        .contentCard()
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityLabel)
    }

    private var accessibilityLabel: String {
        viewModel.accessibilityDescription(
            weather: weather,
            isLoading: isLoading,
            isForecastOutOfRange: isForecastOutOfRange,
            isCoverageIncomplete: isCoverageIncomplete,
            errorMessage: errorMessage
        )
    }

    /// `.compact` では同じ文面をひと回り小さい字で出す。行構成は変えない。
    private var titleFont: Font {
        style == .compact ? .title3.weight(.semibold) : .headline
    }

    private var detailFont: Font {
        style == .compact ? .footnote : .body
    }

    /// 他の要約カードと同じ縮小率。狭いグリッドで英語の数値行が省略されるのを防ぐ。
    private static let detailMinimumScaleFactor: CGFloat = 0.75

    @ViewBuilder
    private var weatherVisual: some View {
        WeatherSymbolVisual(weather: weather, isLoading: isLoading)
            .frame(width: CardVisual.width, height: CardVisual.arcHeight)
            .summaryCardMetricVisualFrame()
            .accessibilityHidden(true)
    }

    @ViewBuilder
    private var weatherTextContent: some View {
        VStack(alignment: .leading, spacing: style == .compact ? Spacing.xxs : Spacing.xs) {
            if let weather, !isCoverageIncomplete {
                Text(viewModel.weatherLabel(weather))
                    .font(titleFont)
                    .lineLimit(style.textLineLimit(for: dynamicTypeSize))
                Text(viewModel.formatMetrics(precipitation: weather.maxPrecipitation, cloudCover: weather.avgCloudCover))
                    .font(detailFont.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(style.textLineLimit(for: dynamicTypeSize))
                    .minimumScaleFactor(Self.detailMinimumScaleFactor)
                Text(viewModel.formatWindAndTemperature(wind: weather.avgWindSpeed, weather: weather))
                    .font(detailFont)
                    .foregroundStyle(.secondary)
                    .lineLimit(style.textLineLimit(for: dynamicTypeSize))
                    .minimumScaleFactor(Self.detailMinimumScaleFactor)
                if viewModel.showDewRiskWarning(weather) {
                    HStack(spacing: Spacing.xs) {
                        Image(systemName: viewModel.dewRiskIconName(weather))
                            .foregroundStyle(viewModel.dewRiskColor(weather))
                        Text(viewModel.dewRiskLabel(weather))
                            .foregroundStyle(viewModel.dewRiskColor(weather))
                    }
                    .font(detailFont)
                    .lineLimit(style.textLineLimit(for: dynamicTypeSize))
                }
            } else if isCoverageIncomplete {
                stateMessage(
                    title: viewModel.partialCoverageTitle(),
                    details: [viewModel.partialCoveragePrimaryText(), viewModel.partialCoverageSecondaryText()]
                )
            } else if isLoading {
                loadingMessage
            } else if errorMessage != nil {
                stateMessage(
                    title: viewModel.errorTitle(),
                    details: [viewModel.errorPrimaryText(), viewModel.errorSecondaryText()]
                )
            } else {
                stateMessage(
                    title: viewModel.unavailableTitle(isForecastOutOfRange: isForecastOutOfRange),
                    details: [
                        viewModel.unavailablePrimaryText(isForecastOutOfRange: isForecastOutOfRange),
                        viewModel.unavailableSecondaryText(isForecastOutOfRange: isForecastOutOfRange),
                    ].compactMap { $0 }
                )
            }
        }
    }

    /// 天気の値が出せない状態（一部のみ・失敗・対象外）の見出しと説明。
    /// 説明は数値行と違って省略すると意味が通らないため、`.compact` でも 2 行まで折り返す。
    @ViewBuilder
    private func stateMessage(title: String, details: [String]) -> some View {
        Text(title)
            .font(titleFont)
            .foregroundStyle(.secondary)
            .lineLimit(style.textLineLimit(for: dynamicTypeSize))
            .minimumScaleFactor(Self.detailMinimumScaleFactor)
        ForEach(details, id: \.self) { detail in
            Text(detail)
                .font(detailFont)
                .foregroundStyle(.secondary)
                .lineLimit(stateDetailLineLimit)
                .minimumScaleFactor(Self.detailMinimumScaleFactor)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// 取得中は 1 行だけにする。`.regular` は左のビジュアルが進行表示を出すので、`.compact` だけ行内に添える。
    private var loadingMessage: some View {
        HStack(spacing: Spacing.xs) {
            if style == .compact {
                ProgressView()
                    .controlSize(.small)
            }
            Text(L10n.tr("取得中..."))
                .font(titleFont)
                .foregroundStyle(.secondary)
                .lineLimit(style.textLineLimit(for: dynamicTypeSize))
        }
    }

    private var stateDetailLineLimit: Int {
        style == .compact ? max(Self.compactStateDetailLineLimit, style.textLineLimit(for: dynamicTypeSize)) : 1
    }

    private static let compactStateDetailLineLimit = 2
}

// MARK: - Weather Symbol Visual

/// 天気アイコンまたは読み込み中インジケータを描く。
private struct WeatherSymbolVisual: View {
    let weather: DayWeatherSummary?
    let isLoading: Bool

    var body: some View {
        Group {
            if isLoading && weather == nil {
                ProgressView()
                    .controlSize(.small)
            } else {
                Image(systemName: weather?.weatherIconName ?? "questionmark.circle")
                    .font(.title2)
                    .fontWeight(.semibold)
                    .foregroundStyle(
                        weather.map { WeatherPresentation.color(forWeatherCode: $0.representativeWeatherCode) }
                        ?? .secondary
                    )
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - WeatherAttributionBadge

/// WeatherKit 利用規約に基づく帰属表示バッジ。
/// Apple の天気データを表示する画面には Apple Weather 商標と、他データソースへの法的リンクが必須。
/// - compact: 天気を表示するセクションの末尾に置く小さなマーク（タップで法的情報ページへ）
/// - full: 設定「データソースとクレジット」用（マーク + リンク文言）
struct WeatherAttributionBadge: View {
    enum Style { case compact, full }
    /// マークの高さ。画像はロゴ込みで文字より背が高いため、隣接する文字の cap height に合わせて小さめに取る。
    enum Size { case caption, headline }
    /// `WeatherAttribution.legalPageURL` が取得できない場合の予備リンク。
    private static let legalURL = URL(string: "https://developer.apple.com/weatherkit/data-source-attribution/")

    var style: Style = .compact
    var size: Size = .caption

    @Environment(WeatherAttributionService.self) private var attributionService
    @Environment(\.colorScheme) private var colorScheme
    @ScaledMetric(relativeTo: .caption) private var captionMarkHeight = AttributionMetrics.captionMarkHeight
    @ScaledMetric(relativeTo: .title3) private var headlineMarkHeight = AttributionMetrics.headlineMarkHeight

    private var markHeight: CGFloat {
        size == .headline ? headlineMarkHeight : captionMarkHeight
    }

    var body: some View {
        Group {
            if let data = attributionService.attributionData {
                switch style {
                case .compact:
                    Link(destination: data.legalPageURL) {
                        HStack(spacing: AttributionMetrics.chevronSpacing) {
                            combinedMark(url: markURL(for: data), height: markHeight)
                            Image(systemName: "chevron.right")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .accessibilityHidden(true)
                        }
                        .expandedTapArea(contentHeight: markHeight)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Self.linkAccessibilityLabel)
                case .full:
                    VStack(alignment: .leading, spacing: AttributionMetrics.fullSpacing) {
                        combinedMark(url: markURL(for: data), height: AttributionMetrics.fullMarkHeight)
                            .accessibilityLabel(L10n.tr("Apple Weather"))
                        Link(L10n.tr("法的情報・著作権"), destination: data.legalPageURL)
                            .font(.caption2)
                    }
                }
            } else {
                fallbackAttribution
            }
        }
        .task { await attributionService.loadIfNeeded() }
    }

    /// ラベルはリンク自体に付ける。外側のコンテナに付けると、full スタイルのマークとリンクの両方が同じ文言で読まれる。
    private static var linkAccessibilityLabel: String {
        L10n.tr("天気データ提供: Apple Weather。データソースの法的情報を開く")
    }

    /// マークはカラースキームに追従して明暗を切り替える。
    private func markURL(for data: WeatherAttributionData) -> URL {
        colorScheme == .dark ? data.logoDarkURL : data.logoLightURL
    }

    @ViewBuilder
    private var fallbackAttribution: some View {
        switch style {
        case .compact:
            if let legalURL = Self.legalURL {
                Link(destination: legalURL) {
                    fallbackMark(font: .caption2, showsChevron: true)
                        .expandedTapArea(contentHeight: markHeight)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Self.linkAccessibilityLabel)
            } else {
                fallbackMark(font: .caption2, showsChevron: false)
            }
        case .full:
            VStack(alignment: .leading, spacing: AttributionMetrics.fullSpacing) {
                fallbackMark(font: .caption, showsChevron: false)
                if let legalURL = Self.legalURL {
                    // 通常の経路（帰属データを取得できた場合）と同じ文言にする。
                    Link(L10n.tr("法的情報・著作権"), destination: legalURL)
                        .font(.caption2)
                }
            }
        }
    }

    /// 帰属データを取得できないときに出す、文字だけの Apple Weather 表記。
    private func fallbackMark(font: Font, showsChevron: Bool) -> some View {
        HStack(spacing: AttributionMetrics.chevronSpacing) {
            Image(systemName: AppIcons.Weather.cloudFill)
                .font(font)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text(L10n.tr("Apple Weather"))
                .font(.caption)
                .foregroundStyle(.primary)
            if showsChevron {
                Image(systemName: AppIcons.Controls.chevronRight)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
        }
    }

    private func combinedMark(url: URL, height: CGFloat) -> some View {
        AsyncImage(url: url) { image in
            image.resizable().scaledToFit()
        } placeholder: {
            Text(L10n.tr("Apple Weather"))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(height: height)
    }

    private enum AttributionMetrics {
        /// Apple 提供のマーク画像はそのまま使う。caption（13pt）と並ぶときは cap height 相当の 10pt、
        /// title3 Bold（15pt）の見出し行に並ぶときは 12pt で、隣の文字と同じ高さに見せる。
        static let captionMarkHeight: CGFloat = 10
        static let headlineMarkHeight: CGFloat = 12
        static let fullMarkHeight: CGFloat = 18
        static let chevronSpacing: CGFloat = 4
        static let fullSpacing: CGFloat = 4
    }
}

private extension View {
    /// レイアウト上の大きさは変えずに、iOS のタップ領域だけを 44pt まで広げる。
    /// 小さなマークを見出しの行に並べたまま、指で押せる大きさを確保するため。
    @ViewBuilder
    func expandedTapArea(contentHeight: CGFloat) -> some View {
        #if os(iOS)
        let inset = max((Self.minimumTapSize - contentHeight) / 2, 0)
        self
            .padding(.vertical, inset)
            .padding(.horizontal, Spacing.xs)
            .contentShape(Rectangle())
            .padding(.vertical, -inset)
            .padding(.horizontal, -Spacing.xs)
        #else
        self
        #endif
    }

    private static var minimumTapSize: CGFloat { 44 }
}

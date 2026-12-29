import SwiftUI

@MainActor
/// 予報タブの各行に必要な表示状態をまとめる。
struct iOSForecastRowModel {
    let night: NightSummary
    let index: StarGazingIndex?
    let weather: DayWeatherSummary?
    let isReliableWeather: Bool
    let hasPartialWeather: Bool
    let isForecastOutOfRange: Bool
    let hasWeatherLoadError: Bool
    let isSelected: Bool
    let accessibilityLabel: String
    /// アプリ全体の「今夜」にあたる観測日。「今夜」「明夜」の判定に使う。
    var currentObservationDate: Date? = nil

    /// 短縮日付や薄明開始時刻など、カード表示用の文言。
    var presentation: ForecastCardPresentation {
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
}

@MainActor
/// 予報タブの表示状態計算と選択操作をまとめる。
struct iOSForecastViewModel {
    // 状態判定は詳細画面と同じ resolver に寄せて、分岐を二重管理しない。
    private let stateResolver = DetailContentStateResolver()

    func displayState(hasDisplayNights: Bool, isUpcomingLoading: Bool) -> LoadableContentState {
        stateResolver.forecastState(
            hasDisplayNights: hasDisplayNights,
            isUpcomingLoading: isUpcomingLoading
        )
    }

    /// 一覧の行値（入力が変わったときだけ判定済み）から、予報タブの行モデルを作る。
    func rowModel(for row: UpcomingNightRow) -> iOSForecastRowModel {
        iOSForecastRowModel(
            night: row.night,
            index: row.index,
            weather: row.weather,
            isReliableWeather: row.isReliableWeather,
            hasPartialWeather: row.hasPartialWeather,
            isForecastOutOfRange: row.isForecastOutOfRange,
            hasWeatherLoadError: row.hasWeatherLoadError,
            isSelected: row.isSelected,
            accessibilityLabel: row.accessibilityLabel,
            currentObservationDate: row.currentObservationDate
        )
    }

    /// 一覧の中で夜を選ぶ。行はその場で開き、タブは移動しない。
    func selectNight(_ date: Date, using gridViewModel: UpcomingNightsGridViewModel) {
        gridViewModel.setSelectedDate(date)
    }

    /// 選んだ夜の詳細を空模様タブで開く。
    func showDetail(for date: Date, using gridViewModel: UpcomingNightsGridViewModel, selectedTab: Binding<Int>) {
        gridViewModel.setSelectedDate(date)
        selectedTab.wrappedValue = 0
    }
}

/// 9日予報タブの一覧画面。
struct iOSForecastView: View {
    let detailViewModel: DetailViewModel
    @Binding var selectedTab: Int
    private let viewModel = iOSForecastViewModel()
    @State private var gridViewModel: UpcomingNightsGridViewModel
    /// 夜を選ぶたびに増やし、選択の触覚フィードバックを鳴らす。
    @State private var selectionFeedbackTrigger = 0
    /// 「詳細を見る」でタブを移るたびに増やし、選択とは別の触覚フィードバックを鳴らす。
    @State private var detailFeedbackTrigger = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// 詳細画面の ViewModel とタブ選択状態を受け取る。
    init(detailViewModel: DetailViewModel, selectedTab: Binding<Int>) {
        self.detailViewModel = detailViewModel
        self._selectedTab = selectedTab
        self._gridViewModel = State(wrappedValue: UpcomingNightsGridViewModel(detailViewModel: detailViewModel))
    }

    private var displayState: LoadableContentState {
        viewModel.displayState(
            hasDisplayNights: !gridViewModel.displayNights.isEmpty,
            isUpcomingLoading: detailViewModel.isUpcomingLoading || gridViewModel.isLoading
        )
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { scrollProxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: Spacing.md) {
                        contentByState(scrollProxy: scrollProxy)
                        MeteorShowerCalendarView(
                            selectedDate: detailViewModel.selectedDate,
                            timeZone: detailViewModel.selectedTimeZone,
                            today: detailViewModel.currentObservationDate()
                        )
                        if let location = detailViewModel.nightSummary?.location {
                            PlanetVisibilityView(
                                selectedDate: detailViewModel.selectedDate,
                                location: location,
                                timeZone: detailViewModel.selectedTimeZone,
                                isTonight: ObservationTimeZone.isDate(
                                    detailViewModel.selectedDate,
                                    inSameDayAs: detailViewModel.currentObservationDate(),
                                    timeZone: detailViewModel.selectedTimeZone
                                )
                            )
                        }
                    }
                    .padding(.horizontal, Spacing.sm)
                    .padding(.bottom, Spacing.sm)
                }
            }
            .refreshable {
                await detailViewModel.refreshWeather()
                await detailViewModel.refreshForecast()
            }
            .navigationTitle(L10n.tr("9日予報"))
            .navigationSubtitle(locationText)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    // 初回の読み込み中は一覧側に仮の行を出すため、ここでは一覧を表示したままの更新だけを示す。
                    if displayState == .content, detailViewModel.isUpcomingLoading || gridViewModel.isLoading {
                        ProgressView()
                            .controlSize(.small)
                            .accessibilityLabel(L10n.tr("9日予報を更新中"))
                    }
                }
                .sharedBackgroundVisibility(.hidden)
            }
            .scrollEdgeEffectStyle(.soft, for: .top)
            .sensoryFeedback(.selection, trigger: selectionFeedbackTrigger)
            .sensoryFeedback(.impact(weight: .light), trigger: detailFeedbackTrigger)
        }
    }

    private var locationText: String {
        detailViewModel.locationName.isEmpty ? L10n.tr("場所を選択") : detailViewModel.locationName
    }

    @ViewBuilder
    private func contentByState(scrollProxy: ScrollViewProxy) -> some View {
        switch displayState {
        case .loading:
            loadingView
        case .empty:
            emptyStateView
        case .content:
            forecastList(scrollProxy: scrollProxy)
        }
    }

    /// 一覧と同じ高さの仮の行を並べ、計算が終わったときに下の内容が動かないようにする。
    private var loadingView: some View {
        VStack(spacing: IOSDesignTokens.Forecast.rowSpacing) {
            ForEach(0..<IOSDesignTokens.Forecast.loadingRowCount, id: \.self) { _ in
                HStack(spacing: Spacing.xs) {
                    Text(verbatim: LoadingPlaceholderText.date)
                    Text(verbatim: LoadingPlaceholderText.cloud)
                    Spacer(minLength: 0)
                    Text(verbatim: LoadingPlaceholderText.time)
                }
                .font(.subheadline)
                .redacted(reason: .placeholder)
                .padding(.horizontal, IOSDesignTokens.NightRow.cardHorizontalPadding)
                .padding(.vertical, IOSDesignTokens.NightRow.cardVerticalPadding)
                .frame(maxWidth: .infinity, minHeight: IOSDesignTokens.NightRow.cardMinHeight)
                .cardSurface()
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L10n.tr("予報を計算中..."))
    }

    /// 伏せ字の幅を決めるためだけの文字列。表示も読み上げもされない。
    private enum LoadingPlaceholderText {
        static let date = "--/-- ---"
        static let cloud = "---%"
        static let time = "--:--"
    }

    private var emptyStateView: some View {
        ContentUnavailableView {
            Label("予報データがありません", systemImage: "calendar.badge.exclamationmark")
        } description: {
            Text("9日間の予報データを計算できませんでした")
        } actions: {
            Button("再試行") {
                detailViewModel.retryForecastInBackground()
            }
        }
    }

    private func forecastList(scrollProxy: ScrollViewProxy) -> some View {
        let display = gridViewModel.display

        return VStack(alignment: .leading, spacing: IOSDesignTokens.Forecast.calloutSpacing) {
            if let pick = bestNightPick(in: display),
               let pickRow = display.rows.first(where: { $0.id == pick.summary.date }) {
                bestNightCallout(pick: pick, row: pickRow, scrollProxy: scrollProxy)
            }
            LazyVStack(alignment: .leading, spacing: IOSDesignTokens.Forecast.rowSpacing) {
                ForEach(display.rows) { row in
                    forecastRow(for: row)
                }
            }
            // 天気データを含む一覧の直下に帰属表示を置く（WeatherKit 利用規約）。
            WeatherAttributionBadge()
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.horizontal, Spacing.xs)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// 強調する価値のある夜。採点済みの候補が 1 夜だけの一覧では「いちばんの夜」に意味がないため出さない。
    private func bestNightPick(in display: UpcomingNightsDisplay) -> BestNightPick? {
        guard display.scoredNightCount >= IOSDesignTokens.Forecast.calloutMinimumNightCount,
              let pick = display.bestNightPick,
              pick.isWorthHighlighting else { return nil }
        return pick
    }

    /// 一覧の先頭で「この期間の狙い目」を 1 枚に要約するカード。
    /// タップすると行と同じくその夜を一覧の中で選び、開いた行が見える位置までスクロールする。
    private func bestNightCallout(
        pick: BestNightPick,
        row: UpcomingNightRow,
        scrollProxy: ScrollViewProxy
    ) -> some View {
        let rowModel = viewModel.rowModel(for: row)
        let presentation = rowModel.presentation
        let timeText = pick.windowText ?? presentation.darkStartText
        let headline = [presentation.shortDateLabel, timeText]
            .compactMap { $0 }
            .joined(separator: " ")
        let calloutShape = RoundedRectangle(cornerRadius: Layout.cardCornerRadius, style: .continuous)

        return Button {
            select(pick.summary.date)
            withAnimation(reduceMotion ? nil : .standard) {
                scrollProxy.scrollTo(row.id, anchor: .center)
            }
        } label: {
            HStack(alignment: .top, spacing: Spacing.xs) {
                Image(systemName: AppIcons.Astronomy.starFill)
                    .font(.title3)
                    .foregroundStyle(Color.accentColor)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: IOSDesignTokens.NightRow.tightLineSpacing) {
                    Text(L10n.tr("この9日でいちばんの狙い目"))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.accentColor)
                    Text(headline)
                        .font(.headline.monospacedDigit())
                        .lineLimit(1)
                        .minimumScaleFactor(IOSDesignTokens.NightRow.metadataMinimumScaleFactor)
                    Text(pick.reasonText)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .minimumScaleFactor(IOSDesignTokens.NightRow.metadataMinimumScaleFactor)
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(Layout.cardPadding)
            .background(calloutShape.fill(Color.accentColor.opacity(IOSDesignTokens.Forecast.calloutTintOpacity)))
            .cardSurface()
            .overlay(
                calloutShape.stroke(
                    Color.accentColor.opacity(IOSDesignTokens.Forecast.calloutStrokeOpacity),
                    lineWidth: IOSDesignTokens.Forecast.calloutStrokeWidth
                )
            )
        }
        .buttonStyle(ForecastRowButtonStyle())
        // 行と同じ読み上げでは「狙い目」であることと理由が伝わらないため、前後に添える。
        .accessibilityLabel(
            [L10n.tr("この9日でいちばんの狙い目"), rowModel.accessibilityLabel, pick.reasonText]
                .joined(separator: "、")
        )
        .accessibilityHint(L10n.tr("一覧でこの夜を選択します"))
    }

    /// 行のタップはその場で夜を選んで開くだけにし、空模様タブへの移動は開いた行の「詳細を見る」に分ける。
    private func forecastRow(for row: UpcomingNightRow) -> some View {
        let rowModel = viewModel.rowModel(for: row)
        let date = rowModel.night.date

        return iOSNightCardRow(
            night: rowModel.night,
            index: rowModel.index,
            weather: rowModel.weather,
            isReliableWeather: rowModel.isReliableWeather,
            hasPartialWeather: rowModel.hasPartialWeather,
            isForecastOutOfRange: rowModel.isForecastOutOfRange,
            hasWeatherLoadError: rowModel.hasWeatherLoadError,
            isSelected: rowModel.isSelected,
            showsHourlyStrip: rowModel.isSelected,
            currentObservationDate: rowModel.currentObservationDate,
            onShowDetail: rowModel.isSelected ? { showDetail(for: date) } : nil
        )
        .contentShape(RoundedRectangle(cornerRadius: Layout.cardCornerRadius, style: .continuous))
        .onTapGesture {
            guard !rowModel.isSelected else { return }
            select(date)
        }
        .id(row.id)
        // 行全体を 1 つの要素として読み上げる。既定の操作は「未選択なら選ぶ、選択中なら詳細へ」の 2 段階にする。
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(rowModel.accessibilityLabel)
        .accessibilityValue(hourlyStripAccessibilityValue(for: rowModel))
        .accessibilityHint(
            rowModel.isSelected
                ? L10n.tr("空模様タブで詳細を表示します")
                : L10n.tr("この夜を選択して時間別の雲量を開きます")
        )
        .accessibilityAddTraits(rowModel.isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction {
            if rowModel.isSelected {
                showDetail(for: date)
            } else {
                select(date)
            }
        }
        .accessibilityAction(named: Text(L10n.tr("詳細を見る"))) {
            showDetail(for: date)
        }
    }

    private func select(_ date: Date) {
        selectionFeedbackTrigger += 1
        withAnimation(reduceMotion ? nil : .standard) {
            viewModel.selectNight(date, using: gridViewModel)
        }
    }

    private func showDetail(for date: Date) {
        detailFeedbackTrigger += 1
        viewModel.showDetail(for: date, using: gridViewModel, selectedTab: $selectedTab)
    }
}

private extension iOSForecastView {
    /// 選択中の行に開く時間別雲量の帯は視覚専用のため、同じ内容を読み上げ用の値として添える。
    func hourlyStripAccessibilityValue(for rowModel: iOSForecastRowModel) -> String {
        guard rowModel.isSelected, let hours = rowModel.weather?.nighttimeHours else { return "" }
        return iOSNightCardRow.hourlySummaryText(for: hours) ?? ""
    }
}

private struct ForecastRowButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.985 : 1)
            .opacity(configuration.isPressed ? 0.82 : 1)
            .animation(reduceMotion ? .none : .spring(duration: 0.2), value: configuration.isPressed)
    }
}

#Preview("Forecast - Loading") {
    iOSForecastView(
        detailViewModel: IOSPreviewFactory.detailViewModel(for: .loading),
        selectedTab: .constant(1)
    )
}

#Preview("Forecast - Empty") {
    iOSForecastView(
        detailViewModel: IOSPreviewFactory.detailViewModel(for: .empty),
        selectedTab: .constant(1)
    )
}

#Preview("Forecast - Content") {
    iOSForecastView(
        detailViewModel: IOSPreviewFactory.detailViewModel(for: .content),
        selectedTab: .constant(1)
    )
}

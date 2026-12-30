import SwiftUI

@MainActor
/// 今日タブの表示状態と補助処理をまとめる。
struct iOSTodayViewModel {
    private let stateResolver = DetailContentStateResolver()

    func locationText(_ rawLocationName: String) -> String {
        rawLocationName.isEmpty ? L10n.tr("場所を選択") : rawLocationName
    }

    func headerTitle(for selectedDate: Date, timeZone: TimeZone) -> String {
        DateFormatters.yearMonthDayWeekdayStringWithoutWeekday(from: selectedDate, timeZone: timeZone)
    }

    func contentState(isCalculating: Bool, summary: NightSummary?) -> LoadableContentState {
        stateResolver.todayState(isCalculating: isCalculating, summary: summary)
    }

    func refreshAll(using detailViewModel: DetailViewModel) async {
        await detailViewModel.refreshExternalData()
    }
}

/// 今夜の観測サマリーを表示するメイン画面。
struct iOSTodayView: View {
    let detailViewModel: DetailViewModel
    let observationModePreference: ObservationModePreference
    private let favoriteSyncReconciler: FavoriteSyncReconciler?
    /// 地点表示をタップしたときに「場所」タブへ移る。未指定（プレビュー等）なら地点は表示のみ。
    private let onShowLocation: (() -> Void)?
    private let viewModel = iOSTodayViewModel()
    @State private var lightPollutionViewModel: StarGazingIndexCardViewModel
    @State private var weatherViewModel = NightWeatherCardViewModel()
    @State private var presentedSheet: PresentedSheet?
    @State private var calendarDraftDate = Date()
    /// ヒーローとタイムラインの下端（スクロール内容の座標系）。空の背景をここまで暗く保つために測る。
    @State private var skyContentBottom: CGFloat = 0
    @State private var topSafeAreaInset: CGFloat = 0
    /// 画面の幅。ナビゲーションバーの地点名に使える幅を端末に合わせて決めるために測る。
    @State private var containerWidth: CGFloat = 0
    /// 観測モードを選び直すたびに増やし、選択の触覚フィードバックを鳴らす。
    @State private var observationModeFeedbackTrigger = 0
    /// 「今夜に戻る」を押すたびに増やし、触覚フィードバックを鳴らす。
    @State private var returnToTonightFeedbackTrigger = 0
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private nonisolated static let scrollContentSpace = "iOSTodayScrollContent"

    /// 詳細画面の ViewModel と観測モード設定を受け取る。
    init(
        detailViewModel: DetailViewModel,
        observationModePreference: ObservationModePreference = ObservationModePreference(),
        favoriteSyncReconciler: FavoriteSyncReconciler? = nil,
        onShowLocation: (() -> Void)? = nil
    ) {
        self.onShowLocation = onShowLocation
        self.detailViewModel = detailViewModel
        self.observationModePreference = observationModePreference
        self.favoriteSyncReconciler = favoriteSyncReconciler
        _lightPollutionViewModel = State(
            wrappedValue: StarGazingIndexCardViewModel(
                lightPollutionService: detailViewModel.lightPollutionService
            )
        )
    }

    private var nightSummary: NightSummary? { detailViewModel.nightSummary }
    private var starGazingIndex: StarGazingIndex? { detailViewModel.displayedStarGazingIndex }
    private var weather: DayWeatherSummary? { detailViewModel.currentWeather }

    private var contentState: LoadableContentState {
        viewModel.contentState(isCalculating: detailViewModel.isCalculating, summary: nightSummary)
    }

    /// 白文字のヒーローとタイムラインが、下端のフェードより上の暗い空に収まる高さ。
    /// 文字サイズで内容の高さが変わるため、実測した下端から求め、既定値を下限にする。
    private var skyBackgroundHeight: CGFloat {
        max(
            IOSDesignTokens.Today.heroBackgroundHeight,
            SkyGradientBackground.height(coveringContentHeight: topSafeAreaInset + skyContentBottom + Spacing.sm)
        )
    }

    /// 選択中の夜が現在の観測夜（今夜）か。予報から別の夜を選んでいるときは false。
    private var isSelectedNightTonight: Bool {
        ObservationTimeZone.isDate(
            detailViewModel.selectedDate,
            inSameDayAs: detailViewModel.currentObservationDate(),
            timeZone: detailViewModel.selectedTimeZone
        )
    }

    private var verdict: NightVerdictPresentation? {
        guard let summary = nightSummary else { return nil }
        return NightVerdictPresentation(
            index: starGazingIndex,
            summary: summary,
            weather: weather,
            hasReliableWeather: weather != nil && !detailViewModel.isCurrentWeatherCoverageIncomplete,
            isTonight: isSelectedNightTonight
        )
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.sm) {
                    headerSection
                    contentSection
                }
                .padding(.horizontal, Spacing.sm)
                .padding(.bottom, Spacing.sm)
                .coordinateSpace(.named(Self.scrollContentSpace))
            }
            // 背景は画面より高くなりうるため、レイアウトに参加しない background として敷く。
            // ZStack に入れると背景の高さで全体が伸び、スクロール位置がずれる。
            .background(alignment: .top) {
                SkyGradientBackground(height: skyBackgroundHeight)
                    .ignoresSafeArea(edges: .top)
            }
            .onGeometryChange(for: CGFloat.self) { proxy in
                proxy.safeAreaInsets.top
            } action: { inset in
                topSafeAreaInset = inset
            }
            .onGeometryChange(for: CGFloat.self) { proxy in
                proxy.size.width
            } action: { width in
                containerWidth = width
            }
            .refreshable {
                await viewModel.refreshAll(using: detailViewModel)
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { headerToolbar }
            // 空の背景はスクロールしても画面上端に残るため、バーは外観モードによらず暗色前提で描く。
            // 下をくぐるカードは上端のスクロールエッジ効果が暗くぼかし、白い文字とボタンが読めるように保つ。
            .toolbarColorScheme(.dark, for: .navigationBar)
            .scrollEdgeEffectStyle(.soft, for: .top)
            .sensoryFeedback(.impact(weight: .light), trigger: returnToTonightFeedbackTrigger)
            .sheet(item: $presentedSheet) { sheet in
                sheetView(for: sheet)
            }
            .sensoryFeedback(.selection, trigger: observationModeFeedbackTrigger)
            .safeAreaInset(edge: .bottom) {
                // エラー表示を常設するため、下端の安全領域にオーバーレイを差し込む。
                DetailErrorOverlay(
                    weatherErrorMessage: detailViewModel.weatherErrorMessage,
                    hasLightPollutionError: detailViewModel.hasLightPollutionError,
                    retryWeatherAction: detailViewModel.retryWeatherInBackground,
                    retryLightPollutionAction: detailViewModel.retryLightPollutionInBackground
                )
            }
        }
    }

    // MARK: - サブビュー

    @ViewBuilder
    private var contentSection: some View {
        switch contentState {
        case .loading:
            loadingPlaceholder
        case .empty:
            emptyStateView
        case .content:
            if let summary = nightSummary {
                mainContent(summary: summary)
            }
        }
    }

    private var emptyStateView: some View {
        ContentUnavailableView {
            Label(
                LocalizedStringKey(isSelectedNightTonight ? "今夜の観測データがありません" : "この夜の観測データがありません"),
                systemImage: AppIcons.Astronomy.moonZzz
            )
        } description: {
            Text("場所や日付を変更して再度お試しください")
        } actions: {
            // 文言だけで終わらせず、次の一手をその場で選べるようにする。
            if !isSelectedNightTonight {
                Button(L10n.tr("今夜に戻る")) {
                    returnToTonightFeedbackTrigger += 1
                    detailViewModel.selectedDate = detailViewModel.currentObservationDate()
                }
                .buttonStyle(.borderedProminent)
            }
            if let onShowLocation {
                Button(L10n.tr("場所を変更"), action: onShowLocation)
                    .buttonStyle(.bordered)
            }
        }
        // 空のグラデーションは外観モードによらず暗いため、文字もダーク用の色で解決させる。
        .environment(\.colorScheme, .dark)
    }

    @ViewBuilder
    private func mainContent(summary: NightSummary) -> some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            if let verdict {
                TonightHeroView(
                    index: starGazingIndex,
                    verdict: verdict,
                    isCalculating: detailViewModel.isCalculating
                )
            }

            NightTimelineView(
                model: NightTimelineModel(
                    summary: summary,
                    nighttimeHours: weather?.nighttimeHours ?? []
                ),
                style: .onSky
            )
            .onGeometryChange(for: CGFloat.self) { proxy in
                proxy.frame(in: .named(Self.scrollContentSpace)).maxY
            } action: { bottom in
                skyContentBottom = bottom
            }

            summaryGrid(summary: summary)

            if let index = starGazingIndex {
                IndexBreakdownView(
                    index: index,
                    lightPollutionViewModel: lightPollutionViewModel,
                    layout: .row
                )
                .padding(IOSDesignTokens.Today.breakdownPadding)
                .cardSurface()
            }

            if weather != nil {
                HStack(spacing: Spacing.xs) {
                    if let updated = detailViewModel.weatherLastUpdatedText {
                        Text(updated)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: Spacing.xs)
                    WeatherAttributionBadge()
                }
                .padding(.horizontal, Spacing.xs)
            }
        }
    }

    /// アクセシビリティ文字サイズでは 2 列だと値が収まらないため 1 列に並べる。
    private var summaryGridColumns: [GridItem] {
        let count = dynamicTypeSize.isAccessibilitySize ? 1 : 2
        return Array(repeating: GridItem(.flexible()), count: count)
    }

    private func summaryGrid(summary: NightSummary) -> some View {
        LazyVGrid(
            columns: summaryGridColumns,
            spacing: IOSDesignTokens.Today.gridSpacing
        ) {
            DarkTimeCard(summary: summary, weather: weather, style: .compact)

            MoonPhaseCard(summary: summary, style: .compact)

            NightWeatherCard(
                weather: weather,
                isLoading: detailViewModel.isWeatherLoading,
                isForecastOutOfRange: detailViewModel.isCurrentWeatherForecastOutOfRange,
                isCoverageIncomplete: detailViewModel.isCurrentWeatherCoverageIncomplete,
                errorMessage: weather == nil ? detailViewModel.weatherErrorMessage : nil,
                viewModel: weatherViewModel,
                style: .compact
            )

            MilkyWaySummaryCard(summary: summary, style: .compact)
        }
    }

    // MARK: - ヘッダー

    /// 空のグラデーションの上に載るため、ヘッダーの文字と装飾は白系で固定する。
    private var headerSection: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text(
                viewModel.headerTitle(
                    for: detailViewModel.displayedDate,
                    timeZone: detailViewModel.selectedTimeZone
                )
            )
            .font(.title2.weight(.semibold))
            .foregroundStyle(HeaderStyle.primaryTextColor)
            .lineLimit(2)
            .minimumScaleFactor(0.9)

            // 大きな文字サイズで 2 つのカプセルが横に並ばないときは縦に積む。
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Spacing.xs) {
                    observationModeButton
                    returnToTonightButton
                }
                VStack(alignment: .leading, spacing: 0) {
                    observationModeButton
                    returnToTonightButton
                }
            }
        }
    }

    /// スクロールしても届くよう、地点と操作ボタンはナビゲーションバーに置く。
    @ToolbarContentBuilder
    private var headerToolbar: some ToolbarContent {
        // 明るいカードが下をくぐっても読めるよう、地点もボタンと同じガラスの台に載せる。
        ToolbarItem(placement: .topBarLeading) {
            if let onShowLocation {
                Button(action: onShowLocation) {
                    locationLabel
                        .padding(.horizontal, Spacing.xxs)
                }
                .accessibilityHint(L10n.tr("場所タブを開きます"))
            } else {
                locationLabel
                    .padding(.horizontal, Spacing.xxs)
            }
        }

        ToolbarItemGroup(placement: .topBarTrailing) {
            calendarButton
            settingsButton
        }
    }

    private var locationLabel: some View {
        HStack(spacing: Spacing.xxs) {
            Image(systemName: AppIcons.Navigation.locationPin)
                .accessibilityHidden(true)
            Text(viewModel.locationText(detailViewModel.locationName))
                .lineLimit(1)
            if let temperatureText = detailViewModel.currentTemperatureText {
                Text(verbatim: "· \(temperatureText)")
                    .monospacedDigit()
                    .lineLimit(1)
                    .fixedSize()
                    .accessibilityLabel(
                        detailViewModel.currentTemperatureAccessibilityLabel ?? temperatureText
                    )
            }
        }
        .font(.footnote)
        // ツールバーは項目を最小幅まで詰めるため、地点名が省略されないよう内容の幅を保つ（長い名前は上限で切る）。
        .frame(maxWidth: toolbarLocationMaxWidth, alignment: .leading)
        .fixedSize(horizontal: true, vertical: false)
        .accessibilityElement(children: .combine)
    }

    /// 地点名に使える最大幅。幅の狭い端末では右側の 2 つのボタンに届かないよう、画面幅に対する割合で抑える。
    private var toolbarLocationMaxWidth: CGFloat {
        guard containerWidth > 0 else { return IOSDesignTokens.Today.toolbarLocationMaxWidth }
        return min(
            IOSDesignTokens.Today.toolbarLocationMaxWidth,
            containerWidth * IOSDesignTokens.Today.toolbarLocationMaxWidthFraction
        )
    }

    /// 今夜以外の夜を表示しているときだけ出す、今夜へ戻る操作。
    @ViewBuilder
    private var returnToTonightButton: some View {
        if !isSelectedNightTonight {
            Button {
                returnToTonightFeedbackTrigger += 1
                detailViewModel.selectedDate = detailViewModel.currentObservationDate()
            } label: {
                Label(L10n.tr("今夜に戻る"), systemImage: "arrow.uturn.backward")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(HeaderStyle.primaryTextColor)
                    .lineLimit(1)
                    .padding(.horizontal, Spacing.xs)
                    .padding(.vertical, IOSDesignTokens.Today.modeCapsuleVerticalPadding)
                    .background(HeaderStyle.prominentCapsuleFill, in: Capsule())
                    .frame(minHeight: IOSDesignTokens.minimumTapTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    private var observationModeButton: some View {
        Button {
            presentedSheet = .observationMode
        } label: {
            HStack(spacing: Spacing.xxs) {
                Label(
                    L10n.tr(observationModePreference.mode.shortTitleKey),
                    systemImage: observationModePreference.mode.iconSystemName
                )
                // 選択肢が開くことを示す。
                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.semibold))
                    .accessibilityHidden(true)
            }
                .font(.caption.weight(.semibold))
                .foregroundStyle(HeaderStyle.primaryTextColor)
                .lineLimit(1)
                .padding(.horizontal, Spacing.xs)
                .padding(.vertical, IOSDesignTokens.Today.modeCapsuleVerticalPadding)
                .background(HeaderStyle.capsuleFill, in: Capsule())
                // 見た目のカプセルは小さいまま、当たり判定だけ 44pt に広げる。
                .frame(minHeight: IOSDesignTokens.minimumTapTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(L10n.tr("observation.mode.change"))
        .accessibilityHint(L10n.tr(observationModePreference.mode.descriptionKey))
    }

    private var calendarButton: some View {
        Button {
            calendarDraftDate = detailViewModel.selectedDate
            presentedSheet = .calendar
        } label: {
            Image(systemName: "calendar")
        }
        .accessibilityLabel(L10n.tr("日付を選択"))
    }

    private var settingsButton: some View {
        Button {
            presentedSheet = .settings
        } label: {
            Image(systemName: "gearshape.fill")
        }
        .accessibilityLabel(L10n.tr("設定を開く"))
        .accessibilityHint(L10n.tr("アプリ全体の表示設定を変更します"))
    }

    private enum HeaderStyle {
        static let primaryTextColor = Color.white
        static let capsuleFill = Color.white.opacity(0.14)
        /// 「今夜に戻る」のように目立たせたいカプセルの地色。
        static let prominentCapsuleFill = Color.white.opacity(0.28)
    }

    // MARK: - 読み込み中

    /// 読み込み中は内容と同じ並びの仮ブロックを置き、データ到着時に配置が動かないようにする。
    private var loadingPlaceholder: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            placeholderBlock(height: IOSDesignTokens.Today.loadingHeroHeight)
            placeholderBlock(height: IOSDesignTokens.Today.loadingTimelineHeight)
                // 内容の表示時と同じ位置で下端を測り、空の背景の高さが到着時に変わらないようにする。
                .onGeometryChange(for: CGFloat.self) { proxy in
                    proxy.frame(in: .named(Self.scrollContentSpace)).maxY
                } action: { bottom in
                    skyContentBottom = bottom
                }
            LazyVGrid(
                columns: summaryGridColumns,
                spacing: IOSDesignTokens.Today.gridSpacing
            ) {
                ForEach(0..<4, id: \.self) { _ in
                    placeholderBlock(height: IOSDesignTokens.Today.loadingGridCardHeight)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L10n.tr("読み込み中"))
    }

    /// 仮ブロック。伏せ字にした見出しと値を載せ、何かが入る場所だと分かるようにする。
    private func placeholderBlock(height: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text(verbatim: PlaceholderText.title)
                .font(.footnote)
            Text(verbatim: PlaceholderText.value)
                .font(.title3)
        }
        .redacted(reason: .placeholder)
        .padding(Layout.cardPadding)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .frame(height: height, alignment: .topLeading)
        .cardSurface(cornerRadius: Layout.cardCornerRadius)
    }

    /// 伏せ字の幅を決めるためだけの文字列。表示も読み上げもされない。
    private enum PlaceholderText {
        static let title = "----------"
        static let value = "------"
    }

    @ViewBuilder
    private func sheetView(for sheet: PresentedSheet) -> some View {
        switch sheet {
        case .calendar:
            NavigationStack {
                // 日付セルを 44pt にすると中サイズのシートに 6 週分が収まらない端末があるため、スクロールできるようにする。
                ScrollView {
                    CalendarView(
                        selectedDate: $calendarDraftDate,
                        timeZone: detailViewModel.selectedTimeZone,
                        cellHeight: IOSDesignTokens.Today.calendarCellHeight,
                        today: detailViewModel.currentObservationDate()
                    )
                    .padding(.horizontal, Spacing.xs)
                }
                .navigationTitle("日付を選択")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        // 下書きの選択を現在の観測日へ戻す。確定は「完了」で行う。
                        Button(L10n.tr("今日")) {
                            calendarDraftDate = detailViewModel.currentObservationDate()
                        }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("完了") {
                            detailViewModel.selectedDate = calendarDraftDate
                            presentedSheet = nil
                        }
                    }
                }
            }
            .presentationDetents([.medium, .large])
        case .observationMode:
            NavigationStack {
                iOSObservationModeSelectionView(observationModePreference: observationModePreference) {
                    observationModeFeedbackTrigger += 1
                }
            }
            .presentationDetents([.medium, .large])
        case .settings:
            iOSSettingsSheetView(favoriteSyncReconciler: favoriteSyncReconciler)
        }
    }
}

private extension iOSTodayView {
    /// sheet の種類を識別する。
    enum PresentedSheet: String, Identifiable {
        case calendar
        case observationMode
        case settings

        var id: String { rawValue }
    }
}

/// 観測モードの選択を行う sheet。
private struct iOSObservationModeSelectionView: View {
    @Environment(\.dismiss) private var dismiss
    let observationModePreference: ObservationModePreference
    /// モードを選んだ直後に呼ぶ。sheet は閉じてしまうため、触覚フィードバックは呼び出し側で鳴らす。
    let onSelect: () -> Void

    var body: some View {
        List {
            ForEach(ObservationMode.allCases) { mode in
                let isSelected = observationModePreference.mode == mode
                Button {
                    observationModePreference.mode = mode
                    onSelect()
                    dismiss()
                } label: {
                    VStack(alignment: .leading, spacing: Spacing.xxs) {
                        HStack(spacing: Spacing.xs) {
                            Label(L10n.tr(mode.titleKey), systemImage: mode.iconSystemName)
                                .foregroundStyle(.primary)
                            Spacer()
                            if isSelected {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(.tint)
                                    .accessibilityHidden(true)
                            }
                        }
                        Text(L10n.tr(mode.descriptionKey))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.leading)
                    }
                    .padding(.vertical, Spacing.xxs)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .navigationTitle(L10n.tr("observation.mode.sectionTitle"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(L10n.tr("閉じる")) {
                    dismiss()
                }
            }
        }
    }
}

/// 設定画面を表示する sheet。
private struct iOSSettingsSheetView: View {
    @Environment(\.dismiss) private var dismiss
    let favoriteSyncReconciler: FavoriteSyncReconciler?

    var body: some View {
        NavigationStack {
            SettingsView(favoriteSyncReconciler: favoriteSyncReconciler) {
                Section(L10n.tr("コンパス")) {
                    NavigationLink {
                        iOSCompassCalibrationStandaloneView()
                    } label: {
                        Label(L10n.tr("コンパスキャリブレーション"), systemImage: "location.north.fill")
                    }
                }
            }
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("完了") {
                            dismiss()
                        }
                    }
                }
        }
    }
}

#if DEBUG
#Preview("Today - Loading") {
    iOSTodayView(detailViewModel: IOSPreviewFactory.detailViewModel(for: .loading))
}

#Preview("Today - Empty") {
    iOSTodayView(detailViewModel: IOSPreviewFactory.detailViewModel(for: .empty))
}

#Preview("Today - Content") {
    iOSTodayView(detailViewModel: IOSPreviewFactory.detailViewModel(for: .content))
}
#endif

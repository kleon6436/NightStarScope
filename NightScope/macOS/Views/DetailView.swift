import SwiftUI

/// 選択中の日付に対する詳細情報をまとめるメイン詳細ビュー。
struct DetailView: View {
    let viewModel: DetailViewModel
    let observationModePreference: ObservationModePreference
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.openWindow) private var openWindow

    @State private var starGazingIndexCardViewModel: StarGazingIndexCardViewModel
    @State private var nightWeatherCardViewModel: NightWeatherCardViewModel
    @State private var upcomingGridViewModel: UpcomingNightsGridViewModel
    /// ヒーロー帯の実測の高さ。縦積みに切り替わっても空のグラデーションで覆えるようにする。
    @State private var heroBandHeight: CGFloat = 0
    /// ツールバー背景を隠しているぶん、上端の安全領域も空で覆う。
    @State private var topSafeAreaInset: CGFloat = 0

    init(
        viewModel: DetailViewModel,
        observationModePreference: ObservationModePreference
    ) {
        self.viewModel = viewModel
        self.observationModePreference = observationModePreference
        _starGazingIndexCardViewModel = State(
            wrappedValue: StarGazingIndexCardViewModel(
                lightPollutionService: viewModel.lightPollutionService
            )
        )
        _nightWeatherCardViewModel = State(wrappedValue: NightWeatherCardViewModel())
        _upcomingGridViewModel = State(wrappedValue: UpcomingNightsGridViewModel(detailViewModel: viewModel))
    }

    var body: some View {
        Group {
            if viewModel.nightSummary == nil && !viewModel.isCalculating {
                emptyContent
            } else {
                detailContent(summary: viewModel.nightSummary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // NightScope は没入型体験を重視するため、HIG 例外として
        // ウィンドウツールバー背景を一時的に非表示にしている。
        .toolbarBackground(.hidden, for: .windowToolbar)
        .toolbar {
            toolbarContent
        }
        // ウィンドウメニューや Mission Control で観測地を見分けられるよう、ウィンドウ名を観測地にする。
        // ツールバーはタイトル非表示のため、見た目は変わらない。
        .navigationTitle(windowTitle)
        .overlay(alignment: .bottom) {
            DetailErrorOverlay(
                weatherErrorMessage: viewModel.weatherErrorMessage,
                hasLightPollutionError: viewModel.hasLightPollutionError,
                retryWeatherAction: viewModel.retryWeatherInBackground,
                retryLightPollutionAction: viewModel.retryLightPollutionInBackground
            )
        }
        .animation(reduceMotion ? .none : .standard, value: viewModel.hasWeatherError)
        .animation(reduceMotion ? .none : .standard, value: viewModel.hasLightPollutionError)
    }

    /// 当夜の詳細。計算中で当夜の集計がまだ無い間（観測地の変更直後など）も同じ ScrollView を使い、
    /// ヒーロー帯と要約カードだけをプレースホルダにする。ビューを差し替えるとスクロール位置と予報表が失われる。
    private func detailContent(summary: NightSummary?) -> some View {
        let weather = viewModel.currentWeather
        let displayedSummary = summary ?? .placeholder
        let isPlaceholder = summary == nil
        return skyBackdrop {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.md) {
                    Group {
                        heroBand(summary: displayedSummary, weather: weather)
                            .onGeometryChange(for: CGFloat.self) { proxy in
                                proxy.size.height
                            } action: { height in
                                heroBandHeight = height
                            }
                        summarySection(
                            summary: displayedSummary,
                            weather: weather,
                            isWeatherLoading: viewModel.isWeatherLoading
                        )
                    }
                    .redacted(reason: isPlaceholder ? .placeholder : [])
                    // 仮の値を読み上げさせない。計算中であることはツールバーの進行表示が伝える。
                    .accessibilityHidden(isPlaceholder)
                    UpcomingNightsGrid(viewModel: upcomingGridViewModel)
                    MeteorShowerCalendarView(
                        selectedDate: viewModel.selectedDate,
                        timeZone: viewModel.selectedTimeZone,
                        today: viewModel.currentObservationDate()
                    )
                    if let summary {
                        PlanetVisibilityView(
                            selectedDate: viewModel.selectedDate,
                            location: summary.location,
                            timeZone: viewModel.selectedTimeZone,
                            isTonight: isSelectedNightTonight
                        )
                    }
                }
                .padding(Spacing.md)
            }
        }
    }

    /// 選択中の夜が現在の観測夜（今夜）か。予報から別の夜を選んでいるときは false。
    private var isSelectedNightTonight: Bool {
        ObservationTimeZone.isDate(
            viewModel.selectedDate,
            inSameDayAs: viewModel.currentObservationDate(),
            timeZone: viewModel.selectedTimeZone
        )
    }

    private var emptyContent: some View {
        ContentUnavailableView(
            "データがありません",
            systemImage: AppIcons.Astronomy.moonStars,
            description: Text("場所と日付を選択してください")
        )
    }

    /// スクロール内容の背後に夜空のグラデーションを敷く。
    /// ツールバー背景を隠しているため、上端の安全領域まで伸ばして地続きに見せる。
    private func skyBackdrop<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        ZStack(alignment: .top) {
            SkyGradientBackground(height: skyBackgroundHeight)
                .backgroundExtensionEffect()
                .ignoresSafeArea(.container, edges: .top)
            content()
        }
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.safeAreaInsets.top
        } action: { inset in
            topSafeAreaInset = inset
        }
    }

    /// ヒーロー帯の文字は白なので、帯の下端までを暗い空で覆える高さにする。
    private var skyBackgroundHeight: CGFloat {
        max(
            HeroLayout.backgroundHeight,
            SkyGradientBackground.height(
                coveringContentHeight: topSafeAreaInset + Spacing.md + heroBandHeight
            )
        )
    }

    /// ウィンドウ名。観測地が決まるまではアプリ名を出す。
    private var windowTitle: String {
        viewModel.locationName.isEmpty ? AppDisplayName.current : viewModel.locationName
    }

    private func showStarMap() {
        openWindow(id: StarMapWindowView.windowID)
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .principal) {
            locationTitleBar
        }
        // Liquid Glass（macOS 26）ではツールバー項目にシステムがガラス背景を付け、
        // 同じ ToolbarItemGroup の項目を 1 枚のガラスにまとめる。
        // ボタン個別にガラススタイルを当てると二重のガラスになるため付けず、
        // 役割ごとにグループを分けて ToolbarSpacer で区切る。
        // 幅が足りないときは別ウィンドウを開くボタン群から畳み、更新と観測モードは最後まで残す。
        ToolbarSpacer(.fixed, placement: .primaryAction)
        ToolbarItem(placement: .primaryAction) {
            refreshButton
        }
        .preferredVisibilityPriority(.high)
        ToolbarSpacer(.fixed, placement: .primaryAction)
        ToolbarItemGroup(placement: .primaryAction) {
            starMapButton
            lunarCalendarButton
            dashboardButton
        }
        .preferredVisibilityPriority(.low)
        ToolbarSpacer(.fixed, placement: .primaryAction)
        ToolbarItem(placement: .primaryAction) {
            ObservationModeMenu(observationModePreference: observationModePreference)
        }
        .preferredVisibilityPriority(.high)
    }

    private var starMapButton: some View {
        Button(action: showStarMap) {
            Label("星空マップ", systemImage: AppIcons.Astronomy.sparkles)
        }
        .disabled(viewModel.isCalculating)
        .help(Self.tooltip(L10n.tr("星空マップを表示"), shortcut: "⇧⌘S"))
        .accessibilityHint(L10n.tr("選択した日付の星空マップを開きます"))
    }

    private var lunarCalendarButton: some View {
        Button {
            openWindow(id: LunarCalendarWindowView.windowID)
        } label: {
            Label("月齢カレンダー", systemImage: AppIcons.Astronomy.moonPhaseWaxingCrescent)
        }
        .help(Self.tooltip(L10n.tr("月齢カレンダーを表示"), shortcut: "⇧⌘M"))
        .accessibilityHint(L10n.tr("月の満ち欠けを月ごとに表示するウィンドウを開きます"))
    }

    private var refreshButton: some View {
        Button {
            viewModel.refreshExternalDataInBackground()
        } label: {
            // 更新中もボタンの幅を変えないよう、アイコンの上に進行表示を重ねる（ダッシュボードと同じ見せ方）。
            Label("データを更新", systemImage: "arrow.clockwise")
                .opacity(viewModel.isWeatherLoading ? 0 : 1)
                .overlay {
                    if viewModel.isWeatherLoading {
                        ProgressView()
                            .controlSize(.small)
                    }
                }
        }
        .disabled(viewModel.isWeatherLoading)
        .help(Self.tooltip(L10n.tr("データを更新"), shortcut: "⌘R"))
    }

    /// ツールバーのツールチップ。メニューと同じショートカットを添える。
    private static func tooltip(_ title: String, shortcut: String) -> String {
        "\(title) (\(shortcut))"
    }

    private var dashboardButton: some View {
        Button {
            openWindow(id: DashboardWindowView.windowID)
        } label: {
            Label(L10n.tr("複数地点ダッシュボード"), systemImage: "square.grid.2x2")
        }
        .help(Self.tooltip(L10n.tr("複数地点ダッシュボード"), shortcut: "⇧⌘D"))
    }

    // MARK: - Location Title Bar

    private var locationTitleBar: some View {
        HStack(alignment: .lastTextBaseline, spacing: Spacing.sm) {
            Text(viewModel.locationName)
                .font(.headline)
                .lineLimit(1)
                .truncationMode(.tail)
                // 長い地名でツールバーのボタンが押し出されないよう、幅に上限を置く。
                .frame(maxWidth: LayoutMacOS.toolbarLocationNameMaxWidth)
                .help(viewModel.locationName)
            Text(
                DateFormatters.yearMonthDayWeekdayString(
                    from: viewModel.displayedDate,
                    timeZone: viewModel.selectedTimeZone
                )
            )
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            if let temperatureText = viewModel.currentTemperatureText {
                Text(temperatureText)
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .accessibilityLabel(viewModel.currentTemperatureAccessibilityLabel ?? temperatureText)
            }
            // 出し入れすると中央のタイトルが左右に動くため、常に場所を取っておく。
            ProgressView()
                .controlSize(.small)
                .opacity(viewModel.isCalculating ? 1 : 0)
                .accessibilityLabel(L10n.tr("観測条件を計算中"))
                .accessibilityHidden(!viewModel.isCalculating)
        }
        .fixedSize(horizontal: true, vertical: false)
        .padding(.horizontal, Spacing.sm)
        .padding(.vertical, Spacing.xs)
    }

    // MARK: - Hero Band

    /// 星空指数の結論（左）と夜のタイムライン（右）を空の上に並べる。
    /// 900pt 未満では 2 列に収まらないため、縦積みへ切り替える。
    private func heroBand(summary: NightSummary, weather: DayWeatherSummary?) -> some View {
        let index = viewModel.displayedStarGazingIndex
        let verdict = NightVerdictPresentation(
            index: index,
            summary: summary,
            weather: weather,
            hasReliableWeather: weather != nil && !viewModel.isCurrentWeatherCoverageIncomplete,
            isTonight: isSelectedNightTonight
        )
        let timeline = NightTimelineModel(
            summary: summary,
            nighttimeHours: weather?.nighttimeHours ?? []
        )
        let hero = TonightHeroView(
            index: index,
            verdict: verdict,
            isCalculating: viewModel.isCalculating
        )
        let timelineView = NightTimelineView(model: timeline, style: .onSky)

        return ViewThatFits(in: .horizontal) {
            HStack(alignment: .bottom, spacing: Spacing.lg) {
                hero
                    .frame(
                        minWidth: HeroLayout.heroMinWidth,
                        maxWidth: HeroLayout.heroMaxWidth,
                        alignment: .leading
                    )
                timelineView
                    .frame(minWidth: HeroLayout.timelineMinWidth)
            }

            VStack(alignment: .leading, spacing: Spacing.sm) {
                hero
                    .frame(maxWidth: HeroLayout.heroMaxWidth, alignment: .leading)
                timelineView
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Summary

    /// 要約カード 4 枚と星空指数の内訳を、空の下のコンテンツ層へまとめる。
    private func summarySection(
        summary: NightSummary,
        weather: DayWeatherSummary?,
        isWeatherLoading: Bool
    ) -> some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            GlassEffectContainer {
                ViewThatFits(in: .horizontal) {
                    MacSummaryCardsWide(
                        summary: summary,
                        weather: weather,
                        isWeatherLoading: isWeatherLoading,
                        isForecastOutOfRange: viewModel.isCurrentWeatherForecastOutOfRange,
                        isCoverageIncomplete: viewModel.isCurrentWeatherCoverageIncomplete,
                        weatherViewModel: nightWeatherCardViewModel
                    )
                    MacSummaryCardsWrapped(
                        summary: summary,
                        weather: weather,
                        isWeatherLoading: isWeatherLoading,
                        isForecastOutOfRange: viewModel.isCurrentWeatherForecastOutOfRange,
                        isCoverageIncomplete: viewModel.isCurrentWeatherCoverageIncomplete,
                        weatherViewModel: nightWeatherCardViewModel
                    )
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            if let index = viewModel.displayedStarGazingIndex {
                IndexBreakdownView(
                    index: index,
                    lightPollutionViewModel: starGazingIndexCardViewModel,
                    layout: .row
                )
                .padding(Layout.cardPadding)
                .frame(maxWidth: .infinity, alignment: .leading)
                .cardSurface()
            }

            // 帰属表示は直下の 9 日予報見出し行に集約する（同一画面で 2 つ並ぶのを避ける）。
        }
    }

}

private enum HeroLayout {
    /// 空のグラデーションの高さ。ツールバー領域とヒーロー帯をちょうど覆う。
    static let backgroundHeight: CGFloat = 300
    /// 2 列レイアウトを維持するために必要な左カラムの最小幅。
    static let heroMinWidth: CGFloat = 400
    /// 左カラムの最大幅。これ以上広げると数値と見出しが離れすぎる。
    static let heroMaxWidth: CGFloat = 440
    /// 2 列レイアウトを維持するために必要な右カラムの最小幅。
    static let timelineMinWidth: CGFloat = 468
}

private enum MacSummaryCardLayout {
    static let minimumWidth: CGFloat = LayoutMacOS.summaryCardMinWidth
}

private struct MacSummaryCardsWide: View {
    let summary: NightSummary
    let weather: DayWeatherSummary?
    let isWeatherLoading: Bool
    let isForecastOutOfRange: Bool
    let isCoverageIncomplete: Bool
    let weatherViewModel: NightWeatherCardViewModel

    var body: some View {
        LazyVGrid(
            columns: [
                GridItem(.flexible(minimum: MacSummaryCardLayout.minimumWidth), spacing: Spacing.xs),
                GridItem(.flexible(minimum: MacSummaryCardLayout.minimumWidth), spacing: Spacing.xs),
                GridItem(.flexible(minimum: MacSummaryCardLayout.minimumWidth), spacing: Spacing.xs),
                GridItem(.flexible(minimum: MacSummaryCardLayout.minimumWidth), spacing: Spacing.xs)
            ],
            alignment: .leading,
            spacing: Spacing.xs
        ) {
            DarkTimeCard(summary: summary, weather: weather, style: .compact)
            NightWeatherCard(
                weather: weather,
                isLoading: isWeatherLoading,
                isForecastOutOfRange: isForecastOutOfRange,
                isCoverageIncomplete: isCoverageIncomplete,
                errorMessage: nil,
                viewModel: weatherViewModel,
                style: .compact
            )
            MoonPhaseCard(summary: summary, style: .compact)
            MilkyWaySummaryCard(summary: summary, style: .compact)
        }
    }
}

private struct MacSummaryCardsWrapped: View {
    let summary: NightSummary
    let weather: DayWeatherSummary?
    let isWeatherLoading: Bool
    let isForecastOutOfRange: Bool
    let isCoverageIncomplete: Bool
    let weatherViewModel: NightWeatherCardViewModel

    var body: some View {
        LazyVGrid(
            // 4 列に収まらない幅では 2×2 にそろえる。幅任せに折り返すと 3 枚 + 1 枚の半端な並びになる。
            columns: [
                GridItem(.flexible(minimum: MacSummaryCardLayout.minimumWidth), spacing: Spacing.xs),
                GridItem(.flexible(minimum: MacSummaryCardLayout.minimumWidth), spacing: Spacing.xs)
            ],
            alignment: .leading,
            spacing: Spacing.xs
        ) {
            DarkTimeCard(summary: summary, weather: weather, style: .compact)
            NightWeatherCard(
                weather: weather,
                isLoading: isWeatherLoading,
                isForecastOutOfRange: isForecastOutOfRange,
                isCoverageIncomplete: isCoverageIncomplete,
                errorMessage: nil,
                viewModel: weatherViewModel,
                style: .compact
            )
            MoonPhaseCard(summary: summary, style: .compact)
            MilkyWaySummaryCard(summary: summary, style: .compact)
        }
    }
}

/// 星空マップの macOS ウィンドウ本体。キャンバスの下に時刻操作と状態表示をまとめる。
struct StarMapWindowView: View {
    var viewModel: StarMapViewModel

    static let windowID = "starMap"

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            StarMapCanvasView(viewModel: viewModel)
                .frame(
                    minWidth: LayoutMacOS.starMapWindowMinWidth,
                    minHeight: LayoutMacOS.starMapCanvasMinHeight
                )
                // 選んだ天体は種別によらず左下のカードで示す。表示時刻が進んでも仰角・方位が追従する。
                .overlay(alignment: .bottomLeading) {
                    if let object = viewModel.selectedObject {
                        StarMapSelectionInfoView(object: object) {
                            viewModel.clearSelection()
                        }
                        .padding(Spacing.xs)
                        .frame(maxWidth: LayoutMacOS.starMapSelectionCardMaxWidth)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: Layout.innerCornerRadius))
                        .padding(Spacing.sm)
                        .environment(\.colorScheme, .dark)
                        .transition(.opacity)
                    }
                }
                .animation(reduceMotion ? nil : .standard, value: viewModel.selectionTarget)

            Divider()
            bottomBar
        }
        .frame(minWidth: LayoutMacOS.starMapWindowMinWidth, minHeight: LayoutMacOS.starMapWindowMinHeight)
        .navigationTitle(L10n.tr("星空マップ"))
        // ウィンドウが出ている間だけ、サイドバー地図の視野オーバーレイを有効にする。
        .onAppear {
            viewModel.isStarMapOpen = true
            // 初回は初期化、開き直したときは表示時刻を保ったまま再同期する（現在時刻に追従中ならすぐ追いつく）。
            viewModel.refreshPresentationOnAppear()
        }
        .onDisappear {
            viewModel.finalizeTransientInteractionState()
            viewModel.isStarMapOpen = false
        }
    }

    /// ステータスと操作を 1 本にまとめたウィンドウ下部のバー。
    private var bottomBar: some View {
        VStack(spacing: Spacing.xs) {
            controlRow
            timelineRow
        }
        .padding(.horizontal, Spacing.sm)
        .padding(.vertical, Spacing.xs)
    }

    /// 時刻・日付・ステータス・操作ボタンを 1 行に並べる。
    private var controlRow: some View {
        HStack(spacing: Spacing.xs) {
            Text(viewModel.displayTimeString)
                .font(.title2.weight(.semibold))
                .monospacedDigit()

            DatePicker(L10n.tr("観測日"), selection: observationDateBinding, displayedComponents: [.date])
                .labelsHidden()
                .datePickerStyle(.compact)
                // 観測日は観測地のタイムゾーン基準の暦日なので、端末ではなく観測地のタイムゾーンで表示・選択する。
                .environment(\.timeZone, viewModel.observationTimeZone)
                .fixedSize()

            Spacer()

            MacStarMapStatusChips(viewModel: viewModel)

            Button {
                viewModel.resetToNow()
            } label: {
                Text("現在")
                    .font(.caption.weight(.semibold))
            }
            .buttonStyle(.glass)
            .controlSize(.small)
            .buttonBorderShape(.capsule)
            .frame(height: StarMapLayout.macControlRowHeight)
            .help(L10n.tr("現在時刻に戻す（日中は今夜の日没）"))

            Button(action: viewModel.resetToNorth) {
                Text("北を向く")
                    .font(.caption.weight(.semibold))
            }
            .buttonStyle(.glass)
            .controlSize(.small)
            .buttonBorderShape(.capsule)
            .frame(height: StarMapLayout.macControlRowHeight)
            .help(L10n.tr("北を向き、地平線を下端付近に合わせてリセット  [N]"))
        }
        .frame(minHeight: StarMapLayout.macControlRowHeight)
    }

    /// ヒートバーと時刻スライダーを重ねた時間軸行。
    private var timelineRow: some View {
        // macOS の Slider つまみは iOS より大きいため、iOS より広めの間隔を取る。
        VStack(alignment: .leading, spacing: Spacing.xs) {
            ObservationHeatBarView(
                observationConditionTimeline: viewModel.observationConditionTimeline,
                sliderFraction: viewModel.timeSliderFraction,
                currentMoonAltitude: viewModel.moonAltitude,
                currentMoonPhase: viewModel.moonPhase,
                currentSunAltitude: viewModel.sunAltitude,
                currentTimeText: viewModel.displayTimeString
            )
            // Slider のつまみ半径ぶん内側に寄せ、スライダーのトラック端と揃える。
            .padding(.horizontal, StarMapLayout.macHeatBarTrackInset)

            if !viewModel.isTimeSliderAvailable {
                Text("この日は日没と日の出がないため、時刻を動かせません")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            // step を付けると macOS の Slider は目盛りを描き、数百分ぶんが帯のように並ぶ。丸めは ViewModel が行う。
            Slider(
                value: timeSliderBinding,
                in: viewModel.timeSliderRange,
                onEditingChanged: timeSliderEditingChanged
            )
            .labelsHidden()
            .disabled(!viewModel.isTimeSliderAvailable)
            .accessibilityLabel(L10n.tr("時刻"))
            .accessibilityValue(viewModel.displayTimeString)
        }
    }

    private var timeSliderBinding: Binding<Double> {
        Binding(
            get: { viewModel.timeSliderMinutes },
            set: { viewModel.setTimeSliderMinutes($0) }
        )
    }

    private var observationDateBinding: Binding<Date> {
        Binding(
            get: { viewModel.observationDate },
            set: { viewModel.setObservationDate($0) }
        )
    }

    private func timeSliderEditingChanged(_ isEditing: Bool) {
        if isEditing {
            viewModel.beginTimeSliderInteraction()
        } else {
            viewModel.endTimeSliderInteraction()
        }
    }
}

/// 方位・仰角・視野・地形・月・流星群のチップ列。
/// 視点（方位・仰角・視野）はパン・ズームで高頻度に変わるため、ウィンドウ全体ではなくこのビューだけが追跡する。
private struct MacStarMapStatusChips: View {
    let viewModel: StarMapViewModel

    var body: some View {
        // 幅が足りないときは、視点に関係の薄いチップから順に外す。
        ViewThatFits(in: .horizontal) {
            chipRow(showsMeteor: true, showsMoon: true, showsTerrain: true)
            chipRow(showsMeteor: false, showsMoon: true, showsTerrain: true)
            chipRow(showsMeteor: false, showsMoon: false, showsTerrain: true)
            chipRow(showsMeteor: false, showsMoon: false, showsTerrain: false)
        }
        .lineLimit(1)
        .layoutPriority(-1)
    }

    private func chipRow(showsMeteor: Bool, showsMoon: Bool, showsTerrain: Bool) -> some View {
        HStack(spacing: StarMapLayout.macStatusChipSpacing) {
            statusChip(
                systemImage: "location.north.circle",
                text: StarMapPresentation.azimuthName(for: viewModel.viewAzimuth)
                    + " " + DisplayFormat.degrees(viewModel.viewAzimuth, fractionDigits: 0),
                tint: .secondary
            )

            statusChip(
                systemImage: "arrow.up.circle",
                text: L10n.format("仰角 %.0f°", viewModel.viewAltitude),
                tint: .secondary
            )

            statusChip(
                systemImage: "viewfinder",
                text: L10n.format("視野 %.0f°", viewModel.fov),
                tint: .secondary
            )

            if viewModel.isShowingSunsetInsteadOfCurrentTime {
                statusChip(
                    systemImage: "sunset",
                    text: L10n.tr("日中のため日没時刻を表示中"),
                    tint: .orange
                )
            }

            if showsTerrain {
                statusChip(
                    systemImage: viewModel.terrainFetchState.systemImageName,
                    text: viewModel.terrainFetchState.statusText,
                    tint: terrainStatusColor
                )
                .accessibilityLabel(L10n.format("地形データ状態: %@", viewModel.terrainFetchState.statusText))
            }

            if showsMoon, viewModel.moonAltitude > 0 {
                statusChip(
                    systemImage: "moon.fill",
                    text: L10n.format("月 %.0f°", viewModel.moonAltitude),
                    tint: .primary.opacity(0.8)
                )
            }

            if showsMeteor, let meteorStatus {
                statusChip(
                    systemImage: AppIcons.Astronomy.sparkles,
                    text: meteorStatus.text,
                    tint: meteorStatus.tint
                )
            }
        }
    }

    private func statusChip(systemImage: String, text: String, tint: Color) -> some View {
        HStack(spacing: Spacing.xxs) {
            Image(systemName: systemImage)
            Text(text)
        }
        .font(.caption)
        .foregroundStyle(tint)
        .accessibilityElement(children: .combine)
    }

    /// 活動中の流星群を優先し、無ければ次の流星群を返す。
    private var meteorStatus: (text: String, tint: Color)? {
        if let radiant = viewModel.meteorShowerRadiants.first {
            return (
                L10n.format("%@活動中", radiant.shower.localizedName),
                StarMapPalette.meteorAccentOnSurface
            )
        }
        if let next = viewModel.nextMeteorShower {
            return (
                StarMapViewModel.nextMeteorShowerText(name: next.shower.localizedName, daysUntilPeak: next.daysUntilPeak),
                .secondary
            )
        }
        return nil
    }

    private var terrainStatusColor: Color {
        switch viewModel.terrainFetchState {
        case .idle, .loading:
            .secondary
        case .available:
            StarMapPalette.terrainAvailable
        case .unavailable:
            .orange
        }
    }
}

// MARK: - Toolbar Visibility Priority

/// ツールバー項目の表示優先度。`ToolbarItemVisibilityPriority` は macOS 26.1 以降のため独自の値で受ける。
private enum ToolbarItemPriority {
    case low
    case high
}

private extension ToolbarContent {
    /// 幅が足りないときに畳む順番を指定する。macOS 26.0 では何もしない。
    @ToolbarContentBuilder
    func preferredVisibilityPriority(_ priority: ToolbarItemPriority) -> some ToolbarContent {
        if #available(macOS 26.1, *) {
            visibilityPriority(priority == .high ? .high : .low)
        } else {
            self
        }
    }
}

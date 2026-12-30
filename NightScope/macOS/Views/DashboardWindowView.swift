import SwiftUI
import AppKit

/// 複数地点ダッシュボードの macOS ウィンドウ本体。
struct DashboardWindowView: View {
    @State private var viewModel: DashboardViewModel
    @State private var mapSnapshotCache = MapSnapshotCache()
    @State private var isShowingLocationPicker = false
    @State private var dismissedErrorMessage: String?
    @State private var dismissedSwap: DashboardViewModel.SwappedSelection?
    @AccessibilityFocusState private var isSwapUndoFocused: Bool
    @ScaledMetric(relativeTo: .body) private var adaptiveGridMinimumWidth: CGFloat = 360
    @Environment(\.openWindow) private var openWindow
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    static let windowID = "dashboard"

    let dependencies: DashboardSceneDependencies

    init(dependencies: DashboardSceneDependencies) {
        self.dependencies = dependencies
        let dashboardComparisonController = ComparisonController(
            favoriteStore: dependencies.appController.favoriteStore,
            weatherService: dependencies.appController.weatherService,
            lightPollutionService: dependencies.appController.lightPollutionService,
            calculationService: dependencies.appController.calculationService
        )
        _viewModel = State(
            wrappedValue: DashboardViewModel(
                comparisonController: dashboardComparisonController,
                favoriteStore: dependencies.appController.favoriteStore,
                observationModeProvider: { [preference = dependencies.observationModePreference] in preference.mode }
            )
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.sm) {
                    DashboardSearchSection(viewModel: viewModel)

                    swapBanner
                    errorBanner

                    stateContent
                }
                .padding(Spacing.md)
                .frame(maxWidth: .infinity, alignment: .leading)
                // 帯の出入りでカードが跳ねないよう、位置の変化をなめらかにつなぐ。
                .animation(bannerAnimation, value: visibleSwap)
                .animation(bannerAnimation, value: visibleErrorMessage)
            }

            footer
                .padding([.horizontal, .bottom], Spacing.md)
        }
        .frame(minWidth: LayoutMacOS.dashboardMinWidth, minHeight: LayoutMacOS.dashboardMinHeight)
        .navigationTitle(L10n.tr("複数地点ダッシュボード"))
        .toolbar {
            toolbarContent
        }
        // メニューの「データを更新」（⌘R）と「場所を検索」（⌘F）をこのウィンドウでも使えるようにする。
        .focusedSceneValue(\.refreshAction, availableRefreshAction)
        .focusedSceneValue(\.focusSearchAction, { viewModel.requestSearchFocus() })
        .onAppear {
            Task {
                await viewModel.refresh()
            }
        }
        // 開いたままにすると列の日付と「今夜の観測ウィンドウ」が前日のまま残るため、
        // 前面に戻ったときと一定間隔ごとに、古くなっていれば取り直す。
        .onChange(of: scenePhase) { _, newPhase in
            guard newPhase == .active else { return }
            Task { await viewModel.refreshIfStale() }
        }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: Self.staleCheckInterval)
                guard !Task.isCancelled else { return }
                await viewModel.refreshIfStale()
            }
        }
        .onChange(of: viewModel.lastError) { _, newValue in
            if newValue == nil {
                dismissedErrorMessage = nil
            }
        }
        .onChange(of: viewModel.lastSwap) { _, newValue in
            if newValue == nil {
                dismissedSwap = nil
                isSwapUndoFocused = false
            } else {
                dismissedSwap = nil
                isSwapUndoFocused = true
            }
        }
        .sheet(isPresented: $isShowingLocationPicker, onDismiss: {
            Task { await viewModel.refresh() }
        }) {
            DashboardLocationPickerSheet(
                viewModel: viewModel,
                isPresented: $isShowingLocationPicker
            )
        }
    }

    /// 開いたままのウィンドウで、データが古くなっていないかを確かめる間隔。
    private static let staleCheckInterval: Duration = .seconds(5 * 60)

    private var bannerAnimation: Animation? {
        reduceMotion ? nil : .standard
    }

    /// メニューへ公開する更新操作。ツールバーのボタンと同じく、更新中は無効にする。
    private var availableRefreshAction: (() -> Void)? {
        guard !viewModel.isRefreshing else { return nil }
        return { refreshInBackground() }
    }

    private func refreshInBackground() {
        Task { await viewModel.refresh() }
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .principal) {
            Picker(L10n.tr("並び順"), selection: $viewModel.sortKey) {
                ForEach(DashboardViewModel.SortKey.allCases) { key in
                    Text(key.label).tag(key)
                }
            }
            .pickerStyle(.segmented)
            .help(L10n.tr("並び順"))
        }
        ToolbarItem(placement: .primaryAction) {
            Button {
                isShowingLocationPicker = true
            } label: {
                Label(
                    L10n.format(
                        "地点を選択 (%d/%d)",
                        viewModel.selectedIDs.count,
                        DashboardViewModel.maxSelection
                    ),
                    systemImage: "checklist"
                )
                // 選択数はタイトルにしか無いため、ツールバーでもタイトルを出す。
                .labelStyle(.titleAndIcon)
            }
            .disabled(viewModel.availableFavorites.isEmpty)
        }
        ToolbarSpacer(.fixed, placement: .primaryAction)
        // 点数は選択中の観測モードで補正しているため、どのモードかをここでも示し、切り替えられるようにする。
        ToolbarItem(placement: .primaryAction) {
            ObservationModeMenu(observationModePreference: dependencies.observationModePreference)
        }
        ToolbarSpacer(.fixed, placement: .primaryAction)
        ToolbarItem(placement: .primaryAction) {
            Button(action: refreshInBackground) {
                // 更新中もボタンの幅を変えないよう、アイコンの上に進行表示を重ねる。
                Label(L10n.tr("データを更新"), systemImage: "arrow.clockwise")
                    .opacity(viewModel.isRefreshing ? 0 : 1)
                    .overlay {
                        if viewModel.isRefreshing {
                            ProgressView()
                                .controlSize(.small)
                        }
                    }
            }
            .disabled(viewModel.isRefreshing)
            .help(Text(verbatim: "\(L10n.tr("データを更新")) (⌘R)"))
        }
    }

    @ViewBuilder
    private var stateContent: some View {
        if viewModel.availableFavorites.isEmpty {
            ContentUnavailableView {
                Label(L10n.tr("お気に入り地点がありません"), systemImage: "star")
            } description: {
                Text(L10n.tr("ダッシュボードの検索欄から地点を登録するか、メインウィンドウのサイドバーで追加してください"))
            } actions: {
                Button(L10n.tr("地点を検索")) {
                    viewModel.requestSearchFocus()
                }
                .buttonStyle(.borderedProminent)
            }
            .frame(maxWidth: .infinity)
        } else if viewModel.selectedIDs.isEmpty {
            ContentUnavailableView {
                Label(L10n.tr("地点が選択されていません"), systemImage: "checklist")
            } description: {
                Text(L10n.tr("地点を選択して比較します"))
            } actions: {
                Button(L10n.tr("地点を選択")) {
                    isShowingLocationPicker = true
                }
                .buttonStyle(.borderedProminent)
            }
            .frame(maxWidth: .infinity)
        } else {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: adaptiveGridMinimumWidth), spacing: Spacing.sm)], spacing: Spacing.sm) {
                ForEach(viewModel.sortedSelectedLocations()) { location in
                    let isSkeleton = viewModel.isInitialLoad && viewModel.isRefreshing
                    DashboardLocationCard(
                        viewModel: viewModel,
                        location: location,
                        dates: viewModel.matrix.dates,
                        mapSnapshotCache: mapSnapshotCache,
                        onSelect: handleCellSelection(locationID:date:),
                        onRemoveFromDashboard: removeFromDashboard,
                        onDelete: { viewModel.removeFavorite($0) }
                    )
                    .redacted(reason: isSkeleton ? .placeholder : [])
                    .allowsHitTesting(!isSkeleton)
                }
            }
            // 並び順を切り替えたとき、カードが瞬時に入れ替わらず移動して見えるようにする。
            .animation(bannerAnimation, value: viewModel.sortKey)
        }
    }

    private var footer: some View {
        HStack(spacing: Spacing.sm) {
            if showsLegend {
                legend
            }
            if let notice = viewModel.partialWeatherFailureNotice {
                Label(notice, systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            WeatherAttributionBadge()
        }
    }

    private static let legendSwatchSize: CGFloat = 12
    private static let legendSwatchCornerRadius: CGFloat = 3

    private var showsLegend: Bool {
        !viewModel.availableFavorites.isEmpty && !viewModel.selectedIDs.isEmpty
    }

    /// セルの印の意味。星印は「カード内の最高点」ではなく「その夜に比較中の地点で最も良い」ことを表すため、言葉で添える。
    private var legend: some View {
        HStack(spacing: Spacing.sm) {
            Label {
                Text(L10n.tr("その夜の最良地点"))
            } icon: {
                Image(systemName: "star.fill")
                    .foregroundStyle(Color.accentColor)
            }
            if viewModel.hasWeatherlessEstimates {
                // セルと同じ破線の枠を見本にする。
                Label {
                    Text(L10n.tr("天気なしの見込み値"))
                } icon: {
                    RoundedRectangle(cornerRadius: Self.legendSwatchCornerRadius, style: .continuous)
                        .strokeBorder(.secondary, style: StrokeStyle(lineWidth: 1, dash: [2, 2]))
                        .frame(width: Self.legendSwatchSize, height: Self.legendSwatchSize)
                }
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .accessibilityElement(children: .combine)
    }

    /// 表示中のエラー文。閉じたものは出さない。
    private var visibleErrorMessage: String? {
        guard let error = viewModel.lastError, error != dismissedErrorMessage else { return nil }
        return error
    }

    /// 表示中の入れ替え通知。閉じたものは出さない。
    private var visibleSwap: DashboardViewModel.SwappedSelection? {
        guard let swap = viewModel.lastSwap, swap != dismissedSwap else { return nil }
        return swap
    }

    @ViewBuilder
    private var errorBanner: some View {
        if let error = visibleErrorMessage {
            DashboardErrorBanner(
                message: error,
                onRetry: {
                    dismissedErrorMessage = nil
                    Task { await viewModel.refresh() }
                },
                onDismiss: {
                    dismissedErrorMessage = error
                }
            )
            .transition(.opacity)
        }
    }

    @ViewBuilder
    private var swapBanner: some View {
        if let swap = visibleSwap {
            HStack(spacing: Spacing.xs) {
                Image(systemName: "arrow.triangle.2.circlepath")
                    .foregroundStyle(Color.accentColor)
                    .accessibilityHidden(true)

                Text(L10n.format("%@ を外して %@ を追加しました", swap.removedName, swap.addedName))
                    .lineLimit(2)

                Spacer(minLength: 0)

                Button(L10n.tr("元に戻す")) {
                    viewModel.undoLastSwap()
                }
                .buttonStyle(.borderedProminent)
                .accessibilityFocused($isSwapUndoFocused)

                Button {
                    dismissedSwap = swap
                } label: {
                    Image(systemName: "xmark")
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L10n.tr("閉じる"))
            }
            .padding(.horizontal, Spacing.sm)
            .padding(.vertical, Spacing.xs)
            .inlineBannerSurface()
            .accessibilityLabel(
                L10n.format("%@ を外して %@ を追加しました", swap.removedName, swap.addedName)
            )
            .transition(.opacity)
        }
    }

    private func handleCellSelection(locationID: UUID, date: Date) {
        guard let location = viewModel.matrix.locations.first(where: { $0.id == locationID }) else { return }
        // 列の日付は端末タイムゾーンの 0 時なので、そのまま渡すと時差のある地点では別の夜になる。
        // 地点のタイムゾーンでの同じ暦日（そのセルの夜の日付）を渡す。
        dependencies.dashboardCommandBridge.selectFromDashboard(
            DashboardSelection(
                location: location,
                date: viewModel.selectionDate(for: locationID, columnDate: date)
            )
        )
        // アプリは既に前面にあるため、メインウィンドウそのものを前へ出す。
        MainWindowActivator.bringToFront(openWindow: openWindow)
    }

    /// お気に入りには残したまま、比較対象から外す。
    private func removeFromDashboard(_ locationID: UUID) {
        guard viewModel.selectedIDs.contains(locationID) else { return }
        viewModel.toggleSelection(locationID)
        // 「その夜の最良地点」の印は比較対象の中で決まるため、外したら計算し直す。
        refreshInBackground()
    }
}

private struct DashboardErrorBanner: View {
    let message: String
    let onRetry: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        HStack(spacing: Spacing.xs) {
            Image(systemName: AppIcons.Status.warning)
                .foregroundStyle(.orange)
                .accessibilityHidden(true)
            Text(message)
                .font(.body)
                .lineLimit(2)
            Spacer()
            Button(L10n.tr("再試行"), action: onRetry)
                .buttonStyle(.borderedProminent)
            Button(L10n.tr("閉じる"), action: onDismiss)
                .buttonStyle(.bordered)
        }
        .padding(.horizontal, Spacing.sm)
        .padding(.vertical, Spacing.xs)
        .inlineBannerSurface()
        .accessibilityLabel(L10n.format("エラー: %@", message))
    }
}

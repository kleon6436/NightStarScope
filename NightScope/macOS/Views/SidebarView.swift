import SwiftUI
import MapKit
import AppKit

/// メインウィンドウ左側で場所と日付を選択するサイドバー。
struct SidebarView: View {

    let viewModel: SidebarViewModel
    var starMapViewModel: StarMapViewModel
    @Binding var selectedDate: Date
    private let favoriteSyncReconciler: FavoriteSyncReconciler?
    /// カレンダーで「今日」として強調する観測日を返す。
    private let currentObservationDate: (@MainActor () -> Date)?
    @State private var highlightedIndex = SidebarSearchInteraction.noSelectionIndex
    @FocusState private var isSearchFocused: Bool
    @State private var locationInputMode: LocationInputMode = .map
    @Environment(\.scenePhase) private var scenePhase

    init(
        viewModel: SidebarViewModel,
        selectedDate: Binding<Date>,
        starMapViewModel: StarMapViewModel,
        favoriteSyncReconciler: FavoriteSyncReconciler? = nil,
        currentObservationDate: (@MainActor () -> Date)? = nil
    ) {
        self.viewModel = viewModel
        self.starMapViewModel = starMapViewModel
        self._selectedDate = selectedDate
        self.favoriteSyncReconciler = favoriteSyncReconciler
        self.currentObservationDate = currentObservationDate
    }

    var body: some View {
        // 地図とカレンダーは固定の大きさにし、検索候補やお気に入りが増えたぶんはスクロールで受ける。
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.sm) {
                locationSection
                Divider()
                dateSection
            }
            .padding(.horizontal, Layout.sidebarHorizontalPadding)
            .padding(.vertical, Layout.sidebarVerticalPadding)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    // MARK: - Location Section

    private var locationSection: some View {
        locationSectionContent
            .onAppear {
                viewModel.handleLocationSectionAppear(selectedCoordinate: viewModel.selectedCoordinate)
            }
            .alert(
                "位置情報エラー",
                isPresented: locationErrorAlertBinding,
                presenting: viewModel.locationError
            ) { error in
                if error == .denied, let settingsURL = Self.locationPrivacySettingsURL {
                    Button(L10n.tr("システム設定を開く")) {
                        NSWorkspace.shared.open(settingsURL)
                        viewModel.clearLocationError()
                    }
                }
                Button("OK", role: .cancel) {
                    viewModel.clearLocationError()
                }
            } message: { error in
                Text(error.localizedDescription)
            }
    }

    /// システム設定の「位置情報サービス」ペイン。
    private static let locationPrivacySettingsURL = URL(
        string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocationServices"
    )

    private var locationSectionContent: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Label("場所", systemImage: AppIcons.Navigation.locationPin)
                .font(.title2)
                .fontWeight(.semibold)
                .foregroundStyle(.secondary)

            mapModePickerRow
            searchField
            searchResultsList
            mapView
            if shouldShowLightPollutionOverlay {
                // 光害タイルの色だけでは明暗の向きが分からないため、地図の直下に凡例を添える。
                LightPollutionLegend()
            }
            selectedLocationRow
            favoriteSyncNotice
            favoritesSection
        }
    }

    private var locationErrorAlertBinding: Binding<Bool> {
        Binding(
            get: { viewModel.locationError != nil },
            set: { isPresented in
                if !isPresented {
                    viewModel.clearLocationError()
                }
            }
        )
    }

    private var mapModePickerRow: some View {
        Picker("", selection: $locationInputMode) {
            Text("地図").tag(LocationInputMode.map)
            Text("光害").tag(LocationInputMode.lightPollutionMap)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
        .accessibilityLabel(L10n.tr("地図表示モード"))
    }

    private var searchField: some View {
        SidebarSearchField(
            searchText: searchTextBinding,
            isSearching: viewModel.isSearching,
            isSearchFocused: $isSearchFocused,
            onSubmit: confirmHighlightedOrFirst,
            onDownArrow: handleSearchDownArrow,
            onUpArrow: handleSearchUpArrow,
            onEscape: handleSearchEscape
        )
        .suppressingInitialAutoFocus($isSearchFocused, requestTrigger: viewModel.searchFocusTrigger)
        .onChange(of: viewModel.searchFocusTrigger) {
            isSearchFocused = true
        }
    }

    @ViewBuilder
    private var searchResultsList: some View {
        switch viewModel.searchPresentation {
        case .hidden:
            EmptyView()
        case .loading(let previousResults):
            // 入力のたびに候補が消えて地図が上下しないよう、次の結果が届くまで前回の候補を残す。
            if !previousResults.isEmpty {
                SidebarSearchResultsList(
                    searchResults: previousResults,
                    highlightedIndex: SidebarSearchInteraction.noSelectionIndex,
                    onSelect: confirmSelection
                )
            }
        case .results(let results):
            SidebarSearchResultsList(
                searchResults: results,
                highlightedIndex: highlightedIndex,
                onSelect: confirmSelection
            )
        case .empty(let query):
            ContentUnavailableView.search(text: query)
                .padding(.vertical, Spacing.xs)
        case .error(let query, let message):
            ContentUnavailableView {
                Label("場所を検索できませんでした", systemImage: "exclamationmark.magnifyingglass")
            } description: {
                Text(L10n.format("\"%@\" の検索に失敗しました。%@", query, message))
            } actions: {
                Button("再試行") {
                    viewModel.retrySearch()
                }
            }
            .padding(.vertical, Spacing.xs)
        }
    }

    private var mapView: some View {
        // 視野方向は星空マップのパン・ズームで高頻度に変わるため、読み取りを小さな子ビューに閉じ込め、
        // サイドバー全体の body が再評価されないようにする。
        SidebarViewingDirectionReader(starMapViewModel: starMapViewModel) { viewingDirection in
            MapLocationPicker(
                selectedCoordinate: viewModel.selectedCoordinate,
                onSelect: viewModel.selectCoordinate,
                syncState: mapSyncState,
                onRegionChange: handleMapRegionChanged,
                showLightPollution: shouldShowLightPollutionOverlay,
                onCurrentLocation: viewModel.requestCurrentLocation,
                isLocating: viewModel.isLocating,
                centerTrigger: viewModel.currentLocationCenterTrigger,
                viewingDirection: viewingDirection,
                mapMinHeight: LayoutMacOS.sidebarMapHeight,
                mapMaxHeight: LayoutMacOS.sidebarMapHeight
            )
            .equatable()
        }
    }

    private var mapSyncState: MapKitSyncState {
        // 地図と光害オーバーレイは同じ MKMapView を使い続けるため、
        // モード切り替え時に viewModel 側の古い viewport を再適用しない。
        MapKitSyncState(
            trigger: 0,
            center: viewModel.viewport.center,
            span: viewModel.viewport.span
        )
    }

    private var shouldShowLightPollutionOverlay: Bool {
        locationInputMode == .lightPollutionMap
    }

    private func handleMapRegionChanged(center: CLLocationCoordinate2D, span: MKCoordinateSpan) {
        viewModel.updateViewportIfNeeded(center: center, span: span)
    }

    private var selectedLocationLabel: some View {
        SidebarSelectedLocationSummaryView(
            locationName: viewModel.selectedLocationName,
            coordinate: viewModel.selectedCoordinate
        )
    }

    private var selectedLocationRow: some View {
        HStack {
            // 光害の値は星空指数に効くため、地図の表示モードによらず観測地の情報として常に出す。
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                selectedLocationLabel
                SidebarBortleLabel(
                    isLoading: viewModel.isLightPollutionLoading,
                    bortleClass: viewModel.lightPollutionBortleClass
                )
            }
            Spacer()
            Button {
                viewModel.toggleCurrentLocationFavorite()
            } label: {
                Image(systemName: viewModel.isCurrentLocationFavorited ? "star.fill" : "star")
                    // 黄色は明るいサイドバー上で読み取りにくいため、オレンジで塗る。
                    .foregroundStyle(viewModel.isCurrentLocationFavorited ? Color.orange : Color.secondary)
                    .frame(
                        minWidth: LayoutMacOS.iconButtonHitSize,
                        minHeight: LayoutMacOS.iconButtonHitSize
                    )
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(favoriteToggleLabel)
            .accessibilityLabel(favoriteToggleLabel)
            .accessibilityHint(
                viewModel.isCurrentLocationFavorited
                    ? L10n.tr("現在の場所をお気に入りから削除します")
                    : L10n.tr("現在の場所をお気に入りに保存します")
            )
        }
    }

    private var favoriteToggleLabel: String {
        viewModel.isCurrentLocationFavorited ? L10n.tr("お気に入りから削除") : L10n.tr("お気に入りに追加")
    }

    @ViewBuilder
    private var favoriteSyncNotice: some View {
        if let favoriteSyncReconciler {
            FavoriteSyncAutoUploadNotice(reconciler: favoriteSyncReconciler)
        }
    }

    @ViewBuilder
    private var favoritesSection: some View {
        if !viewModel.favorites.isEmpty {
            SidebarFavoritesListView(
                favorites: viewModel.favorites,
                scores: viewModel.favoriteTonightScores,
                isRefreshing: viewModel.isRefreshingFavoriteScores,
                selectedCoordinate: viewModel.selectedCoordinate,
                onSelect: viewModel.selectFavorite,
                onDelete: viewModel.removeFavorite
            )
            .task(id: viewModel.favorites) {
                await viewModel.refreshFavoriteScoresIfNeeded()
            }
            .onChange(of: scenePhase) { _, newPhase in
                guard newPhase == .active else { return }
                Task { await viewModel.refreshFavoriteScoresIfNeeded() }
            }
        }
    }

    // MARK: - Search Helpers

    private func resetSearchSelection() {
        highlightedIndex = SidebarSearchInteraction.noSelectionIndex
    }

    /// ハイライト中の候補（なければ先頭）を確定する
    private func confirmHighlightedOrFirst() {
        // 検索中は候補リストを隠しており、searchResults は前回クエリの結果のまま。
        // 表示中の候補（結果フェーズ）からだけ確定する。
        let target = SidebarSearchInteraction.highlightedTarget(
            in: visibleSearchResults,
            highlightedIndex: highlightedIndex
        )
        if let item = target {
            confirmSelection(item)
        }
    }

    /// 画面に表示している検索候補。検索中・結果なし・エラー時は空。
    private var visibleSearchResults: [MKMapItem] {
        if case .results(let results) = viewModel.searchPresentation {
            return results
        }
        return []
    }

    /// 候補を選択して検索状態をリセットする
    private func confirmSelection(_ item: MKMapItem) {
        viewModel.selectSearchResult(item, searchTextBehavior: .fillSelectionName)
        resetSearchSelection()
        isSearchFocused = false
    }

    private func handleSearchDownArrow() -> KeyPress.Result {
        highlightedIndex = SidebarSearchInteraction.nextHighlightedIndex(
            current: highlightedIndex,
            totalResults: visibleSearchResults.count
        )
        return .handled
    }

    private func handleSearchUpArrow() -> KeyPress.Result {
        highlightedIndex = SidebarSearchInteraction.previousHighlightedIndex(
            current: highlightedIndex
        )
        return .handled
    }

    private func handleSearchEscape() -> KeyPress.Result {
        clearSearchInteraction()
        resetSearchSelection()
        isSearchFocused = false
        return .handled
    }

    private func clearSearchInteraction() {
        highlightedIndex = SidebarSearchInteraction.noSelectionIndex
        viewModel.clearSearch()
    }

    // MARK: - Date Section

    private var dateSection: some View {
        SidebarDateSection(
            selectedDate: $selectedDate,
            timeZone: viewModel.selectedTimeZone,
            cellHeight: LayoutMacOS.sidebarCalendarCellHeight,
            today: currentObservationDate?()
        )
    }
}

private extension View {
    /// サイドバー内のリスト面。サイドバー自体がガラスなので、重ねるのは不透明度の低い塗りにとどめる。
    func sidebarListSurface() -> some View {
        background(
            Color.primary.opacity(LayoutMacOS.sidebarListSurfaceOpacity),
            in: RoundedRectangle(cornerRadius: Layout.smallCornerRadius, style: .continuous)
        )
        .clipShape(RoundedRectangle(cornerRadius: Layout.smallCornerRadius, style: .continuous))
    }
}

/// 星空マップの視野方向だけを Observation で追跡し、子ビューへ渡す。
private struct SidebarViewingDirectionReader<Content: View>: View {
    let starMapViewModel: StarMapViewModel
    @ViewBuilder let content: (ViewingDirection) -> Content

    var body: some View {
        content(starMapViewModel.viewingDirection)
    }
}

private struct SidebarSearchField: View {
    @Binding var searchText: String
    let isSearching: Bool
    let isSearchFocused: FocusState<Bool>.Binding
    let onSubmit: () -> Void
    let onDownArrow: () -> KeyPress.Result
    let onUpArrow: () -> KeyPress.Result
    let onEscape: () -> KeyPress.Result

    var body: some View {
        MacSearchBar(
            prompt: L10n.tr("場所を検索"),
            text: $searchText,
            isSearching: isSearching,
            isFocused: isSearchFocused,
            onSubmit: onSubmit,
            onClear: { _ = onEscape() }
        )
        .sidebarListSurface()
        .onKeyPress(.downArrow, action: onDownArrow)
        .onKeyPress(.upArrow, action: onUpArrow)
        .onKeyPress(.escape, action: onEscape)
    }
}

/// ウィンドウを開いた直後にシステムが最初の入力欄へ当てるフォーカスを、最初の 1 回だけ外す。
/// 何も入力していないのに検索欄だけが強調されるのを防ぐ。⌘F（`requestTrigger` の変化）やクリックでは通常どおり当たる。
private struct InitialAutoFocusSuppressor<Trigger: Equatable>: ViewModifier {
    let isFocused: FocusState<Bool>.Binding
    let requestTrigger: Trigger
    @State private var isAwaitingAutoFocus = true

    /// 自動フォーカスはウィンドウ表示の直後にしか来ないため、この時間を過ぎたら以後は外さない。
    private static var gracePeriod: Duration { .milliseconds(600) }

    func body(content: Content) -> some View {
        content
            .onChange(of: requestTrigger) {
                isAwaitingAutoFocus = false
            }
            .onChange(of: isFocused.wrappedValue) { _, newValue in
                guard newValue, isAwaitingAutoFocus else { return }
                isAwaitingAutoFocus = false
                isFocused.wrappedValue = false
            }
            .task {
                try? await Task.sleep(for: Self.gracePeriod)
                isAwaitingAutoFocus = false
            }
    }
}

extension View {
    /// 表示直後の自動フォーカスだけを外す。`requestTrigger` には利用者の操作でフォーカスを求める値を渡す。
    func suppressingInitialAutoFocus<Trigger: Equatable>(
        _ isFocused: FocusState<Bool>.Binding,
        requestTrigger: Trigger
    ) -> some View {
        modifier(InitialAutoFocusSuppressor(isFocused: isFocused, requestTrigger: requestTrigger))
    }
}

/// 虫眼鏡・入力欄・検索中の表示・消去ボタンを 1 行に並べた検索バー。
/// サイドバーとダッシュボードで同じ見た目と操作にするため、ここ 1 か所で組み立てる。面（背景）は呼び出し側で付ける。
struct MacSearchBar: View {
    let prompt: String
    @Binding var text: String
    let isSearching: Bool
    let isFocused: FocusState<Bool>.Binding
    let onSubmit: () -> Void
    let onClear: () -> Void

    /// フォーカス中に出す枠線の太さ
    private static let focusRingWidth: CGFloat = 1.5

    var body: some View {
        HStack(spacing: Spacing.xs) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)

            TextField(prompt, text: $text)
                .textFieldStyle(.plain)
                .focused(isFocused)
                .accessibilityLabel(prompt)
                .onSubmit(onSubmit)

            if isSearching {
                ProgressView()
                    .controlSize(.small)
                    .accessibilityLabel(L10n.tr("検索中…"))
            }

            if !text.isEmpty {
                Button(action: onClear) {
                    Image(systemName: "xmark.circle.fill")
                        .symbolRenderingMode(.hierarchical)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help(L10n.tr("検索語を消去"))
                .accessibilityLabel(L10n.tr("検索語を消去"))
            }
        }
        .padding(.horizontal, Spacing.sm)
        .padding(.vertical, Spacing.xs)
        // 入力欄の外側の余白をクリックしても入力を始められるようにする。
        .contentShape(Rectangle())
        .onTapGesture { isFocused.wrappedValue = true }
        .overlay {
            // plain の入力欄は標準のフォーカスリングを出さないため、バー全体に細い枠で示す。
            RoundedRectangle(cornerRadius: Layout.smallCornerRadius, style: .continuous)
                .strokeBorder(Color.accentColor, lineWidth: Self.focusRingWidth)
                .opacity(isFocused.wrappedValue ? 1 : 0)
        }
    }
}

private extension SidebarView {
    var searchTextBinding: Binding<String> {
        Binding(
            get: { viewModel.searchText },
            set: { newValue in
                highlightedIndex = SidebarSearchInteraction.noSelectionIndex
                viewModel.updateSearchText(newValue)
            }
        )
    }
}

private struct SidebarBortleLabel: View {
    let isLoading: Bool
    let bortleClass: Double?

    var body: some View {
        Group {
            if isLoading {
                ProgressView()
                    .controlSize(.small)
                    .accessibilityLabel(L10n.tr("光害データを取得中"))
            } else if let bortleClass {
                // ランプの色を文字色に使うと、両端のクラス（ほぼ黒・ほぼ白）が背景に溶けて読めない。
                // 文字は通常の色にして、色は縁取り付きの丸で添える。
                HStack(spacing: Spacing.xxs) {
                    BortleDot(bortleClass: bortleClass)
                    Text(L10n.format("Bortle %@", DisplayFormat.bortle(bortleClass)))
                        .font(.caption)
                        .fontWeight(.semibold)
                        .monospacedDigit()
                        .lineLimit(1)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(L10n.format("光害レベル: %@", DisplayFormat.bortle(bortleClass)))
            } else {
                Text(L10n.tr("光害データなし"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

private struct SidebarSelectedLocationSummaryView: View {
    let locationName: String
    let coordinate: CLLocationCoordinate2D

    var body: some View {
        SelectedLocationSummaryContent(locationName: locationName, coordinate: coordinate)
    }
}

private struct SidebarDateSection: View {
    @Binding var selectedDate: Date
    let timeZone: TimeZone
    var cellHeight: CGFloat = 32
    var today: Date? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Label("日付", systemImage: AppIcons.Navigation.calendar)
                .font(.title2)
                .fontWeight(.semibold)
                .foregroundStyle(.secondary)

            CalendarView(selectedDate: $selectedDate, timeZone: timeZone, cellHeight: cellHeight, today: today)
                .padding(.horizontal, -Layout.sidebarHorizontalPadding)
        }
    }
}

private struct SidebarSearchResultsList: View {
    let searchResults: [MKMapItem]
    let highlightedIndex: Int
    let onSelect: (MKMapItem) -> Void

    var body: some View {
        let items = Array(searchResults.prefix(SidebarSearchInteraction.maxVisibleResults).enumerated())

        // サイドバー全体がスクロールするため、候補は内側でスクロールさせず上限件数まですべて並べる。
        VStack(alignment: .leading, spacing: 0) {
            ForEach(items, id: \.offset) { index, item in
                SearchResultRowButton(item: item, isHighlighted: highlightedIndex == index, onSelect: onSelect)
                if index < items.count - 1 { Divider() }
            }
        }
        .sidebarListSurface()
    }
}

private struct SearchResultRowButton: View {
    let item: MKMapItem
    let isHighlighted: Bool
    let onSelect: (MKMapItem) -> Void
    @State private var isHovered = false

    var body: some View {
        Button { onSelect(item) } label: {
            LocationSearchResultContent(item: item)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, Spacing.xs)
                .padding(.vertical, Spacing.xxs)
                .contentShape(Rectangle())
                .background(
                    isHighlighted ? Color.accentColor.opacity(0.2) :
                    isHovered ? Color.primary.opacity(0.08) : Color.clear,
                    in: RoundedRectangle(cornerRadius: Layout.smallCornerRadius)
                )
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityLabel(
            L10n.format("場所を選択: %@", item.name ?? L10n.tr("不明"))
        )
    }
}

private struct SidebarFavoritesListView: View {
    let favorites: [FavoriteLocation]
    let scores: [UUID: FavoriteTonightScore]
    let isRefreshing: Bool
    /// 現在の観測地。一致するお気に入りを選択中として示す。
    let selectedCoordinate: CLLocationCoordinate2D
    let onSelect: (FavoriteLocation) -> Void
    let onDelete: (FavoriteLocation) -> Void

    /// 削除の確認待ちになっているお気に入り。
    @State private var pendingDeletion: FavoriteLocation?
    /// 1 行ぶんの高さの目安。文字サイズに合わせて伸びる。
    @ScaledMetric(relativeTo: .callout) private var estimatedRowHeight: CGFloat = 44

    /// これを超える件数のときだけ内側でスクロールさせる。
    /// 件数が増えるたびにサイドバー全体が伸び、カレンダーが下へ押し出されるのを防ぐ。
    private static let maxRowsWithoutScrolling = 4
    /// 内側でスクロールさせるときに見せる行数。次の行を半分のぞかせ、続きがあることを伝える。
    private static let visibleRowsWhenScrolling: CGFloat = 4.5

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Label("お気に入り", systemImage: "star.fill")
                .font(.subheadline)
                .fontWeight(.medium)
                .foregroundStyle(.secondary)

            Group {
                if favorites.count > Self.maxRowsWithoutScrolling {
                    ScrollView {
                        favoritesContent
                    }
                    .frame(height: estimatedRowHeight * Self.visibleRowsWhenScrolling)
                } else {
                    favoritesContent
                }
            }
            .sidebarListSurface()
        }
        .alert(
            L10n.tr("お気に入りから削除しますか？"),
            isPresented: deletionAlertBinding,
            presenting: pendingDeletion
        ) { favorite in
            Button(L10n.tr("削除"), role: .destructive) {
                onDelete(favorite)
            }
            Button(L10n.tr("キャンセル"), role: .cancel) {}
        } message: { favorite in
            Text(L10n.format("%@ をお気に入りから削除し、ダッシュボードからも外します", favorite.name))
        }
    }

    private var deletionAlertBinding: Binding<Bool> {
        Binding(
            get: { pendingDeletion != nil },
            set: { isPresented in
                if !isPresented { pendingDeletion = nil }
            }
        )
    }

    private var favoritesContent: some View {
        VStack(spacing: 0) {
            ForEach(favorites) { favorite in
                FavoriteRowButton(
                    favorite: favorite,
                    score: scores[favorite.id],
                    isRefreshing: isRefreshing,
                    isSelected: favorite.isNear(
                        latitude: selectedCoordinate.latitude,
                        longitude: selectedCoordinate.longitude
                    ),
                    onSelect: onSelect,
                    onRequestDelete: { pendingDeletion = $0 }
                )

                if favorite.id != favorites.last?.id {
                    Divider()
                }
            }
        }
    }
}

private struct FavoriteRowButton: View {
    let favorite: FavoriteLocation
    let score: FavoriteTonightScore?
    let isRefreshing: Bool
    /// 現在の観測地がこのお気に入りか。
    let isSelected: Bool
    let onSelect: (FavoriteLocation) -> Void
    /// 削除を求める。確認は一覧側のアラートで行う。
    let onRequestDelete: (FavoriteLocation) -> Void
    @State private var isHovered = false

    /// 選択中の行に敷く背景の濃さ
    private static let selectedBackgroundOpacity: Double = 0.18
    /// ホバー中の行に敷く背景の濃さ
    private static let hoverBackgroundOpacity: Double = 0.08
    /// 地点名と座標の行間
    private static let textLineSpacing: CGFloat = 2

    var body: some View {
        Button { onSelect(favorite) } label: {
            HStack(spacing: Spacing.xs) {
                bortleDot

                VStack(alignment: .leading, spacing: Self.textLineSpacing) {
                    Text(favorite.name)
                        .font(.callout)
                        .fontWeight(isSelected ? .semibold : .regular)
                        .lineLimit(1)
                    Text(
                        DisplayFormat.coordinate(latitude: favorite.latitude, longitude: favorite.longitude)
                    )
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                }
                Spacer()

                scoreIndicator
            }
            .padding(.horizontal, Spacing.xs)
            .padding(.vertical, Spacing.xxs)
            .contentShape(Rectangle())
            .background(rowBackground, in: RoundedRectangle(cornerRadius: Layout.smallCornerRadius))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .contextMenu {
            Button(role: .destructive) {
                onRequestDelete(favorite)
            } label: {
                Label("お気に入りから削除", systemImage: "trash")
            }
        }
        .accessibilityLabel(accessibilityLabel)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityAction(named: Text(L10n.tr("お気に入りから削除"))) {
            onRequestDelete(favorite)
        }
    }

    private var rowBackground: Color {
        if isSelected { return Color.accentColor.opacity(Self.selectedBackgroundOpacity) }
        if isHovered { return Color.primary.opacity(Self.hoverBackgroundOpacity) }
        return .clear
    }

    /// 光害レベルを示す先頭のドット。未取得なら中空の円で場所だけ確保する。
    @ViewBuilder
    private var bortleDot: some View {
        if let bortleClass = score?.bortleClass {
            BortleDot(bortleClass: bortleClass)
        } else {
            Circle()
                .strokeBorder(.quaternary, lineWidth: 1)
                .frame(width: BortleDot.defaultDiameter, height: BortleDot.defaultDiameter)
        }
    }

    /// 今夜の星空指数。未取得かつ計算中ならスピナー、未取得なら「—」を出す。
    @ViewBuilder
    private var scoreIndicator: some View {
        if let score {
            Text("\(score.score)")
                .font(.callout.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(score.tier.color)
        } else if isRefreshing {
            ProgressView()
                .controlSize(.mini)
        } else {
            Text(verbatim: Placeholder.dash)
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }

    private var accessibilityLabel: String {
        guard let score else {
            return L10n.format("%@、指数未取得", favorite.name)
        }
        return L10n.format("%@、今夜の星空指数 %d点", favorite.name, score.score)
    }
}

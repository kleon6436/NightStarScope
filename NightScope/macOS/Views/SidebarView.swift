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
        SidebarLocationModePicker(
            locationInputMode: Binding(
                get: { locationInputMode },
                set: { locationInputMode = $0 }
            ),
            isLoadingLightPollution: viewModel.isLightPollutionLoading,
            bortleClass: viewModel.lightPollutionBortleClass
        )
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
            selectedLocationLabel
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
        TextField("場所を検索", text: $searchText)
            .textFieldStyle(.roundedBorder)
            .focused(isSearchFocused)
            .accessibilityLabel(L10n.tr("場所を検索"))
            .overlay(alignment: .trailing) {
                if isSearching {
                    ProgressView()
                        .controlSize(.small)
                        .padding(.trailing, Spacing.xs)
                }
            }
            .onSubmit(onSubmit)
            .onKeyPress(.downArrow, action: onDownArrow)
            .onKeyPress(.upArrow, action: onUpArrow)
            .onKeyPress(.escape, action: onEscape)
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

private extension SidebarView {
    struct SidebarLocationModePicker: View {
        @Binding private var locationInputMode: LocationInputMode
        let isLoadingLightPollution: Bool
        let bortleClass: Double?

        init(
            locationInputMode: Binding<LocationInputMode>,
            isLoadingLightPollution: Bool,
            bortleClass: Double?
        ) {
            self._locationInputMode = locationInputMode
            self.isLoadingLightPollution = isLoadingLightPollution
            self.bortleClass = bortleClass
        }

        var body: some View {
            // 切り替えの幅は言語で変わる。1 行に収まらない幅では 2 段に分け、
            // サイドバーの中身が列幅を超えて左端が切れないようにする。
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 0) {
                    modePicker
                        .fixedSize()
                    Spacer(minLength: Spacing.xs)
                    bortleLabel
                }

                VStack(alignment: .trailing, spacing: Spacing.xxs) {
                    modePicker
                        .frame(maxWidth: .infinity, alignment: .leading)
                    bortleLabel
                }
            }
        }

        private var modePicker: some View {
            Picker("", selection: $locationInputMode) {
                Text("地図").tag(LocationInputMode.map)
                Text("光害").tag(LocationInputMode.lightPollutionMap)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .accessibilityLabel(L10n.tr("地図表示モード"))
        }

        private var bortleLabel: some View {
            SidebarBortleLabel(isLoading: isLoadingLightPollution, bortleClass: bortleClass)
                .opacity(locationInputMode == .lightPollutionMap ? 1 : 0)
                .accessibilityHidden(locationInputMode != .lightPollutionMap)
        }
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
                Text(String(format: "Bortle %.0f", bortleClass))
                    .font(.caption)
                    .fontWeight(.semibold)
                    .foregroundStyle(color(for: bortleClass))
                    .accessibilityLabel(L10n.format("光害レベル: Bortle %.0f", bortleClass))
            } else {
                Text(verbatim: Placeholder.dash)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel(L10n.tr("光害データなし"))
            }
        }
        .frame(width: Layout.sidebarStatusWidth, alignment: .trailing)
    }

    private func color(for bortleClass: Double) -> Color {
        BortleScale.color(for: bortleClass)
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

    private static let rowHeight: CGFloat = 52
    private static let maxVisibleRows: CGFloat = 2

    private var effectiveMaxHeight: CGFloat {
        let items = searchResults.prefix(SidebarSearchInteraction.maxVisibleResults)
        return min(CGFloat(items.count) * Self.rowHeight, Self.rowHeight * Self.maxVisibleRows)
    }

    var body: some View {
        let items = Array(searchResults.prefix(SidebarSearchInteraction.maxVisibleResults).enumerated())

        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(items, id: \.offset) { index, item in
                        searchResultRow(item: item, index: index)
                            .id(index)
                        if index < items.count - 1 { Divider() }
                    }
                }
            }
            // 見えるのは 2 行ぶんなので、矢印キーで動かしたハイライトを表示範囲へ追従させる。
            .onChange(of: highlightedIndex) { _, newIndex in
                guard items.indices.contains(newIndex) else { return }
                proxy.scrollTo(newIndex)
            }
        }
        .frame(maxHeight: effectiveMaxHeight)
        .scrollBounceBehavior(.basedOnSize)
        .sidebarListSurface()
    }

    private func searchResultRow(item: MKMapItem, index: Int) -> some View {
        SearchResultRowButton(item: item, isHighlighted: highlightedIndex == index, onSelect: onSelect)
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
    let onSelect: (FavoriteLocation) -> Void
    let onDelete: (FavoriteLocation) -> Void

    private static let rowHeight: CGFloat = 44
    private static let maxVisibleRows: CGFloat = 3

    /// 件数に応じた表示高さ。上限を超えるとスクロールになる。
    private var effectiveMaxHeight: CGFloat {
        min(CGFloat(favorites.count) * Self.rowHeight, Self.rowHeight * Self.maxVisibleRows)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Label("お気に入り", systemImage: "star.fill")
                .font(.subheadline)
                .fontWeight(.medium)
                .foregroundStyle(.secondary)

            ScrollView {
                favoritesContent
            }
            .frame(maxHeight: effectiveMaxHeight)
            .scrollBounceBehavior(.basedOnSize)
            .sidebarListSurface()
        }
    }

    private var favoritesContent: some View {
        VStack(spacing: 0) {
            ForEach(favorites) { favorite in
                FavoriteRowButton(
                    favorite: favorite,
                    score: scores[favorite.id],
                    isRefreshing: isRefreshing,
                    onSelect: onSelect,
                    onDelete: onDelete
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
    let onSelect: (FavoriteLocation) -> Void
    let onDelete: (FavoriteLocation) -> Void
    @State private var isHovered = false

    /// Bortle ドットの直径。
    private static let bortleDotSize: CGFloat = 8

    var body: some View {
        Button { onSelect(favorite) } label: {
            HStack(spacing: Spacing.xs) {
                bortleDot

                VStack(alignment: .leading, spacing: 2) {
                    Text(favorite.name)
                        .font(.callout)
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
            .background(
                isHovered ? Color.primary.opacity(0.08) : Color.clear,
                in: RoundedRectangle(cornerRadius: Layout.smallCornerRadius)
            )
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .contextMenu {
            Button(role: .destructive) {
                onDelete(favorite)
            } label: {
                Label("削除", systemImage: "trash")
            }
        }
        .accessibilityLabel(accessibilityLabel)
    }

    /// 光害レベルを示す先頭のドット。未取得なら中空の円で場所だけ確保する。
    @ViewBuilder
    private var bortleDot: some View {
        if let bortleClass = score?.bortleClass {
            Circle()
                .fill(BortleScale.color(for: bortleClass))
                .frame(width: Self.bortleDotSize, height: Self.bortleDotSize)
        } else {
            Circle()
                .strokeBorder(.quaternary, lineWidth: 1)
                .frame(width: Self.bortleDotSize, height: Self.bortleDotSize)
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

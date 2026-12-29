import SwiftUI
import MapKit
import UIKit

/// 場所検索、現在地取得、地図選択、お気に入り管理をまとめた画面。
struct iOSLocationView: View {
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    let sidebarViewModel: SidebarViewModel
    var favoriteSyncReconciler: FavoriteSyncReconciler?
    @FocusState private var isSearchFocused: Bool
    @State private var locationInputMode: LocationInputMode = .map
    /// お気に入りの星を押すたびに増やし、触覚フィードバックとシンボルの動きを起こす。
    @State private var favoriteToggleTrigger = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// 検索結果 2 行分の高さ。文字サイズに合わせて広げ、大きな文字でも行の途中で切れないようにする。
    @ScaledMetric(relativeTo: .body)
    private var searchResultsMaxHeight = IOSDesignTokens.Location.searchResultsMaxHeight

    private var showLightPollution: Bool {
        // モード切り替えでも同じ地図を使うため、表示の差分だけをここで判定する。
        locationInputMode == .lightPollutionMap
    }

    var body: some View {
        NavigationStack {
            GeometryReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: Spacing.sm) {
                        searchSection
                        searchResultsList
                        mapArea
                        bottomBar
                        favoriteSyncNotice
                        iOSFavoritesSection(
                            viewModel: sidebarViewModel,
                            onSelect: selectFavorite
                        )
                    }
                    .padding(.horizontal, Spacing.sm)
                    .frame(maxWidth: .infinity, minHeight: proxy.size.height, alignment: .topLeading)
                }
                .scrollDismissesKeyboard(.interactively)
                .alert(
                    "位置情報エラー",
                    isPresented: locationErrorAlertBinding,
                    presenting: sidebarViewModel.locationError
                ) { error in
                    if error == .denied {
                        Button("設定を開く", action: openAppSettings)
                    }
                    Button("OK") {
                        sidebarViewModel.clearLocationError()
                    }
                } message: { error in
                    Text(error.localizedDescription)
                }
            }
            .navigationTitle(L10n.tr("場所"))
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    currentLocationButton
                }
            }
        }
        .onChange(of: scenePhase) { _, newPhase in
            guard newPhase == .active else { return }
            sidebarViewModel.refreshLocationAuthorizationState()
        }
        .sensoryFeedback(.selection, trigger: locationInputMode)
        .sensoryFeedback(.impact(weight: .light), trigger: favoriteToggleTrigger)
    }

    @ViewBuilder
    private var favoriteSyncNotice: some View {
        if let favoriteSyncReconciler {
            FavoriteSyncAutoUploadNotice(reconciler: favoriteSyncReconciler)
        }
    }

    private var currentLocationButton: some View {
        Button {
            isSearchFocused = false
            sidebarViewModel.requestCurrentLocation()
        } label: {
            if sidebarViewModel.isLocating {
                ProgressView()
                    .controlSize(.small)
            } else {
                Image(systemName: "location.fill")
            }
        }
        .disabled(sidebarViewModel.isLocating)
        .accessibilityLabel(L10n.tr("現在地を取得"))
        .accessibilityHint(L10n.tr("地図を現在地へ移動します"))
    }

    private var searchSection: some View {
        LocationSearchField(
            searchText: searchTextBinding,
            isSearching: sidebarViewModel.isSearching,
            isSearchFocused: $isSearchFocused,
            onClear: {
                clearSearchInteraction()
            }
        )
        .onChange(of: sidebarViewModel.searchFocusTrigger) {
            isSearchFocused = true
        }
    }

    // MARK: - 検索結果

    private var searchResultsList: some View {
        iOSLocationSearchResultsSection(
            presentation: sidebarViewModel.searchPresentation,
            searchResultsContent: searchResultsCard,
            onRetry: sidebarViewModel.retrySearch
        )
    }

    private func searchResultsCard(_ results: [MKMapItem]) -> some View {
        Group {
            if SearchResultsLayout.needsScroll(
                resultCount: results.count,
                visibleRowCapacity: IOSDesignTokens.Location.searchResultsVisibleRowCapacity
            ) {
                ScrollView {
                    searchResultsContent(results)
                }
                // 続きがあることが分かるよう、表示時にスクロールインジケータを一度見せる。
                .scrollIndicatorsFlash(onAppear: true)
                .frame(maxHeight: searchResultsMaxHeight)
            } else {
                searchResultsContent(results)
            }
        }
        .iOSMaterialPanel()
    }

    private func searchResultsContent(_ results: [MKMapItem]) -> some View {
        VStack(spacing: 0) {
            // 並び順ではなく項目そのものを識別子にし、結果が入れ替わったときに別の行と取り違えないようにする。
            ForEach(results, id: \.self) { item in
                searchResultRow(item)
                if item !== results.last {
                    Divider()
                }
            }
        }
    }

    private func searchResultRow(_ item: MKMapItem) -> some View {
        Button {
            selectSearchResult(item)
        } label: {
            LocationSearchResultContent(
                item: item,
                titleFont: .body,
                subtitleFont: .caption,
                lineSpacing: IOSDesignTokens.Location.searchResultLineSpacing,
                titleFallback: L10n.tr("不明な場所"),
                iconWidth: IOSDesignTokens.Location.searchResultIconWidth
            )
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Spacing.sm)
            .padding(.vertical, Spacing.xs)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(
            L10n.format("場所を選択: %@", item.name ?? L10n.tr("不明"))
        )
    }

    // MARK: - 地図

    private var mapArea: some View {
        ZStack(alignment: .bottomTrailing) {
            iOSMapView(
                pinCoordinate: sidebarViewModel.selectedCoordinate,
                onTap: handleMapTap,
                syncState: mapSyncState,
                onRegionChange: { center, span in
                    sidebarViewModel.updateViewportIfNeeded(center: center, span: span)
                },
                showLightPollution: showLightPollution,
                centerTrigger: sidebarViewModel.currentLocationCenterTrigger
            )
            .ignoresSafeArea(edges: .horizontal)
        }
        .frame(minHeight: mapAreaMinHeight, maxHeight: .infinity)
        .layoutPriority(1)
        .clipShape(RoundedRectangle(cornerRadius: Layout.cardCornerRadius, style: .continuous))
    }

    private var mapSyncState: MapKitSyncState {
        // 地図と光害オーバーレイは同じ MKMapView を再利用するので、
        // モード切り替えで古い viewport を押し戻さない。
        MapKitSyncState(
            trigger: 0,
            center: sidebarViewModel.viewport.center,
            span: sidebarViewModel.viewport.span
        )
    }

    // MARK: - 下部バー

    private var bottomBar: some View {
        VStack(spacing: Spacing.sm) {
            Picker("地図表示モード", selection: $locationInputMode) {
                Text("地図").tag(LocationInputMode.map)
                Text("光害").tag(LocationInputMode.lightPollutionMap)
            }
            .pickerStyle(.segmented)

            infoRow
        }
        .padding(Spacing.sm)
        .iOSMaterialPanel()
        .padding(.bottom, Spacing.sm)
    }

    private var infoRow: some View {
        HStack(spacing: Spacing.xs) {
            SelectedLocationSummaryContent(
                locationName: sidebarViewModel.selectedLocationName.isEmpty
                    ? L10n.tr("場所が選択されていません")
                    : sidebarViewModel.selectedLocationName,
                coordinate: sidebarViewModel.selectedCoordinate,
                titleFont: .caption,
                coordinateFont: .caption,
                showsAccentIcon: false
            )
            .foregroundStyle(.secondary)
            .lineLimit(1)
            Spacer()
            Button {
                favoriteToggleTrigger += 1
                sidebarViewModel.toggleCurrentLocationFavorite()
            } label: {
                favoriteStarIcon
                    .frame(
                        minWidth: IOSDesignTokens.minimumTapTarget,
                        minHeight: IOSDesignTokens.minimumTapTarget
                    )
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(
                sidebarViewModel.isCurrentLocationFavorited ? L10n.tr("お気に入りから削除") : L10n.tr("お気に入りに追加")
            )
            if showLightPollution {
                if sidebarViewModel.isLightPollutionLoading {
                    ProgressView().controlSize(.mini)
                } else if let bortle = sidebarViewModel.lightPollutionBortleClass {
                    Text(L10n.format("ボルトル%d級", Int(bortle.rounded())))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else if sidebarViewModel.isLightPollutionOutOfCoverage {
                    Text(L10n.tr("データなし"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else if sidebarViewModel.hasLightPollutionFetchFailed {
                    Button("再試行") {
                        sidebarViewModel.retryLightPollution()
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(minHeight: IOSDesignTokens.minimumTapTarget)
                    .contentShape(Rectangle())
                    .buttonStyle(.plain)
                }
            }
        }
    }

    /// お気に入りの星。黄色は明るいカード面で読みにくいため、登録済みはアクセントカラーで示す。
    @ViewBuilder
    private var favoriteStarIcon: some View {
        let isFavorited = sidebarViewModel.isCurrentLocationFavorited
        let icon = Image(systemName: isFavorited ? "star.fill" : "star")
            .foregroundStyle(isFavorited ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.secondary))

        if reduceMotion {
            icon
        } else {
            icon
                .contentTransition(.symbolEffect(.replace))
                .symbolEffect(.bounce, value: favoriteToggleTrigger)
        }
    }

    private var locationErrorAlertBinding: Binding<Bool> {
        Binding(
            get: { sidebarViewModel.locationError != nil },
            set: { isPresented in
                if !isPresented {
                    sidebarViewModel.clearLocationError()
                }
            }
        )
    }

    private func handleMapTap(_ coordinate: CLLocationCoordinate2D) {
        isSearchFocused = false
        sidebarViewModel.selectCoordinate(coordinate)
    }

    private func clearSearchInteraction() {
        sidebarViewModel.clearSearch()
    }

    private func selectSearchResult(_ item: MKMapItem) {
        sidebarViewModel.selectSearchResult(item, searchTextBehavior: .clear)
        isSearchFocused = false
    }

    private func selectFavorite(_ favorite: FavoriteLocation) {
        sidebarViewModel.selectFavorite(favorite)
        isSearchFocused = false
    }

    private func openAppSettings() {
        guard let settingsURL = URL(string: UIApplication.openSettingsURLString) else { return }
        sidebarViewModel.prepareForLocationSettingsRecovery()
        openURL(settingsURL)
    }

    private var usesCompactMapLayout: Bool {
        isSearchFocused || isShowingSearchPresentation
    }

    private var isShowingSearchPresentation: Bool {
        if case .hidden = sidebarViewModel.searchPresentation {
            return false
        }
        return true
    }

    private var mapAreaMinHeight: CGFloat {
        // 検索中や検索結果表示中は地図を少し縮めて、入力領域を優先する。
        usesCompactMapLayout
            ? IOSDesignTokens.Location.compactMapHeight
            : IOSDesignTokens.Location.defaultMapHeight
    }
}

/// 検索結果の表示状態ごとに View を切り替える。
private struct iOSLocationSearchResultsSection<ResultsContent: View>: View {
    let presentation: SidebarViewModel.SearchPresentation
    let searchResultsContent: ([MKMapItem]) -> ResultsContent
    let onRetry: () -> Void

    @ViewBuilder
    var body: some View {
        switch presentation {
        case .hidden:
            EmptyView()
        case .loading(let previousResults):
            if previousResults.isEmpty {
                HStack(spacing: Spacing.xs) {
                    ProgressView()
                        .controlSize(.small)
                    Text("検索中…")
                        .font(.body)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: 52)
                .iOSMaterialPanel()
            } else {
                searchResultsContent(previousResults)
                    .redacted(reason: .placeholder)
                    .allowsHitTesting(false)
                    .overlay(alignment: .topTrailing) {
                        ProgressView()
                            .controlSize(.small)
                            .padding(Spacing.xs)
                    }
                    .opacity(0.75)
            }
        case .results(let results):
            searchResultsContent(results)
        case .empty(let query):
            ContentUnavailableView.search(text: query)
                .padding(.vertical, Spacing.xs)
        case .error(let query, let message):
            ContentUnavailableView {
                Label("場所を検索できませんでした", systemImage: "exclamationmark.magnifyingglass")
            } description: {
                Text(L10n.format("\"%@\" の検索に失敗しました。%@", query, message))
            } actions: {
                Button("再試行", action: onRetry)
            }
            .padding(.vertical, Spacing.xs)
        }
    }
}

/// 検索バーの入力・クリア操作をまとめる。
private struct LocationSearchField: View {
    @Binding var searchText: String
    let isSearching: Bool
    let isSearchFocused: FocusState<Bool>.Binding
    let onClear: () -> Void

    var body: some View {
        HStack(spacing: Spacing.xs) {
            Image(systemName: "magnifyingglass")
                .font(.subheadline)
                .foregroundStyle(.secondary)

            TextField("場所を検索", text: $searchText)
                .textFieldStyle(.plain)
                .focused(isSearchFocused)
                // 地名は辞書に無い語が多く、自動修正や先頭の大文字化が入力を壊すため切る。
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .submitLabel(.search)
                .accessibilityLabel(L10n.tr("場所を検索"))

            if isSearching {
                ProgressView()
                    .controlSize(.small)
                    .padding(.leading, Spacing.xs)
            } else if !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Button {
                    onClear()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                        .frame(
                            minWidth: IOSDesignTokens.minimumTapTarget,
                            minHeight: IOSDesignTokens.minimumTapTarget
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                // 当たり判定を広げたぶんで検索欄の高さが変わらないよう、欄の上下余白を相殺する。
                .padding(.vertical, -Spacing.xs)
                .accessibilityLabel(L10n.tr("検索語を消去"))
            }
        }
        .padding(.horizontal, Spacing.sm)
        .padding(.vertical, Spacing.xs)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .iOSMaterialPanel()
    }
}

/// お気に入り一覧を表示する。
private struct iOSFavoritesSection: View {
    let viewModel: SidebarViewModel
    let onSelect: (FavoriteLocation) -> Void
    /// 1 行の見込みの高さ。文字サイズに合わせて広げ、大きな文字でも行の途中で切れないようにする。
    @ScaledMetric(relativeTo: .body)
    private var rowHeight = IOSDesignTokens.Location.estimatedFavoriteRowHeight

    private var needsScroll: Bool {
        // 表示件数が多いときだけ ScrollView を有効にして、短い一覧の高さを無駄に伸ばさない。
        viewModel.favorites.count > IOSDesignTokens.Location.favoritesVisibleCount
    }

    private var favoritesListHeight: CGFloat {
        // 高さを固定して、行数変化で下部バー全体が大きく揺れないようにする。
        let visibleCount = min(viewModel.favorites.count, IOSDesignTokens.Location.favoritesVisibleCount)
        return CGFloat(visibleCount) * rowHeight
    }

    var body: some View {
        if !viewModel.favorites.isEmpty {
            VStack(alignment: .leading, spacing: Spacing.xs) {
                Label("お気に入り", systemImage: "star.fill")
                    .font(.subheadline)
                    .fontWeight(.medium)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, Spacing.xs)

                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(viewModel.favorites) { favorite in
                            Button { onSelect(favorite) } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: IOSDesignTokens.Location.favoriteRowLineSpacing) {
                                        Text(favorite.name)
                                            .font(.body)
                                            .lineLimit(1)
                                        Text(
                                            DisplayFormat.coordinate(latitude: favorite.latitude, longitude: favorite.longitude)
                                        )
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Image(systemName: "chevron.right")
                                        .font(.caption)
                                        .foregroundStyle(.tertiary)
                                }
                                .padding(.horizontal, Spacing.sm)
                                .padding(.vertical, Spacing.xs)
                                .frame(minHeight: rowHeight)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(
                                L10n.format("お気に入りの場所: %@", favorite.name)
                            )
                            // swipeActions は List の行でしか効かないため、長押しメニューで削除できるようにする。
                            .contextMenu {
                                Button(role: .destructive) {
                                    viewModel.removeFavorite(favorite)
                                } label: {
                                    Label("削除", systemImage: "trash")
                                }
                            }
                            .accessibilityAction(named: Text("削除")) {
                                viewModel.removeFavorite(favorite)
                            }

                            if favorite.id != viewModel.favorites.last?.id {
                                Divider()
                            }
                        }
                    }
                }
                .scrollDisabled(!needsScroll)
                // 表示件数より多いときは、続きがあることが分かるようインジケータを一度見せる。
                .scrollIndicatorsFlash(onAppear: needsScroll)
                .frame(height: favoritesListHeight)
                .iOSMaterialPanel()
            }
            .padding(.bottom, Spacing.sm)
        }
    }
}

#Preview("Location - Loading") {
    iOSLocationView(sidebarViewModel: IOSPreviewFactory.sidebarViewModel(for: .loading))
}

#Preview("Location - Empty") {
    iOSLocationView(sidebarViewModel: IOSPreviewFactory.sidebarViewModel(for: .empty))
}

#Preview("Location - Content") {
    iOSLocationView(sidebarViewModel: IOSPreviewFactory.sidebarViewModel(for: .content))
}

private extension iOSLocationView {
    // 検索語の更新と search presentation の同期をまとめる。
    var searchTextBinding: Binding<String> {
        Binding(
            get: { sidebarViewModel.searchText },
            set: { sidebarViewModel.updateSearchText($0) }
        )
    }
}

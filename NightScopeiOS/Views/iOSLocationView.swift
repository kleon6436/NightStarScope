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
                    // 検索の開始・終了で地図の高さが切り替わるとき、キーボードの動きに合わせて滑らかに変える。
                    .animation(reduceMotion ? nil : .standard, value: usesCompactMapLayout)
                }
                .scrollDismissesKeyboard(.interactively)
                .alert(
                    "位置情報エラー",
                    isPresented: locationErrorAlertBinding,
                    presenting: sidebarViewModel.locationError
                ) { error in
                    switch error {
                    case .denied:
                        Button("設定を開く", action: openAppSettings)
                    case .failed:
                        // 一時的な失敗が多いため、その場でやり直せるようにする。
                        Button("再試行") {
                            sidebarViewModel.clearLocationError()
                            sidebarViewModel.requestCurrentLocation()
                        }
                    }
                    Button("OK", role: .cancel) {
                        sidebarViewModel.clearLocationError()
                    }
                } message: { error in
                    Text(error.localizedDescription)
                }
            }
            .navigationTitle(L10n.tr("場所"))
            // 大タイトルを現在地ボタンと同じ行に置き、他のタブと上端の余白を揃える。
            .toolbarTitleDisplayMode(.inlineLarge)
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
        // 取得中はアイコンが進行表示に替わるだけなので、読み上げにも状態を添える。
        .accessibilityValue(sidebarViewModel.isLocating ? L10n.tr("取得中") : "")
        .accessibilityHint(L10n.tr("地図を現在地へ移動します"))
    }

    private var searchSection: some View {
        LocationSearchField(
            searchText: searchTextBinding,
            isSearching: sidebarViewModel.isSearching,
            isSearchFocused: $isSearchFocused,
            onClear: {
                clearSearchInteraction()
            },
            onSubmit: submitSearch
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

    /// 候補は上位だけを並べ、画面全体のスクロールの中に別のスクロールを作らない。
    private func searchResultsCard(_ results: [MKMapItem]) -> some View {
        let visibleResults = Array(results.prefix(SidebarSearchInteraction.maxVisibleResults))
        return VStack(spacing: 0) {
            // 並び順ではなく項目そのものを識別子にし、結果が入れ替わったときに別の行と取り違えないようにする。
            ForEach(visibleResults, id: \.self) { item in
                searchResultRow(item)
                if item !== visibleResults.last {
                    Divider()
                }
            }
        }
        .iOSMaterialPanel(cornerRadius: Layout.innerCornerRadius)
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
        // 同名の地点を聞き分けられるよう、住所まで読み上げる。操作の説明はヒントに回す。
        .accessibilityLabel(searchResultAccessibilityLabel(for: item))
        .accessibilityHint(L10n.tr("この場所を観測地にします"))
    }

    private func searchResultAccessibilityLabel(for item: MKMapItem) -> String {
        let name = item.name ?? L10n.tr("不明な場所")
        guard let address = item.address,
              let subtitle = address.shortAddress ?? address.fullAddress.nilIfEmpty else { return name }
        return [name, subtitle].joined(separator: L10n.tr("list.separator"))
    }

    // MARK: - 地図

    private var mapArea: some View {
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
        .frame(minHeight: mapAreaMinHeight, maxHeight: .infinity)
        .layoutPriority(1)
        .clipShape(RoundedRectangle(cornerRadius: Layout.mapCornerRadius, style: .continuous))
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
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Picker("地図表示モード", selection: $locationInputMode) {
                Text("地図").tag(LocationInputMode.map)
                Text("光害").tag(LocationInputMode.lightPollutionMap)
            }
            .pickerStyle(.segmented)

            if showLightPollution {
                lightPollutionRow
            }

            infoRow
        }
        .padding(Spacing.sm)
        .iOSMaterialPanel(cornerRadius: Layout.innerCornerRadius)
    }

    /// 選択中の地点。星は常に右端に置き、表示モードを切り替えても位置が動かないようにする。
    private var infoRow: some View {
        HStack(spacing: Spacing.xs) {
            SelectedLocationSummaryContent(
                locationName: sidebarViewModel.selectedLocationName.isEmpty
                    ? L10n.tr("場所が選択されていません")
                    : sidebarViewModel.selectedLocationName,
                coordinate: sidebarViewModel.selectedCoordinate,
                titleFont: .subheadline.weight(.semibold),
                coordinateFont: .caption,
                showsAccentIcon: false,
                lineSpacing: IOSDesignTokens.Location.favoriteRowLineSpacing
            )
            .lineLimit(1)
            Spacer(minLength: Spacing.xs)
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
        }
    }

    /// 光害マップの色の読み方と、選択中の地点の Bortle クラス。
    private var lightPollutionRow: some View {
        HStack(spacing: Spacing.sm) {
            LightPollutionLegend()
            lightPollutionStatus
        }
    }

    @ViewBuilder
    private var lightPollutionStatus: some View {
        if sidebarViewModel.isLightPollutionLoading {
            ProgressView().controlSize(.mini)
        } else if let bortle = sidebarViewModel.lightPollutionBortleClass {
            Text(L10n.format("Bortle %@", DisplayFormat.bortle(bortle)))
                .font(.caption.weight(.semibold).monospacedDigit())
                .foregroundStyle(.secondary)
                .fixedSize()
        } else if sidebarViewModel.isLightPollutionOutOfCoverage {
            Text(L10n.tr("データなし"))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize()
        } else if sidebarViewModel.hasLightPollutionFetchFailed {
            Button("再試行") {
                sidebarViewModel.retryLightPollution()
            }
            .font(.caption)
            .frame(minHeight: IOSDesignTokens.minimumTapTarget)
            .contentShape(Rectangle())
            // 凡例の行が当たり判定のぶんだけ太らないよう、上下を相殺する。
            .padding(.vertical, -Spacing.xs)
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

    /// キーボードの「検索」で先頭の候補を確定する（macOS の Return と同じ挙動）。
    private func submitSearch() {
        guard case .results(let results) = sidebarViewModel.searchPresentation,
              let first = results.first else { return }
        selectSearchResult(first)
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
                statusRow {
                    ProgressView()
                        .controlSize(.small)
                    Text("検索中…")
                        .foregroundStyle(.secondary)
                }
            } else {
                searchResultsContent(previousResults)
                    .redacted(reason: .placeholder)
                    .allowsHitTesting(false)
                    .overlay(alignment: .topTrailing) {
                        ProgressView()
                            .controlSize(.small)
                            .padding(Spacing.xs)
                    }
                    .opacity(IOSDesignTokens.Location.staleResultsOpacity)
            }
        case .results(let results):
            searchResultsContent(results)
        case .empty(let query):
            // 全画面用の空状態は検索欄と地図の間では場所を取りすぎるため、1 行の案内にとどめる。
            statusRow {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Text(L10n.format("「%@」に一致する場所が見つかりません", query))
                    .foregroundStyle(.secondary)
            }
        case .error(let query, let message):
            statusRow {
                Image(systemName: AppIcons.Status.warning)
                    .foregroundStyle(.orange)
                    .accessibilityHidden(true)
                Text("場所を検索できませんでした")
                    .accessibilityLabel(L10n.format("\"%@\" の検索に失敗しました。%@", query, message))
                Spacer(minLength: 0)
                Button("再試行", action: onRetry)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
        }
    }

    /// 検索の途中経過や失敗を知らせる 1 行。候補の 1 行と同じ高さに揃える。
    private func statusRow<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: Spacing.xs) {
            content()
        }
        .font(.subheadline)
        .padding(.horizontal, Spacing.sm)
        .padding(.vertical, Spacing.xs)
        .frame(
            maxWidth: .infinity,
            minHeight: IOSDesignTokens.Location.estimatedSearchResultRowHeight,
            alignment: .leading
        )
        .iOSMaterialPanel(cornerRadius: Layout.innerCornerRadius)
    }
}

/// 検索バーの入力・クリア操作をまとめる。
private struct LocationSearchField: View {
    @Binding var searchText: String
    let isSearching: Bool
    let isSearchFocused: FocusState<Bool>.Binding
    let onClear: () -> Void
    let onSubmit: () -> Void

    var body: some View {
        HStack(spacing: Spacing.xs) {
            Image(systemName: "magnifyingglass")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)

            TextField("場所を検索", text: $searchText)
                .textFieldStyle(.plain)
                .focused(isSearchFocused)
                // 地名は辞書に無い語が多く、自動修正や先頭の大文字化が入力を壊すため切る。
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .submitLabel(.search)
                .onSubmit(onSubmit)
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
        .frame(maxWidth: .infinity, minHeight: IOSDesignTokens.minimumTapTarget, alignment: .leading)
        .iOSMaterialPanel(cornerRadius: Layout.innerCornerRadius)
    }
}

/// お気に入り一覧を表示する。画面全体のスクロールの中に全件を並べる。
private struct iOSFavoritesSection: View {
    let viewModel: SidebarViewModel
    let onSelect: (FavoriteLocation) -> Void
    @Environment(\.scenePhase) private var scenePhase
    /// 削除の確認を出している地点。
    @State private var favoritePendingDeletion: FavoriteLocation?
    @State private var isEditing = false
    /// 1 行の最小の高さ。文字サイズに合わせて広げる。
    @ScaledMetric(relativeTo: .body)
    private var rowMinHeight = IOSDesignTokens.Location.estimatedFavoriteRowHeight

    var body: some View {
        if !viewModel.favorites.isEmpty {
            VStack(alignment: .leading, spacing: Spacing.xs) {
                header
                favoriteRows
            }
            .padding(.bottom, Spacing.sm)
            .task(id: viewModel.favorites) {
                await viewModel.refreshFavoriteScoresIfNeeded()
            }
            .onChange(of: scenePhase) { _, newPhase in
                guard newPhase == .active else { return }
                Task { await viewModel.refreshFavoriteScoresIfNeeded() }
            }
            .confirmationDialog(
                deletionDialogTitle,
                isPresented: deletionDialogBinding,
                titleVisibility: .visible,
                presenting: favoritePendingDeletion
            ) { favorite in
                Button("削除", role: .destructive) {
                    viewModel.removeFavorite(favorite)
                }
                Button("キャンセル", role: .cancel) {}
            }
            .sheet(isPresented: $isEditing) {
                iOSFavoritesEditSheet(viewModel: viewModel)
            }
        }
    }

    private var header: some View {
        HStack(spacing: Spacing.xs) {
            Label("お気に入り", systemImage: AppIcons.Astronomy.starFill)
                .font(.subheadline)
                .fontWeight(.medium)
                .foregroundStyle(.secondary)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            Button("編集") {
                isEditing = true
            }
            .font(.subheadline)
            .frame(minHeight: IOSDesignTokens.minimumTapTarget)
            .contentShape(Rectangle())
            // 見出しの行が当たり判定のぶんだけ太らないよう、上下を相殺する。
            .padding(.vertical, -Spacing.xs)
            .accessibilityLabel(L10n.tr("お気に入りを編集"))
        }
        .padding(.horizontal, Spacing.xs)
    }

    private var favoriteRows: some View {
        let scores = viewModel.favoriteTonightScores
        let isRefreshing = viewModel.isRefreshingFavoriteScores

        let rows = VStack(spacing: 0) {
            ForEach(viewModel.favorites) { favorite in
                iOSFavoriteRow(
                    favorite: favorite,
                    score: scores[favorite.id],
                    isRefreshing: isRefreshing,
                    minHeight: rowMinHeight,
                    onSelect: { onSelect(favorite) },
                    onRequestDelete: { favoritePendingDeletion = favorite }
                )

                if favorite.id != viewModel.favorites.last?.id {
                    Divider()
                }
            }
        }

        return Group {
            if viewModel.favorites.count > IOSDesignTokens.Location.favoritesMaxRowsWithoutScrolling {
                ScrollView {
                    rows
                }
                .frame(height: rowMinHeight * IOSDesignTokens.Location.favoritesVisibleRowsWhenScrolling)
                // スクロール中の行がパネルの角からはみ出さないよう、同じ角丸で切り抜く。
                .clipShape(RoundedRectangle(cornerRadius: Layout.innerCornerRadius, style: .continuous))
            } else {
                rows
            }
        }
        .iOSMaterialPanel(cornerRadius: Layout.innerCornerRadius)
    }

    private var deletionDialogTitle: String {
        guard let favorite = favoritePendingDeletion else { return "" }
        return L10n.format("「%@」をお気に入りから削除しますか？", favorite.name)
    }

    private var deletionDialogBinding: Binding<Bool> {
        Binding(
            get: { favoritePendingDeletion != nil },
            set: { isPresented in
                if !isPresented {
                    favoritePendingDeletion = nil
                }
            }
        )
    }
}

/// お気に入り 1 件の行。右端に今夜の星空指数を添える。
private struct iOSFavoriteRow: View {
    let favorite: FavoriteLocation
    let score: FavoriteTonightScore?
    let isRefreshing: Bool
    let minHeight: CGFloat
    let onSelect: () -> Void
    let onRequestDelete: () -> Void

    var body: some View {
        Button(action: onSelect) {
            HStack(spacing: Spacing.xs) {
                VStack(alignment: .leading, spacing: IOSDesignTokens.Location.favoriteRowLineSpacing) {
                    Text(favorite.name)
                        .font(.body)
                        .lineLimit(1)
                    Text(
                        verbatim: DisplayFormat.coordinate(latitude: favorite.latitude, longitude: favorite.longitude)
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                }
                Spacer(minLength: Spacing.xs)
                scoreIndicator
            }
            .padding(.horizontal, Spacing.sm)
            .padding(.vertical, Spacing.xs)
            .frame(minHeight: minHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityHint(L10n.tr("この場所を観測地にします"))
        // swipeActions は List の行でしか効かないため、長押しメニューで削除できるようにする。
        .contextMenu {
            Button(role: .destructive, action: onRequestDelete) {
                Label("削除", systemImage: "trash")
            }
        }
        .accessibilityAction(named: Text("削除"), onRequestDelete)
    }

    /// 今夜の星空指数。未取得かつ計算中なら進行表示、未取得なら「—」を出す。
    @ViewBuilder
    private var scoreIndicator: some View {
        if let score {
            Text(verbatim: "\(score.score)")
                .font(.title3.weight(.semibold).monospacedDigit())
                .foregroundStyle(score.tier.color)
        } else if isRefreshing {
            ProgressView()
                .controlSize(.small)
        } else {
            Text(verbatim: Placeholder.dash)
                .font(.body)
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

/// お気に入りの削除と並べ替えを行うシート。
private struct iOSFavoritesEditSheet: View {
    let viewModel: SidebarViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                ForEach(viewModel.favorites) { favorite in
                    VStack(alignment: .leading, spacing: IOSDesignTokens.Location.favoriteRowLineSpacing) {
                        Text(favorite.name)
                            .lineLimit(1)
                        Text(
                            verbatim: DisplayFormat.coordinate(
                                latitude: favorite.latitude,
                                longitude: favorite.longitude
                            )
                        )
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .combine)
                }
                .onDelete(perform: viewModel.removeFavorites)
                .onMove(perform: viewModel.moveFavorites)
            }
            // 開いた時点で削除と並べ替えのハンドルを出す（編集のためだけに開くシートのため）。
            .environment(\.editMode, .constant(.active))
            .overlay {
                if viewModel.favorites.isEmpty {
                    ContentUnavailableView(
                        "お気に入りはありません",
                        systemImage: AppIcons.Astronomy.star
                    )
                }
            }
            .navigationTitle("お気に入りを編集")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完了") {
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

#if DEBUG
#Preview("Location - Loading") {
    iOSLocationView(sidebarViewModel: IOSPreviewFactory.sidebarViewModel(for: .loading))
}

#Preview("Location - Empty") {
    iOSLocationView(sidebarViewModel: IOSPreviewFactory.sidebarViewModel(for: .empty))
}

#Preview("Location - Content") {
    iOSLocationView(sidebarViewModel: IOSPreviewFactory.sidebarViewModel(for: .content))
}
#endif

private extension iOSLocationView {
    // 検索語の更新と search presentation の同期をまとめる。
    var searchTextBinding: Binding<String> {
        Binding(
            get: { sidebarViewModel.searchText },
            set: { sidebarViewModel.updateSearchText($0) }
        )
    }
}

import SwiftUI

/// アプリ全体の表示設定とデータソース情報をまとめる設定画面。
/// - Note: プラットフォーム固有のセクション（iOS のコンパスなど）は、各ターゲットの呼び出し側から `platformSections` で渡す。
struct SettingsView<PlatformSections: View>: View {
    @Bindable private var observationModePreference: ObservationModePreference
    private let favoriteSyncReconciler: FavoriteSyncReconciler?
    private let platformSections: PlatformSections
    #if os(macOS)
    /// 最後に開いていたタブ。ヘルプメニューから「情報」タブを直接開くときもこの値を書き換える。
    @AppStorage(AppSettingsKeys.settingsSelectedTab) private var selectedTab: SettingsTab = .general
    #endif

    init(
        observationModePreference: ObservationModePreference = ObservationModePreference(),
        favoriteSyncReconciler: FavoriteSyncReconciler? = nil,
        @ViewBuilder platformSections: () -> PlatformSections
    ) {
        self.observationModePreference = observationModePreference
        self.favoriteSyncReconciler = favoriteSyncReconciler
        self.platformSections = platformSections()
    }

    var body: some View {
        #if os(macOS)
        tabContent
        #else
        formContent
            .navigationTitle("設定")
            .inlineNavigationTitleDisplay()
        #endif
    }

    #if os(macOS)
    /// macOS は設定ウィンドウの慣習に合わせ、種類ごとのタブに分ける。
    private var tabContent: some View {
        TabView(selection: $selectedTab) {
            Tab("一般", systemImage: "gearshape", value: SettingsTab.general) {
                fittedSettingsForm {
                    SettingsWeatherSection()
                    SettingsObservationModeSection(observationModePreference: observationModePreference)
                    platformSections
                }
            }
            Tab("星空マップ", systemImage: AppIcons.Astronomy.sparkles, value: SettingsTab.starMap) {
                fittedSettingsForm {
                    StarMapDisplaySettingsSection()
                }
            }
            Tab("同期", systemImage: "icloud", value: SettingsTab.sync) {
                fittedSettingsForm {
                    SettingsSyncSection(reconciler: favoriteSyncReconciler)
                }
            }
            Tab("情報", systemImage: "info.circle", value: SettingsTab.about) {
                // クレジットは長く、開閉でも高さが変わるため、このタブだけ固定の高さでスクロールさせる。
                Form {
                    SettingsAboutSections()
                }
                .formStyle(.grouped)
                .frame(width: SettingsLayout.macWindowWidth, height: SettingsLayout.macAboutTabHeight)
            }
        }
    }

    /// 項目の少ないタブ用のフォーム。下に空白が残らないよう、高さを内容に合わせる。
    private func fittedSettingsForm<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        Form(content: content)
            .formStyle(.grouped)
            .scrollDisabled(true)
            .frame(width: SettingsLayout.macWindowWidth)
            .fixedSize(horizontal: false, vertical: true)
    }
    #else
    private var formContent: some View {
        Form {
            SettingsSyncSection(reconciler: favoriteSyncReconciler)
            SettingsWeatherSection()
            StarMapDisplaySettingsSection()
            platformSections

            Section("情報") {
                NavigationLink {
                    SettingsAboutView()
                } label: {
                    Label("データソースとクレジット", systemImage: "info.circle")
                }
            }
        }
        .formStyle(.grouped)
    }
    #endif
}

private enum SettingsLayout {
    /// macOS の設定ウィンドウの幅
    static let macWindowWidth: CGFloat = 520
    /// macOS の「情報」タブの高さ。ほかのタブは内容に合わせた高さにする。
    static let macAboutTabHeight: CGFloat = 460
}

/// macOS の設定ウィンドウのタブ。
enum SettingsTab: String {
    case general
    case starMap
    case sync
    case about
}

extension SettingsView where PlatformSections == EmptyView {
    init(
        observationModePreference: ObservationModePreference = ObservationModePreference(),
        favoriteSyncReconciler: FavoriteSyncReconciler? = nil
    ) {
        self.init(
            observationModePreference: observationModePreference,
            favoriteSyncReconciler: favoriteSyncReconciler,
            platformSections: { EmptyView() }
        )
    }
}

/// お気に入りの iCloud 同期。切り替えは次回起動後に反映されるため、その旨をトグルのそばに常に出す。
private struct SettingsSyncSection: View {
    @AppStorage(AppSettingsKeys.iCloudSyncEnabled) private var iCloudSyncEnabled: Bool = false
    let reconciler: FavoriteSyncReconciler?
    @State private var isFavoriteImportPresented = false

    var body: some View {
        Section {
            Toggle("お気に入り地点を同期する", isOn: $iCloudSyncEnabled)
                .onAppear {
                    reconciler?.refresh()
                }
                .sheet(isPresented: $isFavoriteImportPresented) {
                    if let reconciler {
                        FavoriteSyncImportView(reconciler: reconciler)
                    }
                }
            if reconciler?.isPendingRestart == true {
                // 切り替えた直後は何も起きないように見えるため、まだ反映されていないことを明示する。
                // 文字までオレンジにすると行の上で読みにくいため、色はアイコンだけに付ける。
                Label {
                    Text(L10n.format("この変更はまだ反映されていません。%@ を再起動してください。", AppDisplayName.current))
                        .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "arrow.clockwise.circle.fill")
                        .foregroundStyle(.orange)
                }
                .font(.callout)
            }
            if reconciler?.isSyncStalled == true {
                // 容量の上限を超えると iCloud への保存が止まるが、一覧はこの端末で使い続けられるため気づきにくい。
                Label {
                    Text("お気に入りが iCloud の容量の上限を超えたため、同期が止まっています。地点を減らすと再開します。")
                        .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "exclamationmark.icloud.fill")
                        .foregroundStyle(.orange)
                }
                .font(.callout)
            }
            if let reconciler {
                FavoriteSyncSettingsRows(reconciler: reconciler) {
                    isFavoriteImportPresented = true
                }
            }
        } header: {
            Text("iCloud 同期")
        } footer: {
            Text(L10n.format("macOS・iPhone でお気に入りを共有します。切り替えは %@ を次に起動したときに反映されます。", AppDisplayName.current))
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct SettingsWeatherSection: View {
    @AppStorage(AppSettingsKeys.windSpeedUnit) private var windSpeedUnit: String = WindSpeedUnit.kmh.rawValue

    var body: some View {
        Section("天気表示") {
            Picker("風速単位", selection: $windSpeedUnit) {
                ForEach(WindSpeedUnit.allCases) { unit in
                    Text(unit.label).tag(unit.rawValue)
                }
            }
        }
    }
}

#if os(macOS)
private struct SettingsObservationModeSection: View {
    @Bindable var observationModePreference: ObservationModePreference

    var body: some View {
        Section("観測モード") {
            Picker("モード", selection: $observationModePreference.mode) {
                ForEach(ObservationMode.allCases) { mode in
                    Label(L10n.tr(mode.titleKey), systemImage: mode.iconSystemName)
                        .tag(mode)
                }
            }

            Text(L10n.tr(observationModePreference.mode.descriptionKey))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
#endif

/// iCloud 同期セクションの差分件数と、選んで追加・取り込む導線。一覧が0件のときは出さない。
/// iCloud モードでは、自動追加されなかった地点（v1 からの残りや、古い一覧の保存で iCloud から消えた地点など）の安全網になる。
private struct FavoriteSyncSettingsRows: View {
    let reconciler: FavoriteSyncReconciler
    let onReview: () -> Void

    private var count: Int {
        reconciler.activeMode == .icloud ? reconciler.localOnly.count : reconciler.cloudOnly.count
    }

    private var title: String {
        reconciler.activeMode == .icloud ? L10n.tr("この端末にのみある地点") : L10n.tr("iCloud にのみある地点")
    }

    var body: some View {
        if count > 0 {
            LabeledContent(title) {
                Text(L10n.format("%d 件", count))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            Button(action: onReview) {
                if reconciler.activeMode == .icloud {
                    Label("確認して追加", systemImage: "icloud.and.arrow.up")
                } else {
                    Label("確認して取り込む", systemImage: "square.and.arrow.down.on.square")
                }
            }
        }
    }
}

private struct SettingsAboutView: View {
    var body: some View {
        Form {
            SettingsAboutSections()
        }
        .formStyle(.grouped)
        // 遷移元の行と同じ名前にして、どこへ移ったかが分かるようにする。
        .navigationTitle("データソースとクレジット")
    }
}

/// 帰属表示とバージョン情報をまとめた補助セクション。
private struct SettingsAboutSections: View {
    private var dataSources: [SettingsDataSource] {
        [
            SettingsDataSource(
                id: "weather",
                title: "天気予報",
                detail: "Apple WeatherKit を使用します。",
                license: nil,
                note: "ネットワーク接続が必要です。",
                attribution: nil,
                links: [],
                showsWeatherBadge: true
            ),
            SettingsDataSource(
                id: "light-pollution",
                title: "光害マップ",
                detail: "Falchi et al. 2016 – World Atlas of Artificial Night Sky Brightness (GFZ Data Services)",
                license: "CC BY 4.0",
                note: "バンドル済みデータを優先して利用します。",
                attribution: "Contains modified World Atlas of Artificial Night Sky Brightness data © Falchi et al. 2016, GFZ Data Services (DOI: 10.5880/GFZ.1.4.2016.001), licensed under CC BY 4.0.",
                links: [
                    SettingsDataSourceLink(title: "Falchi DOI", urlString: SettingsAboutLinks.falchiDOI),
                    SettingsDataSourceLink(title: "CC BY 4.0", urlString: SettingsAboutLinks.ccBy40),
                ].compactMap { $0 },
                showsWeatherBadge: false
            ),
            SettingsDataSource(
                id: "terrain",
                title: "地形データ",
                detail: "Copernicus DEM GLO-30 © DLR/ESA",
                license: "Copernicus DEM GLO-30 License",
                note: "未配置の場合は一部表示・計算が簡略化されます。",
                attribution: "produced using Copernicus WorldDEM-30 © DLR e.V. 2010-2014 and © Airbus Defence and Space GmbH 2014-2018 provided under COPERNICUS by the European Union and ESA; all rights reserved.",
                links: [
                    SettingsDataSourceLink(title: "Copernicus DEM データ概要", urlString: SettingsAboutLinks.copernicusLicense),
                    SettingsDataSourceLink(title: "Copernicus DEM ライセンス", urlString: SettingsAboutLinks.copernicusLicensePDF),
                ].compactMap { $0 },
                showsWeatherBadge: false
            ),
            SettingsDataSource(
                id: "star-catalog",
                title: "星カタログ",
                detail: "HYG Database v4.1 / David Nash (astronexus)",
                license: "CC BY-SA 4.0",
                note: nil,
                attribution: "Star data derived from the HYG Database v4.1 by David Nash (https://github.com/astronexus/HYG-Database), licensed under CC BY-SA 4.0. The bundled star list is a derivative work distributed under the same license.",
                links: [
                    SettingsDataSourceLink(title: "HYG Database (GitHub)", urlString: SettingsAboutLinks.hygDatabase),
                    SettingsDataSourceLink(title: "CC BY-SA 4.0", urlString: SettingsAboutLinks.ccBySa40),
                ].compactMap { $0 },
                showsWeatherBadge: false
            ),
            SettingsDataSource(
                id: "constellation-lines",
                title: "星座線データ",
                detail: "d3-celestial constellation data / Olaf Frohn",
                license: "BSD 3-Clause",
                note: nil,
                attribution: "BSD 3-Clause notice: Copyright (c) Olaf Frohn. Redistribution and use in source and binary forms, with or without modification, are permitted provided that the copyright notice, license conditions, and disclaimer are retained. Provided \"as is\" without warranties.",
                links: [
                    SettingsDataSourceLink(title: "d3-celestial LICENSE", urlString: SettingsAboutLinks.d3CelestialLicense),
                ].compactMap { $0 },
                showsWeatherBadge: false
            ),
        ]
    }

    var body: some View {
        Section("データソースとクレジット") {
            ForEach(dataSources) { dataSource in
                DataSourceRow(dataSource: dataSource)
            }
        }

        Section("アプリ情報") {
            LabeledContent("バージョン") {
                Text(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "-")
                    .foregroundStyle(.secondary)
            }
            LabeledContent("ビルド") {
                Text(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "-")
                    .foregroundStyle(.secondary)
            }
        }
    }
}

private enum SettingsAboutLinks {
    static let falchiDOI = "https://doi.org/10.5880/GFZ.1.4.2016.001"
    static let ccBy40 = "https://creativecommons.org/licenses/by/4.0/"
    static let copernicusLicense = "https://dataspace.copernicus.eu/explore-data/data-collections/copernicus-contributing-missions/collections-description/COP-DEM"
    static let copernicusLicensePDF = "https://documentation.dataspace.copernicus.eu/APIs/SentinelHub/Data/DEM/resources/license/License-COPDEM-30.pdf"
    static let hygDatabase = "https://github.com/astronexus/HYG-Database"
    static let ccBySa40 = "https://creativecommons.org/licenses/by-sa/4.0/"
    static let d3CelestialLicense = "https://github.com/ofrohn/d3-celestial/blob/master/LICENSE"
}

private struct SettingsDataSource: Identifiable {
    let id: String
    let title: LocalizedStringKey
    let detail: LocalizedStringKey
    let license: LocalizedStringKey?
    let note: LocalizedStringKey?
    let attribution: String?
    let links: [SettingsDataSourceLink]
    let showsWeatherBadge: Bool
}

private struct SettingsDataSourceLink: Identifiable {
    let title: LocalizedStringKey
    let destination: URL

    /// URL として解釈できない文字列ならリンクを作らない（行からそのリンクだけが消える）。
    init?(title: LocalizedStringKey, urlString: String) {
        guard let destination = URL(string: urlString) else { return nil }
        self.title = title
        self.destination = destination
    }

    var id: String {
        destination.absoluteString
    }
}

/// データソース 1 件ぶんの行。ライセンス文と帰属表示は長いため、開いたときだけ見せる。
private struct DataSourceRow: View {
    let dataSource: SettingsDataSource
    @State private var isLegalTextExpanded = false

    private var hasLegalText: Bool {
        dataSource.license != nil || dataSource.attribution != nil || !dataSource.links.isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xxs) {
            Text(dataSource.title)
                .font(.subheadline)
                .fontWeight(.medium)
            if dataSource.showsWeatherBadge {
                WeatherAttributionBadge(style: .full)
            }
            Text(dataSource.detail)
                .font(.caption)
                .foregroundStyle(.secondary)
            if let note = dataSource.note {
                Text(note)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if hasLegalText {
                DisclosureGroup(isExpanded: $isLegalTextExpanded) {
                    legalText
                } label: {
                    Text("ライセンスと帰属表示")
                        .font(.caption)
                }
            }
        }
        .padding(.vertical, Spacing.xxs)
    }

    private var legalText: some View {
        VStack(alignment: .leading, spacing: Spacing.xxs) {
            if let license = dataSource.license {
                Text(license)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if let attribution = dataSource.attribution {
                Text(verbatim: attribution)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(dataSource.links) { link in
                Link(destination: link.destination) {
                    Label {
                        Text(link.title)
                            .multilineTextAlignment(.leading)
                    } icon: {
                        Image(systemName: "arrow.up.right.square")
                    }
                    .font(.caption)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, Spacing.xxs)
    }
}

#Preview {
    SettingsView()
}

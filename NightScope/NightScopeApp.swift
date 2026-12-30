import SwiftUI
import AppKit

// MARK: - Commands

struct NightScopeCommands: Commands {
    @FocusedBinding(\.selectedDate) private var selectedDate: Date?
    @FocusedValue(\.observationTimeZone) private var observationTimeZone: TimeZone?
    @FocusedValue(\.refreshAction) private var refreshAction: (() -> Void)?
    @FocusedValue(\.focusSearchAction) private var focusSearchAction: (() -> Void)?
    @FocusedValue(\.currentLocationAction) private var currentLocationAction: (() -> Void)?
    @FocusedValue(\.currentObservationDateProvider) private var currentObservationDateProvider: (() -> Date)?
    @Bindable var observationModePreference: ObservationModePreference
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings

    private var observationCalendar: Calendar {
        ObservationTimeZone.gregorianCalendar(timeZone: observationTimeZone ?? .current)
    }

    var body: some Commands {
        CommandGroup(replacing: .appInfo) {
            Button(L10n.format("%@ について", AppDisplayName.current)) {
                NSApp.orderFrontStandardAboutPanel(nil)
            }
        }

        CommandGroup(after: .sidebar) {
            // ツールバーの項目は幅が足りないと畳まれるため、同じ操作をメニューからも行えるようにする。
            // ダッシュボードや月齢カレンダーが前面でも開けるよう、フォーカス中のウィンドウに頼らず直接開く。
            Button(L10n.tr("星空マップを表示")) {
                openWindow(id: StarMapWindowView.windowID)
            }
            .keyboardShortcut("s", modifiers: [.command, .shift])

            Picker(L10n.tr("観測モード"), selection: $observationModePreference.mode) {
                ForEach(ObservationMode.allCases) { mode in
                    Text(L10n.tr(mode.titleKey)).tag(mode)
                }
            }

            Divider()

            // ⌘←/→ は文字入力中の行頭・行末移動と衝突するため、日付の移動には ⌘[ / ⌘] を使う。
            Button("前日") {
                if let date = selectedDate {
                    selectedDate = observationCalendar.date(byAdding: .day, value: -1, to: date)
                }
            }
            .keyboardShortcut("[", modifiers: .command)
            .disabled(selectedDate == nil)

            Button("翌日") {
                if let date = selectedDate {
                    selectedDate = observationCalendar.date(byAdding: .day, value: 1, to: date)
                }
            }
            .keyboardShortcut("]", modifiers: .command)
            .disabled(selectedDate == nil)

            Divider()

            Button("前の月") {
                if let date = selectedDate {
                    selectedDate = observationCalendar.date(byAdding: .month, value: -1, to: date)
                }
            }
            .keyboardShortcut("[", modifiers: [.command, .option])
            .disabled(selectedDate == nil)

            Button("次の月") {
                if let date = selectedDate {
                    selectedDate = observationCalendar.date(byAdding: .month, value: 1, to: date)
                }
            }
            .keyboardShortcut("]", modifiers: [.command, .option])
            .disabled(selectedDate == nil)

            Divider()

            Button("今日に移動") {
                // アプリ全体の「今日」（観測日）に合わせ、深夜〜明け方は進行中の前夜へ移動する
                selectedDate = currentObservationDateProvider?()
                    ?? observationCalendar.startOfDay(for: Date())
            }
            .keyboardShortcut("t", modifiers: .command)
            .disabled(selectedDate == nil)

            Divider()

            Button("場所を検索") {
                focusSearchAction?()
            }
            .keyboardShortcut("f", modifiers: .command)
            .disabled(focusSearchAction == nil)

            Button("現在地を使用") {
                currentLocationAction?()
            }
            .keyboardShortcut("l", modifiers: .command)
            .disabled(currentLocationAction == nil)
        }

        CommandGroup(after: .newItem) {
            Divider()
            Button("データを更新") {
                refreshAction?()
            }
            .keyboardShortcut("r", modifiers: .command)
            .disabled(refreshAction == nil)
        }

        CommandGroup(after: .windowList) {
            // メインウィンドウを閉じたあと、Dock をクリックしなくても開き直せるようにする。
            Button(L10n.tr("メインウィンドウ")) {
                MainWindowActivator.bringToFront(openWindow: openWindow)
            }
            .keyboardShortcut("0", modifiers: .command)

            Button(L10n.tr("複数地点ダッシュボード")) {
                openWindow(id: DashboardWindowView.windowID)
            }
            .keyboardShortcut("d", modifiers: [.command, .shift])

            Button(L10n.tr("月齢カレンダー")) {
                openWindow(id: LunarCalendarWindowView.windowID)
            }
            .keyboardShortcut("m", modifiers: [.command, .shift])
        }

        // Help Book を持たないため、既定の「ヘルプ」項目（選ぶと「ヘルプは利用できません」と出る）を置き換える。
        CommandGroup(replacing: .help) {
            Button(L10n.tr("データソースとクレジット")) {
                UserDefaults.standard.set(SettingsTab.about.rawValue, forKey: AppSettingsKeys.settingsSelectedTab)
                openSettings()
            }
        }
    }
}

// MARK: - App

@main
struct NightScopeApp: App {
    @State private var weatherAttributionService = WeatherAttributionService()
    @State private var observationModePreference: ObservationModePreference
    private let appController: AppController
    private let rootDependencies: AppRootDependencies
    private let dashboardSceneDependencies: DashboardSceneDependencies

    init() {
        // メインウィンドウは 1 枚で使う前提のため、タブバーの「+」から 2 枚目を作れないようにする。
        NSWindow.allowsAutomaticWindowTabbing = false
        let observationModePreference = ObservationModePreference()
        let appController = AppController()
        let comparisonController = ComparisonController(
            favoriteStore: appController.favoriteStore,
            weatherService: appController.weatherService,
            lightPollutionService: appController.lightPollutionService,
            calculationService: appController.calculationService
        )
        let dashboardCommandBridge = DashboardCommandBridge()

        self._observationModePreference = State(initialValue: observationModePreference)
        self.appController = appController
        self.rootDependencies = AppRootDependencies(
            appController: appController,
            observationModePreference: observationModePreference,
            comparisonController: comparisonController,
            dashboardCommandBridge: dashboardCommandBridge
        )
        self.dashboardSceneDependencies = DashboardSceneDependencies(
            appController: appController,
            dashboardCommandBridge: dashboardCommandBridge,
            observationModePreference: observationModePreference
        )
    }

    var body: some Scene {
        WindowGroup(id: LunarCalendarWindowView.mainWindowID) {
            ContentView(
                dependencies: rootDependencies
            )
                .environment(weatherAttributionService)
        }
        .windowToolbarStyle(.unified(showsTitle: false))
        .defaultSize(width: LayoutMacOS.windowDefaultWidth, height: LayoutMacOS.windowDefaultHeight)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .newItem) {}
            NightScopeCommands(observationModePreference: observationModePreference)
        }

        // WindowGroup だと openWindow のたびに新しいウィンドウが増えるため、単一の Window にする。
        Window(L10n.tr("複数地点ダッシュボード"), id: DashboardWindowView.windowID) {
            DashboardWindowView(dependencies: dashboardSceneDependencies)
                .environment(weatherAttributionService)
        }
        .windowToolbarStyle(.unified(showsTitle: true))
        .defaultSize(width: LayoutMacOS.dashboardDefaultWidth, height: LayoutMacOS.dashboardDefaultHeight)
        .windowResizability(.contentMinSize)
        // メニュー項目は NightScopeCommands で 1 つだけ（⌘⇧D）置き、自動で追加される項目は出さない。
        .commandsRemoved()
        .defaultLaunchBehavior(.suppressed)

        Window(L10n.tr("星空マップ"), id: StarMapWindowView.windowID) {
            StarMapWindowView(viewModel: rootDependencies.starMapViewModel)
        }
        .defaultSize(
            width: LayoutMacOS.starMapWindowDefaultWidth,
            height: LayoutMacOS.starMapWindowDefaultHeight
        )
        .windowResizability(.contentMinSize)
        // メニュー項目は NightScopeCommands の「星空マップを表示」（⌘⇧S）だけにする。
        .commandsRemoved()
        .defaultLaunchBehavior(.suppressed)
        // 開いたまま終了しても、次回の起動時に星空マップだけが先に開かないようにする。
        .restorationBehavior(.disabled)

        Window(L10n.tr("月齢カレンダー"), id: LunarCalendarWindowView.windowID) {
            LunarCalendarWindowView(viewModel: rootDependencies.lunarCalendarViewModel)
        }
        .defaultSize(
            width: LayoutMacOS.lunarCalendarDefaultWidth,
            height: LayoutMacOS.lunarCalendarDefaultHeight
        )
        .windowResizability(.contentMinSize)
        // メニュー項目は NightScopeCommands で 1 つだけ（⌘⇧M）置き、自動で追加される項目は出さない。
        .commandsRemoved()
        .defaultLaunchBehavior(.suppressed)

        Settings {
            SettingsView(
                observationModePreference: observationModePreference,
                favoriteSyncReconciler: appController.favoriteSyncReconciler
            )
                .environment(weatherAttributionService)
        }
    }
}

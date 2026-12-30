import SwiftUI
import AppKit

/// アプリ全体のルートとなる split view 画面。
struct ContentView: View {
    @State private var rootStore: AppRootStore
    /// サイドバーを畳んだ状態。ウィンドウごとに保存し、次回起動時に復元する。
    @SceneStorage("mainWindow.isSidebarHidden") private var isSidebarHidden = false
    @Environment(\.scenePhase) private var scenePhase

    @MainActor
    init(dependencies: AppRootDependencies? = nil) {
        let dependencies = dependencies ?? .makeDefault()
        _rootStore = State(wrappedValue: AppRootStore(dependencies: dependencies))
    }

    private var selectedDateBinding: Binding<Date> {
        Binding(
            get: { rootStore.selectedDate },
            set: { rootStore.detailViewModel.selectedDate = $0 }
        )
    }

    private var columnVisibility: Binding<NavigationSplitViewVisibility> {
        Binding(
            get: { isSidebarHidden ? .detailOnly : .all },
            set: { isSidebarHidden = $0 == .detailOnly }
        )
    }

    var body: some View {
        NavigationSplitView(columnVisibility: columnVisibility) {
            SidebarView(
                viewModel: rootStore.sidebarViewModel,
                selectedDate: selectedDateBinding,
                starMapViewModel: rootStore.starMapViewModel,
                favoriteSyncReconciler: rootStore.favoriteSyncReconciler,
                currentObservationDate: { [detailViewModel = rootStore.detailViewModel] in
                    detailViewModel.currentObservationDate()
                }
            )
            .navigationSplitViewColumnWidth(
                min: LayoutMacOS.sidebarMinWidth,
                ideal: LayoutMacOS.sidebarIdealWidth,
                max: LayoutMacOS.sidebarMaxWidth
            )
        } detail: {
            DetailView(
                viewModel: rootStore.detailViewModel,
                observationModePreference: rootStore.observationModePreference
            )
        }
        .frame(minWidth: LayoutMacOS.windowMinWidth, minHeight: LayoutMacOS.windowMinHeight)
        .onAppear {
            rootStore.appController.onStart()
            // 起動時点ですでに前面なら onChange が来ないため、ここで定期更新を始める
            if scenePhase == .active {
                rootStore.appController.startForegroundRefresh()
            }
        }
        .onChange(of: scenePhase) { _, newPhase in
            // 前面に戻ったら日付と天気を追従させ、前面にある間は定期更新を回す
            if newPhase == .active {
                rootStore.appController.handleSceneDidBecomeActive()
                rootStore.appController.startForegroundRefresh()
            } else {
                rootStore.appController.stopForegroundRefresh()
            }
        }
        // focusedValue はキーボードフォーカスがこのビュー内にあるときしか届かない。
        // 詳細側をクリックした直後でもメニューが使えるよう、ウィンドウ単位で公開する。
        .focusedSceneValue(\.selectedDate, selectedDateBinding)
        .focusedSceneValue(\.observationTimeZone, rootStore.detailViewModel.selectedTimeZone)
        .focusedSceneValue(\.refreshAction, refreshAction)
        .focusedSceneValue(\.focusSearchAction, focusSearchField)
        .focusedSceneValue(\.currentLocationAction, {
            rootStore.appController.locationController.requestCurrentLocation()
        })
        .focusedSceneValue(\.currentObservationDateProvider, {
            rootStore.detailViewModel.currentObservationDate()
        })
    }

    /// メニューの「データを更新」（⌘R）。ツールバーの更新ボタンと同じく、取得中は無効にする。
    private var refreshAction: (() -> Void)? {
        guard !rootStore.detailViewModel.isWeatherLoading else { return nil }
        let appController = rootStore.appController
        return { appController.refreshExternalDataInBackground() }
    }

    private func focusSearchField() {
        let locationController = rootStore.appController.locationController
        guard isSidebarHidden else {
            locationController.searchFocusTrigger += 1
            return
        }
        // サイドバーを畳んでいると検索欄が無いため、先に開いてからフォーカスを移す。
        isSidebarHidden = false
        Task { @MainActor in
            locationController.searchFocusTrigger += 1
        }
    }
}

// MARK: - Main Window

/// メインウィンドウを前面に出す。ダッシュボードや月齢カレンダーから夜を開いたときに使う。
@MainActor
enum MainWindowActivator {
    /// 既存のメインウィンドウがあれば前面に出し、無ければ開く。
    /// - Note: WindowGroup への openWindow は毎回新しいウィンドウを作るため、既存のものを先に探す。
    static func bringToFront(openWindow: OpenWindowAction) {
        let mainWindow = NSApp.windows.first {
            LunarCalendarWindowView.isMainWindow(identifier: $0.identifier?.rawValue)
        }
        guard let mainWindow else {
            openWindow(id: LunarCalendarWindowView.mainWindowID)
            return
        }
        if mainWindow.isMiniaturized {
            mainWindow.deminiaturize(nil)
        }
        mainWindow.makeKeyAndOrderFront(nil)
    }
}

#Preview {
    ContentView()
        .frame(width: 900, height: 700)
}

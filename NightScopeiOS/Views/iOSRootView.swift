import SwiftUI
import UIKit

/// iOS 版のタブ。値は選択中タブの復元（`@SceneStorage`）に使うため、既存のケース名は変えない。
enum AppTab: String, Hashable, CaseIterable {
    case today
    case forecast
    case location
    case starMap
    case lunarCalendar
}

/// iOS 版の主要画面を TabView でまとめるルート View。
struct iOSRootView: View {
    @Environment(\.scenePhase) private var scenePhase
    @State private var rootStore: AppRootStore
    /// 選択中のタブ。アプリを開き直しても同じタブから再開できるよう、シーンごとに保存する。
    @SceneStorage("iOSRootView.selectedTab") private var selectedTab: AppTab = .today
    @State private var hasHandledCurrentActiveState = false

    /// AppRootStore を外部から差し替えられるようにする。
    @MainActor
    init(dependencies: AppRootDependencies? = nil) {
        // @State の初期値は View の再生成のたびに評価されるため、アプリ本体は依存関係を一度だけ作って渡す。
        // ここで作られる AppRootStore は依存関係を参照するだけで、AppController は生成しない。
        _rootStore = State(wrappedValue: AppRootStore(dependencies: dependencies ?? .makeDefault()))
    }

    var body: some View {
        // 主要な画面遷移はタブに集約し、各画面の責務を分ける。
        TabView(selection: $selectedTab) {
            Tab("空模様", systemImage: "moon.stars", value: AppTab.today) {
                iOSTodayView(
                    detailViewModel: rootStore.detailViewModel,
                    observationModePreference: rootStore.observationModePreference,
                    favoriteSyncReconciler: rootStore.favoriteSyncReconciler,
                    onShowLocation: { selectedTab = .location }
                )
            }

            Tab("予報", systemImage: "calendar", value: AppTab.forecast) {
                iOSForecastView(detailViewModel: rootStore.detailViewModel, selectedTab: $selectedTab)
            }

            Tab("場所", systemImage: "mappin.circle", value: AppTab.location) {
                iOSLocationView(
                    sidebarViewModel: rootStore.sidebarViewModel,
                    favoriteSyncReconciler: rootStore.favoriteSyncReconciler
                )
            }

            Tab("星空", systemImage: "sparkles", value: AppTab.starMap) {
                iOSStarMapView(viewModel: rootStore.starMapViewModel)
            }

            Tab("月齢", systemImage: AppIcons.Astronomy.moonPhaseWaxingCrescent, value: AppTab.lunarCalendar) {
                iOSLunarCalendarView(viewModel: rootStore.lunarCalendarViewModel, selectedTab: $selectedTab)
            }
        }
        // 下方向へのスクロール中はタブバーを縮め、内容を広く見せる。
        .tabBarMinimizeBehavior(.onScrollDown)
        .onAppear {
            handleActiveSceneIfNeeded()
        }
        .onChange(of: scenePhase) { _, newPhase in
            guard newPhase == .active else {
                hasHandledCurrentActiveState = false
                rootStore.appController.stopForegroundRefresh()
                return
            }
            handleActiveSceneIfNeeded()
        }
        // SwiftUI の onReceive は Publisher を受け取る API のため、通知の Publisher をそのまま使う（Combine は import しない）。
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
            // 日付境界の変化はシーン復帰とは別経路で反映する。
            guard scenePhase == .active else { return }
            rootStore.appController.handleSceneDidBecomeActive(refreshExternalData: false)
        }
    }

    private func handleActiveSceneIfNeeded() {
        guard scenePhase == .active else { return }
        guard !hasHandledCurrentActiveState else { return }
        hasHandledCurrentActiveState = true
        rootStore.appController.handleSceneDidBecomeActive()
        rootStore.appController.startForegroundRefresh()
    }
}

#Preview {
    iOSRootView()
}

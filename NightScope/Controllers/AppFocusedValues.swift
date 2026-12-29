import SwiftUI

// MARK: - FocusedValues

extension FocusedValues {
    @Entry var selectedDate: Binding<Date>? = nil
    @Entry var observationTimeZone: TimeZone? = nil

    var refreshAction: (() -> Void)? {
        get { self[RefreshActionKey.self] }
        set { self[RefreshActionKey.self] = newValue }
    }
    var focusSearchAction: (() -> Void)? {
        get { self[FocusSearchActionKey.self] }
        set { self[FocusSearchActionKey.self] = newValue }
    }
    var currentLocationAction: (() -> Void)? {
        get { self[CurrentLocationActionKey.self] }
        set { self[CurrentLocationActionKey.self] = newValue }
    }
    /// 現在の観測日（アプリ全体の「今日」）を返す。「今日に移動」で使う。
    var currentObservationDateProvider: (() -> Date)? {
        get { self[CurrentObservationDateProviderKey.self] }
        set { self[CurrentObservationDateProviderKey.self] = newValue }
    }
    /// 星空マップを開く。開けない間（計算中など）は nil にしてメニュー項目を無効にする。
    var showStarMapAction: (() -> Void)? {
        get { self[ShowStarMapActionKey.self] }
        set { self[ShowStarMapActionKey.self] = newValue }
    }
}

private struct RefreshActionKey: FocusedValueKey { typealias Value = () -> Void }
private struct FocusSearchActionKey: FocusedValueKey { typealias Value = () -> Void }
private struct CurrentLocationActionKey: FocusedValueKey { typealias Value = () -> Void }
private struct CurrentObservationDateProviderKey: FocusedValueKey { typealias Value = () -> Date }
private struct ShowStarMapActionKey: FocusedValueKey { typealias Value = () -> Void }

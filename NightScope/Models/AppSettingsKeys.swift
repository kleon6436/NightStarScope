import Foundation

/// アプリ設定の UserDefaults キー。
enum AppSettingsKeys {
    /// お気に入りの iCloud 同期を有効にするトグル（`@AppStorage` と共有）。
    static let iCloudSyncEnabled = "iCloudSyncEnabled"
    /// 風速の表示単位（`WindSpeedUnit.rawValue`）。
    static let windSpeedUnit = "windSpeedUnit"
    /// macOS の設定ウィンドウで最後に開いていたタブ（`SettingsTab.rawValue`）。
    static let settingsSelectedTab = "settingsSelectedTab"
}

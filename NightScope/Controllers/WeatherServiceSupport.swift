import Foundation
import CoreLocation
import Observation

// MARK: - 共通結果型

/// WeatherKit / HTTP 取得結果を共通形式で保持する。
struct WeatherFetchResult {
    let weatherByDate: [String: DayWeatherSummary]
    let errorMessage: String?
    let lastModifiedDate: Date?
    let locationKey: String
    let timeZoneIdentifier: String
    /// 取得時点の現在気温（℃）。取得失敗時は nil。
    var currentTemperatureCelsius: Double? = nil
    /// 現在気温の観測時刻（`CurrentWeather.date`）。
    var currentObservedAt: Date? = nil
    /// キャッシュから返した結果のとき、その予報を実際に取得した時刻。新規取得なら nil。
    /// キャッシュ由来の結果で鮮度（TTL）を延長しないために使う。
    var cachedAt: Date? = nil
}

/// 天気データ取得の失敗理由を利用者向け文言へ変換する。
enum WeatherServiceError: Error, LocalizedError {
    case invalidURL
    case invalidResponse(statusCode: Int)
    case invalidData
    case decodingError(underlying: Error)
    case networkError(underlying: Error)

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            return L10n.tr("URLの生成に失敗しました。")
        case .invalidResponse(let statusCode):
            return L10n.format("天気APIのステータスコードが不正です: %d", statusCode)
        case .invalidData:
            return L10n.tr("天気APIの取得データが不正です。")
        case .decodingError(let underlying):
            return L10n.format("天気データの解析に失敗しました: %@", underlying.localizedDescription)
        case .networkError(let underlying):
            return L10n.format("ネットワークエラーが発生しました: %@", underlying.localizedDescription)
        }
    }
}

/// 天気取得・参照・切り替え処理の共通インターフェース。
@MainActor
protocol WeatherProviding: AnyObject, Observable, Sendable {
    var weatherByDate: [String: DayWeatherSummary] { get }
    var isLoading: Bool { get }
    var errorMessage: String? { get }
    /// 観測地の現在気温（℃）。未取得・古すぎる場合は nil。
    var currentTemperatureCelsius: Double? { get }
    /// 表示中の予報を取得した時刻。未取得なら nil。
    var lastUpdated: Date? { get }

    func fetchWeather(latitude: Double, longitude: Double, timeZone: TimeZone) async
    func summary(for date: Date) -> DayWeatherSummary?

    // MARK: - 拡張 API（WeatherKit 移行対応）
    func fetchWeatherSnapshot(latitude: Double, longitude: Double, timeZone: TimeZone) async -> WeatherFetchResult
    func applyFetchResult(_ result: WeatherFetchResult)
    func summary(for date: Date, from weatherByDate: [String: DayWeatherSummary], timeZone: TimeZone) -> DayWeatherSummary?
    func isForecastOutOfRange(for date: Date, in weatherByDate: [String: DayWeatherSummary], timeZone: TimeZone) -> Bool
    func dateKey(_ date: Date, timeZone: TimeZone) -> String
    func prepareForLocationChange(latitude: Double, longitude: Double, timeZone: TimeZone)
    /// 取得結果を `applyFetchResult` で反映するまでの間、読み込み中として表示させる。
    /// `fetchWeatherSnapshot` は公開状態を変えないため、その結果を待つ側が呼ぶ。
    func beginLoading()
}


extension WeatherProviding {
    var lastUpdated: Date? { nil }
    /// 読み込み中の表示を持たない実装（テスト用の代役など）では何もしない。
    func beginLoading() {}
}

import Foundation

// MARK: - Models

// MARK: - Dew Risk

/// 光学機器への結露リスクを段階で表す。
enum DewRiskLevel: Sendable {
    case low, medium, high

    /// 露点差 (°C) から段階を決める。結露リスク表示とスコアで共有する唯一の閾値定義。
    init(dewpointSpread spread: Double) {
        if spread < 2.0 {
            self = .high
        } else if spread < 5.0 {
            self = .medium
        } else {
            self = .low
        }
    }
}

/// 1 時間単位の天気情報を保持するモデル。
struct HourlyWeather {
    let date: Date
    let temperatureCelsius: Double
    let cloudCoverPercent: Double
    let precipitationMM: Double
    let windSpeedKmh: Double
    let humidityPercent: Double
    let dewpointCelsius: Double
    let weatherCode: Int
    /// 視程（メートル）。大気透明度の直接測定値。nil = データなし
    let visibilityMeters: Double?
    /// 瞬間最大風速（km/h）。シーイング評価に使用。nil = データなし
    let windGustsKmh: Double?
    /// 500hPa 高度（≈ 5.5km）の風速（km/h）。シーイング評価に使用。nil = データなし
    let windSpeedKmh500hpa: Double?
}

/// 夜間の天気を集計し、観測可否に使いやすい指標へ変換する。
struct DayWeatherSummary {
    private struct Aggregates {
        let cloudSum: Double
        let windSum: Double
        let humiditySum: Double
        let dewpointSpreadSum: Double
        let maxPrecipitation: Double
        let minTemperature: Double
        let maxTemperature: Double
        /// 夜間で最も深刻な天気コード。WMO コードの数値は深刻度の順ではないため、順位表で比べる。
        let mostSevereWeatherCode: Int

        let visibilitySum: Double
        let visibilityCount: Int
        let maxWindGusts: Double?

        let wind500Sum: Double
        let wind500Count: Int

        static func build(from hours: [HourlyWeather]) -> Aggregates {
            var cloudSum = 0.0
            var windSum = 0.0
            var humiditySum = 0.0
            var dewpointSpreadSum = 0.0
            var maxPrecipitation = -Double.infinity
            var minTemperature = Double.infinity
            var maxTemperature = -Double.infinity
            var mostSevereWeatherCode = 0
            var highestSeverity = DayWeatherSummary.severityRank(forWeatherCode: 0)

            var visibilitySum = 0.0
            var visibilityCount = 0
            var maxWindGusts: Double?

            var wind500Sum = 0.0
            var wind500Count = 0

            for hour in hours {
                cloudSum += hour.cloudCoverPercent
                windSum += hour.windSpeedKmh
                humiditySum += hour.humidityPercent
                dewpointSpreadSum += (hour.temperatureCelsius - hour.dewpointCelsius)
                maxPrecipitation = max(maxPrecipitation, hour.precipitationMM)
                minTemperature = min(minTemperature, hour.temperatureCelsius)
                maxTemperature = max(maxTemperature, hour.temperatureCelsius)
                let severity = DayWeatherSummary.severityRank(forWeatherCode: hour.weatherCode)
                if severity > highestSeverity {
                    highestSeverity = severity
                    mostSevereWeatherCode = hour.weatherCode
                }

                if let visibility = hour.visibilityMeters {
                    visibilitySum += visibility
                    visibilityCount += 1
                }
                if let gust = hour.windGustsKmh {
                    maxWindGusts = max(maxWindGusts ?? -Double.infinity, gust)
                }
                if let wind500 = hour.windSpeedKmh500hpa {
                    wind500Sum += wind500
                    wind500Count += 1
                }
            }

            return Aggregates(
                cloudSum: cloudSum,
                windSum: windSum,
                humiditySum: humiditySum,
                dewpointSpreadSum: dewpointSpreadSum,
                maxPrecipitation: maxPrecipitation,
                minTemperature: minTemperature,
                maxTemperature: maxTemperature,
                mostSevereWeatherCode: mostSevereWeatherCode,
                visibilitySum: visibilitySum,
                visibilityCount: visibilityCount,
                maxWindGusts: maxWindGusts,
                wind500Sum: wind500Sum,
                wind500Count: wind500Count
            )
        }
    }

    let date: Date
    let nighttimeHours: [HourlyWeather]

    private let aggregates: Aggregates

    init(date: Date, nighttimeHours: [HourlyWeather]) {
        self.date = date
        self.nighttimeHours = nighttimeHours
        self.aggregates = Aggregates.build(from: nighttimeHours)
    }

    var avgCloudCover: Double {
        guard !nighttimeHours.isEmpty else { return 0 }
        return aggregates.cloudSum / Double(nighttimeHours.count)
    }

    var maxPrecipitation: Double {
        guard !nighttimeHours.isEmpty else { return 0 }
        return aggregates.maxPrecipitation
    }

    var avgWindSpeed: Double {
        guard !nighttimeHours.isEmpty else { return 0 }
        return aggregates.windSum / Double(nighttimeHours.count)
    }

    var minTemperature: Double {
        guard !nighttimeHours.isEmpty else { return 0 }
        return aggregates.minTemperature
    }

    var maxTemperature: Double {
        guard !nighttimeHours.isEmpty else { return 0 }
        return aggregates.maxTemperature
    }

    /// 夜間の最低〜最高気温（℃）。データなし時は nil（`minTemperature` のように 0 へ丸めない）。
    var nightTemperatureRange: ClosedRange<Double>? {
        guard !nighttimeHours.isEmpty else { return nil }
        return aggregates.minTemperature...aggregates.maxTemperature
    }

    /// 気温と露点の平均差（大気の透明度の代理指標・結露リスク評価）
    var avgDewpointSpread: Double {
        guard !nighttimeHours.isEmpty else { return 0 }
        return aggregates.dewpointSpreadSum / Double(nighttimeHours.count)
    }

    /// 夜間の結露リスクレベル。データなし時は nil。
    var dewRiskLevel: DewRiskLevel? {
        guard !nighttimeHours.isEmpty else { return nil }
        return DewRiskLevel(dewpointSpread: avgDewpointSpread)
    }

    /// 視程の夜間平均（メートル）。データなし時は nil
    var avgVisibilityMeters: Double? {
        guard aggregates.visibilityCount > 0 else { return nil }
        return aggregates.visibilitySum / Double(aggregates.visibilityCount)
    }

    /// 夜間の最大突風速度（km/h）。データなし時は nil
    var maxWindGusts: Double? {
        aggregates.maxWindGusts
    }

    /// 500hPa（≈ 5.5km）の夜間平均風速（km/h）。データなし時は nil
    var avgWindSpeed500hpa: Double? {
        guard aggregates.wind500Count > 0 else { return nil }
        return aggregates.wind500Sum / Double(aggregates.wind500Count)
    }

    /// 夜間で最も深刻な天気コード（WMO）
    var representativeWeatherCode: Int {
        aggregates.mostSevereWeatherCode
    }

    /// WMO 天気コードの深刻度の順位。大きいほど観測への影響が大きい。
    /// 根拠: コードの数値は現象の分類順で、深刻度の順ではない（にわか雨 80 は大雪 75 より大きい）。
    ///       数値の最大を代表にすると、弱いにわか雨が大雪や大雨より優先されてしまう。
    /// 順位は「雷 > 強い降水 > 並の降水 > 弱い降水 > 霧雨 > 霧 > 雲」とし、同じ強さなら雪・みぞれを雨より上に置く。
    static func severityRank(forWeatherCode code: Int) -> Int {
        switch code {
        case 0:          return 0
        case 1:          return 1
        case 2:          return 2
        case 3:          return 3
        case 45, 48:     return 10
        case 51, 53, 55: return 20
        case 61, 80:     return 30   // 小雨・弱いにわか雨
        case 71, 77, 85: return 32   // 小雪・細雪・弱いにわか雪
        case 63, 81:     return 40   // 雨・にわか雨
        case 73:         return 42   // 雪
        case 68:         return 45   // みぞれ・着氷性の雨
        case 65, 82:     return 50   // 大雨・激しいにわか雨
        case 75, 86:     return 52   // 大雪・強いにわか雪
        case 95:         return 60   // 雷雨
        case 96, 99:     return 62   // 雷雨（ひょう）
        // 未定義のコードは表示上「不明」になる。採点は 45 以上を観測不可として扱うため、
        // 45 以上は霧と降水の間、45 未満は既知の晴れ・曇りより上で霧より下に置く。
        default:         return code >= 45 ? 15 : 5
        }
    }

    var weatherIconName: String {
        let code = representativeWeatherCode
        switch code {
        case 0:          return AppIcons.Weather.clearNightFill
        case 1:          return AppIcons.Weather.clearNightFill
        case 2:          return AppIcons.Weather.partlyCloudyNightFill
        case 3:          return AppIcons.Weather.cloudFill
        case 45, 48:     return AppIcons.Weather.cloudFogFill
        case 51, 53, 55: return AppIcons.Weather.cloudDrizzleFill
        case 61:         return AppIcons.Weather.cloudRainFill
        case 63:         return AppIcons.Weather.cloudRainFill
        case 65:         return AppIcons.Weather.cloudHeavyrainFill
        case 68:         return AppIcons.Weather.cloudSleetFill
        case 71, 73, 75: return AppIcons.Weather.cloudSnowFill
        case 77:         return AppIcons.Weather.cloudSnowFill
        case 80, 81, 82: return AppIcons.Weather.cloudRainFill
        case 85, 86:     return AppIcons.Weather.cloudSnowFill
        case 95:         return AppIcons.Weather.cloudBoltFill
        case 96, 99:     return AppIcons.Weather.cloudBoltRainFill
        default:         return AppIcons.Weather.cloudFill
        }
    }

    var weatherLabel: String {
        let code = representativeWeatherCode
        switch code {
        case 0:        return L10n.tr("快晴")
        case 1:        return L10n.tr("晴れ")
        case 2:        return L10n.tr("晴れ時々曇り")
        case 3:        return L10n.tr("曇り")
        case 45, 48:   return L10n.tr("霧")
        case 51, 53, 55: return L10n.tr("霧雨")
        case 61:       return L10n.tr("小雨")
        case 63:       return L10n.tr("雨")
        case 65:       return L10n.tr("大雨")
        case 68:       return L10n.tr("みぞれ・着氷性の雨")
        case 71:       return L10n.tr("小雪")
        case 73:       return L10n.tr("雪")
        case 75:       return L10n.tr("大雪")
        case 77:       return L10n.tr("細雪")
        case 80, 81, 82: return L10n.tr("にわか雨")
        case 85, 86:   return L10n.tr("にわか雪")
        case 95:       return L10n.tr("雷雨")
        case 96, 99:   return L10n.tr("雷雨（ひょう）")
        default:       return L10n.tr("不明")
        }
    }
}

// MARK: - WindSpeedUnit

/// 風速表示の単位を切り替えるための列挙型。
enum WindSpeedUnit: String, CaseIterable, Identifiable {
    case kmh  = "km/h"
    case ms   = "m/s"
    case knot = "kn"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .kmh:  return "km/h"
        case .ms:   return "m/s"
        case .knot: return L10n.tr("ノット (kn)")
        }
    }

    /// WeatherService が km/h に変換済みの風速値をこの単位に変換してフォーマットする
    func format(_ kmh: Double) -> String {
        switch self {
        case .kmh:  return L10n.format("風速 %.0f km/h", kmh)
        case .ms:   return L10n.format("風速 %.1f m/s", kmh / 3.6)
        case .knot: return L10n.format("風速 %.0f kn", kmh / 1.852)
        }
    }
}

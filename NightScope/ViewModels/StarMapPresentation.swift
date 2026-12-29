import Foundation
import CoreLocation
import SwiftUI

/// BV 色指数から恒星の見た目の色を近似する。
func starColorForBV(_ bvIndex: Double?) -> Color {
    guard let bv = bvIndex else { return .white }
    let table: [(bv: Double, r: Double, g: Double, b: Double)] = [
        (-0.40, 0.55, 0.65, 1.00),
        (-0.20, 0.70, 0.80, 1.00),
        (0.00, 0.90, 0.92, 1.00),
        (0.15, 1.00, 1.00, 1.00),
        (0.40, 1.00, 0.96, 0.85),
        (0.65, 1.00, 0.88, 0.65),
        (1.00, 1.00, 0.75, 0.45),
        (1.40, 1.00, 0.58, 0.30),
        (2.00, 1.00, 0.40, 0.20),
    ]
    guard let first = table.first, let last = table.last else { return .white }
    if bv <= first.bv { return Color(red: first.r, green: first.g, blue: first.b) }
    if bv >= last.bv { return Color(red: last.r, green: last.g, blue: last.b) }
    for i in 1..<table.count {
        let prev = table[i - 1], next = table[i]
        if bv <= next.bv {
            let t = (bv - prev.bv) / (next.bv - prev.bv)
            return Color(
                red: prev.r + t * (next.r - prev.r),
                green: prev.g + t * (next.g - prev.g),
                blue: prev.b + t * (next.b - prev.b)
            )
        }
    }
    return .white
}

/// 描画対象の恒星 1 件分の座標と色を保持する。
struct StarPosition {
    let catalogIndex: Int
    let star: Star
    let altitude: Double
    let azimuth: Double
    let precomputedColor: Color
    /// 暗い星をまとめて描くときの色バケット（`StarMapStarStyle.colorBucket(forBV:)`）。
    let colorBucket: Int
}

/// 銀河面の帯を描くためのサンプル点。
struct MilkyWayBandPoint: Sendable {
    let az: Double
    let alt: Double
    let halfH: Double
    let li: Double
}

/// 星座線の 2 点を地平直交座標（x=東, y=北, z=天頂の単位ベクトル）へ変換した結果。
/// 端点は描画用に高度 -5° 未満を -5° へ持ち上げてある（方位は保つ）。
struct ConstellationLineSegment: Sendable {
    let start: (x: Double, y: Double, z: Double)
    let end: (x: Double, y: Double, z: Double)
}

/// 星座ラベルを配置する水平座標系の位置。
struct ConstellationLabelAltAz {
    let alt: Double
    let az: Double
    let name: String
}

// MARK: - Selection

/// 星図で選択できる天体の識別子。時刻が進んでも同じ天体を指し続ける。
enum StarMapSelectionTarget: Hashable, Sendable {
    case star(catalogIndex: Int)
    case planet(name: String)
    case moon
    case meteorShowerRadiant(showerID: String)
    case galacticCenter
}

/// 選択中の天体の表示データ。表示時刻での位置を持ち、iOS / macOS の情報カードが同じ値を描く。
struct StarMapSelectedObject: Identifiable, Equatable, Sendable {
    enum Kind: Sendable {
        case star
        case planet
        case moon
        case meteorShowerRadiant
        case galacticCenter
    }

    let target: StarMapSelectionTarget
    let kind: Kind
    /// ローカライズ済みの表示名。
    let name: String
    /// 視等級。月・放射点・銀河系中心には無い。
    let magnitude: Double?
    /// 表示時刻での高度（度）。
    let altitude: Double
    /// 表示時刻での方位角（度, 0=北, 時計回り）。
    let azimuth: Double
    /// 種別ごとの補足（月の輝面比、流星群の極大 ZHR など）。ローカライズ済み。
    let detail: String?

    var id: StarMapSelectionTarget { target }

    /// ローカライズ済みの種別名。
    var kindName: String {
        switch kind {
        case .star: return L10n.tr("starmap.kind.star")
        case .planet: return L10n.tr("starmap.kind.planet")
        case .moon: return L10n.tr("starmap.kind.moon")
        case .meteorShowerRadiant: return L10n.tr("starmap.kind.meteorRadiant")
        case .galacticCenter: return L10n.tr("starmap.kind.galacticCenter")
        }
    }

    var symbolName: String {
        switch kind {
        case .star: return AppIcons.Astronomy.starFill
        case .planet: return AppIcons.Astronomy.planet
        case .moon: return AppIcons.Astronomy.moonFill
        case .meteorShowerRadiant: return AppIcons.Astronomy.meteorRadiant
        case .galacticCenter: return AppIcons.Astronomy.sparkles
        }
    }

    var magnitudeText: String? {
        magnitude.map { L10n.number($0, fractionDigits: 1) }
    }

    var altitudeText: String {
        DisplayFormat.degrees(altitude)
    }

    /// 方位名と角度（例: "南東 135.0°"）。
    var azimuthText: String {
        StarMapPresentation.azimuthName(for: azimuth) + " " + DisplayFormat.degrees(azimuth)
    }

    /// VoiceOver 用の 1 文。
    var accessibilityDescription: String {
        var parts = [name, kindName]
        if let magnitudeText {
            parts.append(L10n.tr("等級") + " " + magnitudeText)
        }
        parts.append(L10n.tr("仰角") + " " + altitudeText)
        parts.append(L10n.tr("方位") + " " + azimuthText)
        if let detail {
            parts.append(detail)
        }
        return parts.joined(separator: L10n.tr("list.separator"))
    }
}

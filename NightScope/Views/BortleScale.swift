import SwiftUI

/// Bortle スケール（1〜9）に対応するアプリ共通のカラーランプ。
/// サイドバー・ダッシュボード・光害マップタイルはすべてこの 1 本のランプを使う。
enum BortleScale {

    /// Bortle クラス（1〜9）ごとの RGB 成分（0〜1）。
    private static let ramp: [(r: Double, g: Double, b: Double)] = [
        (0.10, 0.10, 0.18),  // 1
        (0.17, 0.24, 0.42),  // 2
        (0.18, 0.44, 0.69),  // 3
        (0.25, 0.62, 0.35),  // 4
        (0.62, 0.83, 0.35),  // 5
        (0.91, 0.83, 0.30),  // 6
        (0.94, 0.64, 0.23),  // 7
        (0.91, 0.33, 0.25),  // 8
        (0.95, 0.91, 0.89)   // 9
    ]

    /// Bortle クラスを四捨五入し 1...9 に丸めた RGB 成分（0〜1）を返す。
    static func rgb(for bortleClass: Double) -> (r: Double, g: Double, b: Double) {
        // NaN / 極端値でも Int 変換がトラップしないよう Double のまま 1...9 に丸める
        let clamped = min(9, max(1, bortleClass.rounded()))
        return ramp[Int(clamped) - 1]
    }

    /// Bortle クラスに対応する表示色。
    static func color(for bortleClass: Double) -> Color {
        let components = rgb(for: bortleClass)
        return Color(red: components.r, green: components.g, blue: components.b)
    }
}

extension DisplayFormat {
    /// Bortle クラスの数値部分を小数 1 桁で返す（例: "4.3"）。
    /// 同じ地点の値が画面ごとに「4」と「4.3」で食い違わないよう、桁数はここで 1 か所に決める。
    static func bortle(_ bortleClass: Double) -> String {
        L10n.number(bortleClass, fractionDigits: 1)
    }
}

/// Bortle クラスの色を示す小さな丸。
/// ランプの両端（クラス 1 はほぼ黒、クラス 9 はほぼ白）は背景に溶けるため、細い縁取りで輪郭を保つ。
struct BortleDot: View {
    let bortleClass: Double
    var diameter: CGFloat = BortleDot.defaultDiameter

    static let defaultDiameter: CGFloat = 8
    private static let outlineWidth: CGFloat = 1

    var body: some View {
        Circle()
            .fill(BortleScale.color(for: bortleClass))
            .overlay {
                Circle().strokeBorder(.separator, lineWidth: Self.outlineWidth)
            }
            .frame(width: diameter, height: diameter)
            .accessibilityHidden(true)
    }
}

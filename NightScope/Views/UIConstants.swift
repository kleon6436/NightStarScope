import SwiftUI

// MARK: - Spacing

enum Spacing {
    /// 4pt
    static let xxs: CGFloat = 4
    /// 8pt
    static let xs: CGFloat = 8
    /// 16pt
    static let sm: CGFloat = 16
    /// 24pt
    static let md: CGFloat = 24
    /// 32pt
    static let lg: CGFloat = 32
}

// MARK: - Placeholder

enum Placeholder {
    /// 値が無い欄の表記。翻訳対象外のため `Text(verbatim:)` などで表示する。
    static let dash = "—"
}

// MARK: - Display Format

enum DisplayFormat {
    /// 角度（度）を度記号付きの表示文字列にする（例: "12.3°"）。
    /// 小数点は利用者の地域設定に合わせる（`L10n.format` で出す他の数値と揃える）。
    static func degrees(_ degrees: Double, fractionDigits: Int = 1) -> String {
        L10n.number(degrees, fractionDigits: fractionDigits) + "°"
    }

    /// 時間の長さを単位付きの表示文字列にする（ja: "9.0時間" / en: "9.0 hr"）。
    /// 暗夜や観測窓の長さはカード・タイムライン・予報のどこでもこの表記に揃える。
    static func hours(
        _ hours: Double,
        fractionDigits: Int = 1,
        locale: Locale = .autoupdatingCurrent
    ) -> String {
        Measurement(value: hours, unit: UnitDuration.hours).formatted(
            .measurement(
                width: .abbreviated,
                usage: .asProvided,
                numberFormatStyle: .number.precision(.fractionLength(fractionDigits))
            )
            .locale(locale)
        )
    }

    /// 緯度・経度を固定書式（小数点はピリオド）で並べる（例: "35.6812°, 139.7671°"）。
    /// 小数点がカンマの地域設定でも、区切りのカンマと紛れないようにする。
    static func coordinate(latitude: Double, longitude: Double, fractionDigits: Int = 4) -> String {
        let style = FloatingPointFormatStyle<Double>.number
            .precision(.fractionLength(fractionDigits))
            .grouping(.never)
            .locale(Locale(identifier: "en_US_POSIX"))
        return "\(latitude.formatted(style))°, \(longitude.formatted(style))°"
    }
}

// MARK: - Layout

enum Layout {
    /// ウインドウ・シート・タブバー・浮遊パネルの角丸半径
    static let containerCornerRadius: CGFloat = 20
    /// カードの角丸半径
    static let cardCornerRadius: CGFloat = 16
    /// カード内の行・地図・入力欄の角丸半径
    static let innerCornerRadius: CGFloat = 12
    /// カードの内側パディング
    static let cardPadding: CGFloat = 16
    /// チップ・ツールチップ・セルの角丸半径
    static let smallCornerRadius: CGFloat = 8
    /// サイドバー水平パディング
    static let sidebarHorizontalPadding: CGFloat = 16
    /// サイドバー垂直パディング
    static let sidebarVerticalPadding: CGFloat = 16
    /// 地図コンテナの角丸半径
    static let mapCornerRadius: CGFloat = innerCornerRadius
    /// 地図コンテナ内の補助ラベル間隔
    static let mapInstructionSpacing: CGFloat = 8
    /// 地図コンテナの最小高
    static let mapMinHeight: CGFloat = 160
    /// 地図コンテナの最大高
    static let mapMaxHeight: CGFloat = 200
    /// 地図上ボタン（現在地）のサイズ
    static let mapButtonSize: CGFloat = 28
    /// 地図上のアイコンサイズ
    static let mapIconSize: CGFloat = 14
    /// 地図コンテナの枠線太さ
    static let mapSeparatorLineWidth: CGFloat = 0.5
    /// サイドバー補助ラベルの固定幅
    static let sidebarStatusWidth: CGFloat = 64
}

enum SearchResultsLayout {
    static func needsScroll(resultCount: Int, visibleRowCapacity: CGFloat) -> Bool {
        CGFloat(resultCount) > floor(visibleRowCapacity)
    }
}

// MARK: - Card Visual

enum CardVisual {
    /// カード左側ビジュアルの統一幅
    static let width: CGFloat = 52
    /// 要約カード左側ビジュアル列の統一高さ
    static let metricVisualHeight: CGFloat = 44
    /// 半円ゲージの統一高さ
    static let arcHeight: CGFloat = 28
    /// 月相アイコンのフォントサイズ
    static let moonIconSize: CGFloat = 40
    /// ゲージ共通のストローク幅
    static let strokeWidth: Double = 5
    /// ゲージ共通のトラック透過度
    static let trackOpacity: Double = 0.12
}

// MARK: - Interaction

enum Interaction {
    /// ポインタを載せた行に重ねる塗りの濃さ。
    static let hoverFillOpacity: Double = 0.06
}

// MARK: - Animation

extension Animation {
    /// アプリ標準スプリングアニメーション
    static let standard: Animation = .spring(duration: 0.3)
}

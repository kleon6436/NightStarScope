import SwiftUI

enum LayoutMacOS {
    /// ウィンドウ最小幅。サイドバーを最大幅まで広げた状態でも詳細ペインが最小幅を保てる値にする。
    /// これより狭いと分割ビューがウィンドウからはみ出し、サイドバーの左端が切れる。
    static let windowMinWidth: CGFloat = sidebarMaxWidth + detailMinWidth + scrollerAndDividerAllowance
    /// 詳細ペインの最小幅。要約カード 2 列とその間隔、左右の余白が収まる幅。
    static let detailMinWidth: CGFloat = summaryCardMinWidth * 2 + Spacing.xs + Spacing.md * 2
    /// スクロールバーを常に表示する設定で詳細ペインに加わる幅（16pt）と、分割線の幅（1pt）を見込んだ余裕。
    static let scrollerAndDividerAllowance: CGFloat = 20
    /// ウィンドウ最小高。1280×800 の画面でもメニューバーと Dock を除いた領域に収まる値にする。
    /// サイドバーと詳細はどちらもスクロールするため、これより低くしても内容は欠けない。
    static let windowMinHeight: CGFloat = 620
    /// 初回起動時のウィンドウ幅。ヒーロー帯が 2 列で収まる幅にする。
    static let windowDefaultWidth: CGFloat = 1280
    /// 初回起動時のウィンドウ高
    static let windowDefaultHeight: CGFloat = 860
    /// ダッシュボードウィンドウの最小幅
    static let dashboardMinWidth: CGFloat = 880
    /// ダッシュボードウィンドウの最小高
    static let dashboardMinHeight: CGFloat = 600
    /// ダッシュボードウィンドウの初期幅
    static let dashboardDefaultWidth: CGFloat = 1100
    /// ダッシュボードウィンドウの初期高
    static let dashboardDefaultHeight: CGFloat = 720
    /// 月齢カレンダーウィンドウのカレンダー側の最小幅
    static let lunarCalendarGridMinWidth: CGFloat = 380
    /// 月齢カレンダーウィンドウの詳細パネルの幅
    static let lunarCalendarDetailWidth: CGFloat = 240
    /// 月齢カレンダーウィンドウの最小幅。カレンダー・詳細パネルと、その間と右端の余白が収まる幅。
    static let lunarCalendarMinWidth: CGFloat = lunarCalendarGridMinWidth + lunarCalendarDetailWidth + Spacing.md * 2
    /// 月齢カレンダーウィンドウの最小高
    static let lunarCalendarMinHeight: CGFloat = 520
    /// 月齢カレンダーウィンドウの初期幅
    static let lunarCalendarDefaultWidth: CGFloat = 720
    /// 月齢カレンダーウィンドウの初期高
    static let lunarCalendarDefaultHeight: CGFloat = 600
    /// 星空マップウィンドウの最小幅
    static let starMapWindowMinWidth: CGFloat = 720
    /// 星空マップウィンドウの最小高
    static let starMapWindowMinHeight: CGFloat = 560
    /// 星空マップウィンドウのキャンバス最小高
    static let starMapCanvasMinHeight: CGFloat = 360
    /// 星空マップウィンドウの初期幅
    static let starMapWindowDefaultWidth: CGFloat = 1100
    /// 星空マップウィンドウの初期高
    static let starMapWindowDefaultHeight: CGFloat = 820
    /// ツールバー中央に出す地点名の最大幅。これより長い名前は末尾を省略する。
    static let toolbarLocationNameMaxWidth: CGFloat = 240
    /// サイドバー地図の高さ。サイドバーがスクロールするため、内容の増減で変えない。
    static let sidebarMapHeight: CGFloat = 200
    /// サイドバーのカレンダーセルの高さ
    static let sidebarCalendarCellHeight: CGFloat = 24
    /// サイドバー内のリスト面に重ねる塗りの濃さ
    static let sidebarListSurfaceOpacity: Double = 0.06
    /// アイコンだけのボタンに確保するクリック領域の一辺
    static let iconButtonHitSize: CGFloat = 24
    /// サイドバー最小幅
    static let sidebarMinWidth: CGFloat = 260
    /// サイドバー理想幅
    static let sidebarIdealWidth: CGFloat = 280
    /// サイドバー最大幅（コンテンツ300pt + 左右余白16pt）
    static let sidebarMaxWidth: CGFloat = 332
    /// 要約カード4枚の共通最小幅
    static let summaryCardMinWidth: CGFloat = 220
    /// 星空マップで選んだ天体の情報カードの最大幅
    static let starMapSelectionCardMaxWidth: CGFloat = 320
    /// 予報テーブル「夜」列の幅（日付 + 今夜/明夜のラベルが英語でも収まる幅）
    static let forecastDateColumn: CGFloat = 150
    /// 幅の狭い構成での「夜」列の幅。相対ラベルは収まるときだけ出す。
    static let forecastDateColumnCompact: CGFloat = 124
    /// 予報テーブル「星空指数」列の最小幅（可変列）
    static let forecastIndexColumnMinWidth: CGFloat = 150
    /// 幅の狭い構成での「星空指数」列の最小幅
    static let forecastIndexColumnCompactMinWidth: CGFloat = 136
    /// 予報テーブル「星空指数」列の最大幅。広いウィンドウで列が離れすぎないよう上限を置く。
    static let forecastIndexColumnMaxWidth: CGFloat = 240
    /// 予報テーブル「雲量」列の幅
    static let forecastCloudColumn: CGFloat = 64
    /// 予報テーブル「天気」列の最小幅（可変列。天気ラベルが収まる幅）
    static let forecastWeatherColumnMinWidth: CGFloat = 150
    /// 幅の狭い構成での「天気」列の最小幅
    static let forecastWeatherColumnCompactMinWidth: CGFloat = 112
    /// 予報テーブル「天気」列の最大幅（天気ラベル + 夜間の最高/最低気温が収まる幅）
    static let forecastWeatherColumnMaxWidth: CGFloat = 220
    /// 予報テーブル「月」列の最小幅（可変列。月相名が収まる幅）
    static let forecastMoonColumnMinWidth: CGFloat = 150
    /// 予報テーブル「月」列の最大幅（月相名 + 月明かり注記が英語でも収まる幅）
    static let forecastMoonColumnMaxWidth: CGFloat = 240
    /// 幅の狭い構成での「月」列の幅（月相アイコンだけ）
    static let forecastMoonColumnCompact: CGFloat = 28
    /// 予報テーブル「暗夜開始」列の幅
    static let forecastDarkColumn: CGFloat = 120
    /// 予報テーブル「天の川ピーク」列の幅
    static let forecastMilkyWayColumn: CGFloat = 130
    /// 予報テーブルの行の高さ
    static let forecastRowHeight: CGFloat = 40
}

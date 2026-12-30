import SwiftUI

/// iOS 向け View 全体で共有する余白・サイズ・表示閾値。
enum IOSDesignTokens {
    /// タップ領域の最小辺（HIG 44pt）。見た目より広い当たり判定を確保する。
    static let minimumTapTarget: CGFloat = 44

    /// 各タブのヘッダーに並べる円形ガラスボタン。
    enum Header {
        /// ガラスボタンはスタイル側で余白が付くため、グリフ枠は小さめにして全体を約 44pt の円に収める。
        static let buttonGlyphSize: CGFloat = 28
        /// グリフ枠は固定寸法のため、枠を超えない文字サイズで頭打ちにする。
        static let maximumButtonTypeSize: DynamicTypeSize = .xxxLarge
        /// 暗い空の上に載せる補助テキストの白の濃さ。「コントラストを上げる」では不透明にする。
        static let secondaryTextOpacity: Double = 0.72
    }

    /// 今夜タブのレイアウト。
    enum Today {
        /// 上部に敷く空のグラデーションの最小の高さ。
        /// ヒーローとタイムライン（凡例まで）は白文字なので、下端のフェードが始まる前に
        /// 収まりきる高さが必要。文字サイズで内容が伸びた場合は実測した高さまで広げる。
        static let heroBackgroundHeight: CGFloat = 620
        /// 要約カード 2×2 グリッドの間隔。
        static let gridSpacing: CGFloat = Spacing.sm
        /// 内訳バーを載せるカードの内側余白。
        static let breakdownPadding: CGFloat = 14
        static let loadingHeroHeight: CGFloat = 160
        static let loadingTimelineHeight: CGFloat = 90
        static let loadingGridCardHeight: CGFloat = 110
        /// 観測モードのカプセルの上下余白。
        static let modeCapsuleVerticalPadding: CGFloat = 6
        /// ナビゲーションバーに置く地点名の最大幅。右側のボタンと重ならない範囲に収める。
        static let toolbarLocationMaxWidth: CGFloat = 220
        /// 地点名に割り当てる画面幅の上限の割合。幅の狭い端末で右側のボタンと干渉しないようにする。
        static let toolbarLocationMaxWidthFraction: CGFloat = 0.5
        /// 日付選択シートの日付セルの高さ。
        static let calendarCellHeight: CGFloat = IOSDesignTokens.minimumTapTarget
    }

    /// 星空タブの地平線オーバーレイと操作パネル。
    enum StarMap {
        static let horizonOverlayStyle = StarMapCanvasView.HorizonOverlayStyle(
            groundFillColor: Color(red: 0.31, green: 0.33, blue: 0.37),
            groundFillOpacity: 0.54,
            horizonStrokeColor: .white.opacity(0.18),
            terrainFillColor: Color(red: 0.27, green: 0.29, blue: 0.33),
            terrainFillOpacity: 0.62,
            terrainStrokeColor: .white.opacity(0.14)
        )
        /// 下部コントロールパネルの上下余白。星空を隠さないよう最小限にする。
        static let panelVerticalPadding: CGFloat = Spacing.xs
        /// 下部コントロールパネルの角丸。浮遊パネルなのでコンテナ半径に合わせる。
        static let panelCornerRadius: CGFloat = Layout.containerCornerRadius
        /// 星空に重ねる上下のパネルの文字サイズ上限。
        /// パネルは星図の上に浮かぶため、これ以上大きくすると星空の大半を覆ってしまう。
        static let maximumOverlayTypeSize: DynamicTypeSize = .accessibility1
        /// ステータスのアイコンと文字の間隔。
        static let statusIconSpacing: CGFloat = Spacing.xxs
        /// 「現在」ボタンのガラスカプセルの高さ。
        static let nowButtonHeight: CGFloat = 28
        static let minimumTapTarget: CGFloat = IOSDesignTokens.minimumTapTarget
        /// Slider のつまみ半径ぶんの内側余白。ヒートバーのトラック端を Slider に揃える。
        static let heatBarTrackInset: CGFloat = 14
        /// popover 内の graphical DatePicker に与える固定枠（月表示 1 か月分が収まる大きさ）。
        static let datePickerPopoverWidth: CGFloat = 320
        static let datePickerPopoverHeight: CGFloat = 340
        /// 固定枠の popover に graphical DatePicker が収まる文字サイズの上限。
        static let datePickerMaximumTypeSize: DynamicTypeSize = .xxLarge
        /// ヒートバーと Slider の間隔。ひと続きの時間軸に見せるため詰める。
        static let timelineSpacing: CGFloat = Spacing.xxs
    }

    /// 予報タブの一覧レイアウト。
    enum Forecast {
        static let rowSpacing: CGFloat = Spacing.xs
        /// 読み込み中に並べる仮の行数。
        static let loadingRowCount = 5
        /// 狙い目カードと一覧の間隔。行間より広くして別セクションだと伝える。
        static let calloutSpacing: CGFloat = Spacing.sm
        /// 狙い目カードのアクセント地色・枠線。
        static let calloutTintOpacity: Double = 0.12
        static let calloutStrokeOpacity: Double = 0.28
        static let calloutStrokeWidth: CGFloat = 1
        /// 候補が 1 夜だけの一覧では「いちばんの夜」に意味がないため、この夜数未満では出さない。
        static let calloutMinimumNightCount = 2
        /// 行やカードを押している間の縮み具合と薄さ、戻るまでの時間。
        static let pressedScale: CGFloat = 0.985
        static let pressedOpacity: Double = 0.82
        static let pressAnimationDuration: TimeInterval = 0.2
    }

    /// 場所タブの検索・地図レイアウト。
    enum Location {
        static let estimatedSearchResultRowHeight: CGFloat = 52
        /// 検索し直している間、前回の候補を薄く残すときの濃さ。
        static let staleResultsOpacity: Double = 0.75
        static let searchResultLineSpacing: CGFloat = 2
        static let searchResultIconWidth: CGFloat = 18
        static let favoriteRowLineSpacing: CGFloat = 2
        static let defaultMapHeight: CGFloat = 220
        static let compactMapHeight: CGFloat = 160
        static let estimatedFavoriteRowHeight: CGFloat = 52
        /// これを超える件数のお気に入りは、一覧の内側でスクロールさせる。
        /// 件数が増えるたびに画面全体が伸びるのを防ぐ。
        static let favoritesMaxRowsWithoutScrolling = 4
        /// 内側でスクロールさせるときに見せる行数。次の行を半分のぞかせ、続きがあることを伝える。
        static let favoritesVisibleRowsWhenScrolling: CGFloat = 4.5
    }

    /// コンパスキャリブレーション画面のコンパスローズ。
    enum Compass {
        static let roseDiameter: CGFloat = 200
        static let roseStrokeWidth: CGFloat = 1.5
        static let roseTrackOpacity: Double = 0.25
        /// 方位ラベルをリングの内側に置くための、中心からの距離。
        static let cardinalLabelOffset: CGFloat = 88
        static let needleSize: CGFloat = 48
        static let roseVerticalPadding: CGFloat = 20
        /// 補正完了のチェックマークを出しておく時間。
        static let confirmationDuration: Duration = .seconds(1.5)
        /// 磁気精度（度）の良否の境界。
        static let goodAccuracyThreshold: Double = 5
        static let fairAccuracyThreshold: Double = 15
    }

    /// 夜カードの行レイアウト。
    enum NightRow {
        static let cardMinHeight: CGFloat = 54
        static let cardHorizontalPadding: CGFloat = Spacing.sm
        static let cardVerticalPadding: CGFloat = Spacing.xs
        static let contentSpacing: CGFloat = Spacing.xxs
        /// 同じ列の中で行を詰めるときの極小間隔。
        static let tightLineSpacing: CGFloat = Spacing.xs / 4
        static let selectionBorderWidth: CGFloat = 2
        /// 選択中の行に敷くアクセント地色。
        static let selectionTintOpacity: Double = 0.08
        static let metadataIconSpacing: CGFloat = 4
        static let metadataMinimumScaleFactor: CGFloat = 0.78
        /// 星空指数を示す角丸スクエア（StarGazingIndex.starCount の最大値と同数）。
        static let tierSquareCount = 5
        static let tierSquareSize: CGFloat = 10
        static let tierSquareSpacing: CGFloat = 2
        static let tierSquareCornerRadius: CGFloat = 2
        /// 固定幅の列。日付・雲量・右端（薄明開始＋天気）。
        static let dateColumnWidth: CGFloat = 64
        static let cloudColumnWidth: CGFloat = 48
        static let trailingColumnWidth: CGFloat = 92
        /// この文字サイズ以上では 4 列を 2 段組みに切り替える。
        static let stackedLayoutMinimumTypeSize: DynamicTypeSize = .xxxLarge
        /// 選択中の行だけに開く時間別雲量ストリップ。
        static let hourlyStripHeight: CGFloat = 10
        static let hourlyStripCornerRadius: CGFloat = 3
        /// 1 時間ごとのマスの間隔。
        static let hourlyStripCellSpacing: CGFloat = 1
        /// 帯の凡例に添える色見本の一辺。
        static let legendSwatchSize: CGFloat = 8
        /// 「詳細を見る」のカプセルの上下に広げる当たり判定の量（見た目の高さは増やさない）。
        static let detailButtonHitSlop: CGFloat = Spacing.xs
        /// 雲がある時間帯の帯の最小の濃さ。薄い雲でもトラックと見分けられるようにする。
        static let hourlyStripMinimumOpacity: Double = 0.25
    }
}

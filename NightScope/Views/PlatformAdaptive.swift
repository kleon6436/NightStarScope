import SwiftUI

// MARK: - Platform Colors

extension Color {
    #if os(macOS)
    /// ウィンドウ全体の背景色（macOS: windowBackgroundColor / iOS: systemBackground）。
    static var platformWindowBackground: Color { Color(nsColor: .windowBackgroundColor) }
    /// カードなど一段上のサーフェス色（macOS: controlBackgroundColor / iOS: secondarySystemBackground）。
    static var platformSecondaryBackground: Color { Color(nsColor: .controlBackgroundColor) }

    /// ライト / ダークで値を切り替える色。
    static func adaptive(light: Color, dark: Color) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? NSColor(dark) : NSColor(light)
        })
    }
    #else
    /// ウィンドウ全体の背景色（macOS: windowBackgroundColor / iOS: systemBackground）。
    static var platformWindowBackground: Color { Color(uiColor: .systemBackground) }
    /// カードなど一段上のサーフェス色（macOS: controlBackgroundColor / iOS: secondarySystemBackground）。
    static var platformSecondaryBackground: Color { Color(uiColor: .secondarySystemBackground) }

    /// ライト / ダークで値を切り替える色。
    static func adaptive(light: Color, dark: Color) -> Color {
        Color(uiColor: UIColor { traits in
            traits.userInterfaceStyle == .dark ? UIColor(dark) : UIColor(light)
        })
    }
    #endif

    /// 月・星のアイコンに使う黄色。素の `.yellow` は白いカードの上でほとんど見えないため、ライトでは濃い琥珀にする。
    static let celestialAccent = Color.adaptive(light: Color(red: 0.72, green: 0.48, blue: 0.0), dark: .yellow)
}

// MARK: - Platform View Modifiers

extension View {
    /// iOS ではナビゲーションタイトルをインライン表示にする。macOS では何もしない。
    func inlineNavigationTitleDisplay() -> some View {
        #if os(iOS)
        navigationBarTitleDisplayMode(.inline)
        #else
        self
        #endif
    }

    /// macOS ではホバー時のヘルプ表示を付ける。iOS では何もしない。
    @ViewBuilder
    func panelTooltip(_ text: String?) -> some View {
        #if os(macOS)
        if let text, !text.isEmpty {
            self.help(text)
        } else {
            self
        }
        #else
        self
        #endif
    }

    /// 行の詳細を、macOS はクリックまたはキーボードで開くポップオーバー、iOS はタップで開くシートで見せる。
    /// ホバーだけで出すとキーボードや VoiceOver から開けず、最下行ではカードの外へはみ出すため。
    /// - Note: ホバー中の背景は呼び出し側で `isHovered` を見て付ける。
    func detailPopoverOrTapSheet<Popover: View, Sheet: View>(
        isHovered: Binding<Bool>,
        @ViewBuilder popover: @escaping () -> Popover,
        @ViewBuilder sheet: @escaping () -> Sheet
    ) -> some View {
        modifier(DetailPopoverOrTapSheetModifier(isHovered: isHovered, popover: popover, sheet: sheet))
    }
}

private struct DetailPopoverOrTapSheetModifier<Popover: View, Sheet: View>: ViewModifier {
    @Binding var isHovered: Bool
    let popover: () -> Popover
    let sheet: () -> Sheet
    @State private var isDetailPresented = false

    func body(content: Content) -> some View {
        #if os(macOS)
        content
            .onHover { isHovered = $0 }
            .onTapGesture { isDetailPresented = true }
            .focusable()
            .onKeyPress(.space) {
                isDetailPresented = true
                return .handled
            }
            .onKeyPress(.return) {
                isDetailPresented = true
                return .handled
            }
            .accessibilityAction { isDetailPresented = true }
            .popover(isPresented: $isDetailPresented, arrowEdge: .trailing, content: popover)
        #else
        content
            .onTapGesture { isDetailPresented = true }
            .accessibilityAction { isDetailPresented = true }
            .sheet(isPresented: $isDetailPresented, content: sheet)
        #endif
    }
}

// MARK: - Scroll Wheel Zoom

extension View {
    /// macOS ではポインタがビュー上にある間のスクロールホイール量を `onScroll` に渡す。iOS では何もしない。
    func scrollWheelZoom(
        isEnabled: Bool,
        onScroll: @escaping (_ deltaY: Double, _ preciseScrolling: Bool) -> Void
    ) -> some View {
        #if os(macOS)
        modifier(MacScrollWheelZoomModifier(isEnabled: isEnabled, onScroll: onScroll))
        #else
        self
        #endif
    }
}

import SwiftUI

/// 各タブ上部で使う共通ヘッダー。
struct iOSTabHeaderView<Subtitle: View, Trailing: View>: View {
    let title: String
    let titleColor: Color
    let subtitleColor: Color
    let titleLineLimit: Int
    let titleMinimumScaleFactor: CGFloat
    let horizontalPadding: CGFloat
    let verticalPadding: CGFloat
    let bottomPadding: CGFloat
    let subtitleSpacing: CGFloat
    @ViewBuilder let subtitle: () -> Subtitle
    @ViewBuilder let trailing: () -> Trailing

    init(
        title: String,
        titleColor: Color = .primary,
        subtitleColor: Color = .secondary,
        titleLineLimit: Int = 2,
        titleMinimumScaleFactor: CGFloat = 1,
        horizontalPadding: CGFloat = Spacing.sm,
        verticalPadding: CGFloat = Spacing.sm,
        bottomPadding: CGFloat = Spacing.xs,
        subtitleSpacing: CGFloat = Spacing.xs,
        @ViewBuilder subtitle: @escaping () -> Subtitle,
        @ViewBuilder trailing: @escaping () -> Trailing
    ) {
        self.title = title
        self.titleColor = titleColor
        self.subtitleColor = subtitleColor
        self.titleLineLimit = titleLineLimit
        self.titleMinimumScaleFactor = titleMinimumScaleFactor
        self.horizontalPadding = horizontalPadding
        self.verticalPadding = verticalPadding
        self.bottomPadding = bottomPadding
        self.subtitleSpacing = subtitleSpacing
        self.subtitle = subtitle
        self.trailing = trailing
    }

    var body: some View {
        HStack(alignment: .top, spacing: Spacing.sm) {
            VStack(alignment: .leading, spacing: subtitleSpacing) {
                Text(title)
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(titleColor)
                    .lineLimit(titleLineLimit)
                    .minimumScaleFactor(titleMinimumScaleFactor)
                    .allowsTightening(true)

                subtitle()
                    .foregroundStyle(subtitleColor)
            }
            .layoutPriority(1)

            Spacer(minLength: 0)

            trailing()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, horizontalPadding)
        .padding(.top, verticalPadding)
        .padding(.bottom, bottomPadding)
    }
}

/// パネルの背景と境界線を共通化する ViewModifier。
/// 通常はコンテンツ層の不透明サーフェス（`cardSurface`）を使い、
/// `isGlass` が true のときだけ機能層として Liquid Glass を適用する。
private struct iOSMaterialPanelModifier: ViewModifier {
    let isGlass: Bool
    let cornerRadius: CGFloat
    let style: RoundedCornerStyle
    let showsBorder: Bool
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    @ViewBuilder
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: style)
        if isGlass {
            content
                .glassEffect(in: shape)
                .overlay {
                    if showsBorder {
                        shape.strokeBorder(.quaternary, lineWidth: 1)
                    }
                }
        } else {
            content
                .cardSurface(cornerRadius: cornerRadius)
                .overlay {
                    if showsBorder {
                        shape.strokeBorder(opaqueBorderStyle, lineWidth: 1)
                    }
                }
        }
    }

    /// 不透明サーフェスの枠。「コントラストを上げる」が有効なら、面の境目が分かるよう濃くする
    /// （`inlineBannerSurface` と同じ扱い）。
    private var opaqueBorderStyle: AnyShapeStyle {
        colorSchemeContrast == .increased
            ? AnyShapeStyle(Color.primary.opacity(Self.increasedContrastBorderOpacity))
            : AnyShapeStyle(.quaternary)
    }

    private static let increasedContrastBorderOpacity: Double = 0.6
}

extension View {
    /// ヘッダーの円形ガラスボタンに載せるグリフ。全タブで同じ寸法の枠に収める。
    func iOSHeaderButtonGlyph() -> some View {
        font(.headline)
            .frame(
                width: IOSDesignTokens.Header.buttonGlyphSize,
                height: IOSDesignTokens.Header.buttonGlyphSize
            )
    }

    /// ヘッダーの円形ガラスボタンの見た目。全タブで同じ大きさ（約 44pt の円）に揃える。
    func iOSHeaderGlassButtonStyle() -> some View {
        buttonStyle(.glass)
            .buttonBorderShape(.circle)
            .dynamicTypeSize(...IOSDesignTokens.Header.maximumButtonTypeSize)
    }

    /// パネルの見た目を簡単に適用する。既定は不透明サーフェス。
    func iOSMaterialPanel(
        isGlass: Bool = false,
        cornerRadius: CGFloat = Layout.smallCornerRadius,
        style: RoundedCornerStyle = .continuous,
        showsBorder: Bool = true
    ) -> some View {
        modifier(
            iOSMaterialPanelModifier(
                isGlass: isGlass,
                cornerRadius: cornerRadius,
                style: style,
                showsBorder: showsBorder
            )
        )
    }
}

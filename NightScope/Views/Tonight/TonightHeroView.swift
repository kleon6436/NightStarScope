import SwiftUI

/// 今夜タブの主役。星空指数と一言の結論を、空のグラデーションの上に大きく置く。
/// - Note: 背景が常に暗い空のため、文字色はテーマに依存せず白系で固定する。
struct TonightHeroView: View {
    let index: StarGazingIndex?
    let verdict: NightVerdictPresentation
    let isCalculating: Bool

    /// 88pt は固定値だが、Dynamic Type には追従させる。
    @ScaledMetric(relativeTo: .largeTitle) private var scoreFontSize: CGFloat = Metrics.scoreFontSize
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    /// 補足の文字は少し沈めるが、「コントラストを上げる」が有効なら不透明の白にする。
    private var secondaryTextColor: Color {
        colorSchemeContrast == .increased ? Metrics.primaryTextColor : Metrics.secondaryTextColor
    }

    /// アクセシビリティ文字サイズでは、点数と評価チップを横に並べると評価が省略されるため縦に積む。
    private var isAccessibilitySize: Bool { dynamicTypeSize.isAccessibilitySize }

    /// 大きな文字では 2 行に収まらない文言があるため、行数の上限を広げる。
    private var textLineLimit: Int { isAccessibilitySize ? Metrics.accessibilityTextLineLimit : 2 }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            scoreRow

            Text(verdict.headline)
                .font(.title.weight(.bold))
                .foregroundStyle(Metrics.primaryTextColor)
                .lineLimit(textLineLimit)
                .minimumScaleFactor(0.8)

            Text(verdict.reason)
                .font(.subheadline)
                .foregroundStyle(secondaryTextColor)
                .lineLimit(textLineLimit)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // 背景は常に暗い空なので、評価チップの Tier 色などもダーク用の値で解決させる。
        .environment(\.colorScheme, .dark)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabel)
    }

    // MARK: - Score Row

    @ViewBuilder
    private var scoreRow: some View {
        if isAccessibilitySize {
            VStack(alignment: .leading, spacing: Spacing.xs) {
                HStack(alignment: .firstTextBaseline, spacing: Spacing.xs) {
                    scoreText
                    maxScoreText
                }
                scoreStatus
            }
        } else {
            // 評価チップは点数のすぐ隣に置く。右端へ離すと、広い画面で何の評価か分かりにくい。
            HStack(alignment: .firstTextBaseline, spacing: Spacing.xs) {
                scoreText
                maxScoreText
                scoreStatus
                    .padding(.leading, Spacing.xxs)
                Spacer(minLength: 0)
            }
        }
    }

    private var scoreText: some View {
        Text(scoreValueText)
            .font(.system(size: scoreFontSize, weight: .thin, design: .default))
            .monospacedDigit()
            .minimumScaleFactor(0.6)
            .lineLimit(1)
            .foregroundStyle(Metrics.primaryTextColor)
    }

    private var maxScoreText: some View {
        Text("/ 100")
            .font(.title3)
            .foregroundStyle(secondaryTextColor)
    }

    @ViewBuilder
    private var scoreStatus: some View {
        if let index {
            tierChip(for: index)
        } else if isCalculating {
            ProgressView()
                .controlSize(.small)
                .tint(Metrics.primaryTextColor)
        }
    }

    private var scoreValueText: String {
        guard let index else { return Placeholder.dash }
        return "\(index.score)"
    }

    private func tierChip(for index: StarGazingIndex) -> some View {
        let color = index.tier.color
        return Text(index.label)
            .font(.footnote.weight(.semibold))
            .foregroundStyle(color)
            .lineLimit(1)
            .padding(.horizontal, Spacing.xs)
            .padding(.vertical, Spacing.xxs)
            .background(color.opacity(Metrics.chipBackgroundOpacity), in: Capsule())
            .overlay {
                Capsule().strokeBorder(
                    color.opacity(Metrics.chipStrokeOpacity),
                    lineWidth: Metrics.chipStrokeWidth
                )
            }
    }

    // MARK: - Accessibility

    private var accessibilityLabel: String {
        // 画面に出ている理由（天気・月）も読み上げる。句点は言語ごとの区切りを使う。
        let separator = L10n.tr("reason.separator")
        guard let index else {
            return verdict.headline + separator + verdict.reason
        }
        return L10n.format(
            "星空指数 %d点、%@。%@",
            index.score,
            index.label,
            verdict.headline
        ) + separator + verdict.reason
    }

    private enum Metrics {
        static let scoreFontSize: CGFloat = 88
        static let primaryTextColor = Color.white
        static let secondaryTextColor = Color.white.opacity(0.72)
        static let chipBackgroundOpacity: Double = 0.18
        static let chipStrokeOpacity: Double = 0.35
        static let chipStrokeWidth: CGFloat = 1
        static let accessibilityTextLineLimit = 4
    }
}

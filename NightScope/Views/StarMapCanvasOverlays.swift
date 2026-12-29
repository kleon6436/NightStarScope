import SwiftUI

extension StarMapCanvasView {
    /// ピンチ操作中の視野角を一時表示する。
    struct PinchFOVOverlayView: View {
        let displayFov: Double

        var body: some View {
            VStack {
                Spacer()
                Text(L10n.format("視野 %.0f°", displayFov))
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.85))
                    .padding(.horizontal, Spacing.xs)
                    .padding(.vertical, Spacing.xxs)
                    .background(.ultraThinMaterial)
                    .clipShape(Capsule())
                    .padding(.bottom, Spacing.md)
            }
        }
    }

    /// 方角ラベルを画面下端に並べる。
    struct CardinalOverlayView: View {
        let placements: [CardinalOverlayPlacement]
        let overlayY: Double

        var body: some View {
            ZStack {
                ForEach(placements) { placement in
                    Text(placement.label)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, StarMapLayout.cardinalLabelHorizontalPadding)
                        .padding(.vertical, StarMapLayout.cardinalLabelVerticalPadding)
                        .background(.ultraThinMaterial)
                        .clipShape(Capsule())
                        .position(x: placement.x, y: overlayY)
                        .allowsHitTesting(false)
                }
            }
            .accessibilityHidden(true)
        }
    }

    /// ジャイロモード中の向きと仰角を示す。
    struct GyroModeIndicatorView: View {
        let azimuth: Double
        let altitude: Double

        var body: some View {
            VStack {
                HStack {
                    Spacer()
                    Text(L10n.format("方位 %.0f° 仰角 %.0f°", azimuth, altitude))
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.85))
                        .padding(.horizontal, Spacing.xs)
                        .padding(.vertical, Spacing.xxs)
                        .background(.ultraThinMaterial)
                        .clipShape(Capsule())
                        .padding(.trailing, Spacing.sm)
                        .padding(.top, Spacing.sm)
                }
                Spacer()
            }
        }
    }
}

// MARK: - Selection Info

/// 選択中の天体の名前・種別・位置を示す。背景は持たず、iOS のガラスパネルや macOS のポップオーバーに載せて使う。
struct StarMapSelectionInfoView: View {
    let object: StarMapSelectedObject
    /// 閉じるボタンの動作。nil ならボタンを出さない（ポップオーバーなど、外側で閉じられる場合）。
    var onClose: (() -> Void)? = nil

    var body: some View {
        HStack(alignment: .center, spacing: Spacing.xs) {
            Image(systemName: object.symbolName)
                .font(.title3)
                .foregroundStyle(.secondary)
                .frame(width: Self.iconWidth)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: Spacing.xxs / 2) {
                Text(object.name)
                    .font(.headline)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                Text(positionText)
                    .font(.subheadline.monospacedDigit())
                    .lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(object.accessibilityDescription)

            if let onClose {
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.footnote.weight(.semibold))
                        .frame(minWidth: Self.closeButtonSize, minHeight: Self.closeButtonSize)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .accessibilityLabel(L10n.tr("選択を解除"))
            }
        }
    }

    /// 種別・等級・補足を 1 行にまとめる（例: "恒星 · 等級 0.0"）。
    private var subtitle: String {
        var parts = [object.kindName]
        if let magnitudeText = object.magnitudeText {
            parts.append(L10n.tr("等級") + " " + magnitudeText)
        }
        if let detail = object.detail {
            parts.append(detail)
        }
        return parts.joined(separator: " · ")
    }

    private var positionText: String {
        L10n.tr("仰角") + " " + object.altitudeText + " · " + object.azimuthText
    }

    private static let iconWidth: CGFloat = 28
    /// iOS のタップ領域の最小寸法。
    private static let closeButtonSize: CGFloat = 44
}

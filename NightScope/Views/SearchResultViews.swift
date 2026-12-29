import SwiftUI
import MapKit
import CoreLocation
import Foundation

struct DetailErrorOverlay: View {
    let weatherErrorMessage: String?
    let hasLightPollutionError: Bool
    let retryWeatherAction: () -> Void
    let retryLightPollutionAction: () -> Void

    var body: some View {
        VStack(spacing: Spacing.xs) {
            if hasLightPollutionError {
                DetailErrorBanner(
                    message: L10n.tr("光害データの取得に失敗しました"),
                    retryAction: retryLightPollutionAction
                )
            }
            if let weatherErrorMessage {
                DetailErrorBanner(
                    message: weatherErrorMessage,
                    retryAction: retryWeatherAction
                )
            }
        }
        .padding(.horizontal, Spacing.sm)
        .padding(.bottom, Spacing.sm)
    }

    /// 「概要: 詳細」形式のエラー文から概要だけを取り出す。区切りが無ければ全文を返す。
    /// アクセシビリティ文字サイズでは、OS が返す詳細（英語の内部エラー名など）まで出すと
    /// 帯が画面の 4 分の 1 を覆ううえ文の途中で切れるため、帯には概要だけを出す。
    static func conciseMessage(_ message: String) -> String {
        guard let separator = message.range(of: ": ") else { return message }
        let summary = message[..<separator.lowerBound]
        return summary.isEmpty ? message : String(summary)
    }
}

private struct DetailErrorBanner: View {
    let message: String
    let retryAction: () -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                // 横並びでは本文も「再試行」も 1〜2 文字ずつに折れるため、ボタンを本文の下へ回す。
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    HStack(alignment: .firstTextBaseline, spacing: Spacing.xs) {
                        warningIcon
                        messageText
                    }
                    retryButton
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
            } else {
                HStack(spacing: Spacing.xs) {
                    warningIcon
                    messageText
                    Spacer(minLength: 0)
                    retryButton
                }
            }
        }
        .padding(.horizontal, Spacing.sm)
        .padding(.vertical, Spacing.xs)
        .glassEffect(in: RoundedRectangle(cornerRadius: Layout.smallCornerRadius, style: .continuous))
        .shadow(radius: Metrics.shadowRadius)
        // 一時的に重なる帯なので、最大の文字サイズでは画面を覆いすぎないよう拡大を抑える。
        .dynamicTypeSize(...Metrics.maximumTypeSize)
        // 「再試行」まで「エラー: …」と読まれないよう、ラベルは本文だけに付ける。
        .accessibilityElement(children: .contain)
    }

    private enum Metrics {
        static let shadowRadius: CGFloat = 4
        static let maximumTypeSize: DynamicTypeSize = .accessibility1
        /// 既定の文字サイズで、天気の取得失敗の文言が省略されずに収まる行数。
        static let messageLineLimit = 4
        /// アクセシビリティ文字サイズでは概要だけを出すので 2 行で足りる（全文は VoiceOver で読める）。
        static let accessibilityMessageLineLimit = 2
    }

    private var warningIcon: some View {
        Image(systemName: AppIcons.Status.warning)
            .foregroundStyle(.orange)
            .accessibilityHidden(true)
    }

    private var messageText: some View {
        Text(dynamicTypeSize.isAccessibilitySize ? DetailErrorOverlay.conciseMessage(message) : message)
            // 本文より一段小さくして、文の途中で切れずに帯へ収める。
            .font(.footnote)
            .lineLimit(
                dynamicTypeSize.isAccessibilitySize
                    ? Metrics.accessibilityMessageLineLimit
                    : Metrics.messageLineLimit
            )
            // 下端のインセットでは縦幅が詰められて 1 行に省略されるため、必要な行数ぶんの高さを確保する。
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityLabel(L10n.format("エラー: %@", message))
    }

    private var retryButton: some View {
        Button("再試行", action: retryAction)
            .buttonStyle(.glass)
            .controlSize(.small)
            .fixedSize()
    }
}

struct LocationSearchResultContent: View {
    let item: MKMapItem
    let iconSystemName: String
    let titleFont: Font
    let subtitleFont: Font
    let lineSpacing: CGFloat
    let titleFallback: String
    let iconWidth: CGFloat?

    init(
        item: MKMapItem,
        iconSystemName: String = "mappin.circle.fill",
        titleFont: Font = .body,
        subtitleFont: Font = .body,
        lineSpacing: CGFloat = 0,
        titleFallback: String = L10n.tr("不明"),
        iconWidth: CGFloat? = nil
    ) {
        self.item = item
        self.iconSystemName = iconSystemName
        self.titleFont = titleFont
        self.subtitleFont = subtitleFont
        self.lineSpacing = lineSpacing
        self.titleFallback = titleFallback
        self.iconWidth = iconWidth
    }

    var body: some View {
        HStack(alignment: .top, spacing: Spacing.sm) {
            Image(systemName: iconSystemName)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .frame(width: iconWidth)

            VStack(alignment: .leading, spacing: lineSpacing) {
                Text(item.name ?? titleFallback)
                    .font(titleFont)
                    .foregroundStyle(.primary)

                if let address = item.address,
                   let subtitle = address.shortAddress ?? address.fullAddress.nilIfEmpty {
                    Text(subtitle)
                        .font(subtitleFont)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct SelectedLocationSummaryContent: View {
    let locationName: String
    let coordinate: CLLocationCoordinate2D
    let titleFont: Font
    let coordinateFont: Font
    let showsAccentIcon: Bool

    init(
        locationName: String,
        coordinate: CLLocationCoordinate2D,
        titleFont: Font = .headline,
        coordinateFont: Font = .body,
        showsAccentIcon: Bool = true
    ) {
        self.locationName = locationName
        self.coordinate = coordinate
        self.titleFont = titleFont
        self.coordinateFont = coordinateFont
        self.showsAccentIcon = showsAccentIcon
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            HStack(spacing: Spacing.xs) {
                if showsAccentIcon {
                    Image(systemName: AppIcons.Navigation.locationPinPlain)
                        .foregroundStyle(Color.accentColor)
                        .font(.body)
                        .accessibilityHidden(true)
                }

                Text(locationName)
                    .font(titleFont)
            }

            Text(verbatim: DisplayFormat.coordinate(latitude: coordinate.latitude, longitude: coordinate.longitude))
                .font(coordinateFont)
                .foregroundStyle(.secondary)
                .accessibilityLabel(
                    L10n.format("緯度%.4f度、経度%.4f度", coordinate.latitude, coordinate.longitude)
                )
        }
    }
}


import SwiftUI
import MapKit
import CoreLocation
import Foundation

struct DetailErrorOverlay: View {
    let weatherErrorMessage: String?
    let hasLightPollutionError: Bool
    let retryWeatherAction: () -> Void
    let retryLightPollutionAction: () -> Void
    /// 利用者が閉じた天気エラーの文言。同じ文言の間は帯を出さず、内容が変わるか解消したら戻す。
    @State private var dismissedWeatherMessage: String?
    @State private var isLightPollutionErrorDismissed = false

    private var visibleWeatherErrorMessage: String? {
        weatherErrorMessage == dismissedWeatherMessage ? nil : weatherErrorMessage
    }

    private var showsLightPollutionError: Bool {
        hasLightPollutionError && !isLightPollutionErrorDismissed
    }

    var body: some View {
        Group {
            // 出す帯が無いときは余白も置かず、下端のインセットを内容に返す。
            if showsLightPollutionError || visibleWeatherErrorMessage != nil {
                VStack(spacing: Spacing.xs) {
                    if showsLightPollutionError {
                        DetailErrorBanner(
                            message: L10n.tr("光害データの取得に失敗しました"),
                            retryAction: retryLightPollutionAction,
                            dismissAction: { isLightPollutionErrorDismissed = true }
                        )
                    }
                    if let message = visibleWeatherErrorMessage {
                        DetailErrorBanner(
                            message: message,
                            retryAction: retryWeatherAction,
                            dismissAction: { dismissedWeatherMessage = message }
                        )
                    }
                }
                .padding(.horizontal, Spacing.sm)
                .padding(.bottom, Spacing.sm)
            }
        }
        // エラーが解消したら「閉じた」記録を消し、次に起きたエラーをまた知らせる。
        .onChange(of: weatherErrorMessage) { _, newMessage in
            if newMessage == nil {
                dismissedWeatherMessage = nil
            }
        }
        .onChange(of: hasLightPollutionError) { _, hasError in
            if !hasError {
                isLightPollutionErrorDismissed = false
            }
        }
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
    let dismissAction: () -> Void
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
                    HStack(spacing: Spacing.xs) {
                        Spacer(minLength: 0)
                        retryButton
                        dismissButton
                    }
                }
            } else {
                HStack(spacing: Spacing.xs) {
                    warningIcon
                    messageText
                    Spacer(minLength: 0)
                    retryButton
                    dismissButton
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
        /// 閉じるボタンのタップ領域（iOS は 44pt、macOS は標準のコントロール寸法に任せる）。
        #if os(iOS)
        static let dismissTapSize: CGFloat? = 44
        #else
        static let dismissTapSize: CGFloat? = nil
        #endif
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

    /// 帯は内容に重なり続けるため、読んだあとは閉じられるようにする。
    private var dismissButton: some View {
        Button(action: dismissAction) {
            Image(systemName: "xmark")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
                .frame(minWidth: Metrics.dismissTapSize, minHeight: Metrics.dismissTapSize)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // 当たり判定を広げたぶんで帯が太らないよう、広げた量を相殺する。
        .padding(Metrics.dismissTapSize == nil ? 0 : -Spacing.xs)
        .accessibilityLabel(L10n.tr("閉じる"))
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
    let lineSpacing: CGFloat

    init(
        locationName: String,
        coordinate: CLLocationCoordinate2D,
        titleFont: Font = .headline,
        coordinateFont: Font = .body,
        showsAccentIcon: Bool = true,
        lineSpacing: CGFloat = Spacing.xs
    ) {
        self.locationName = locationName
        self.coordinate = coordinate
        self.titleFont = titleFont
        self.coordinateFont = coordinateFont
        self.showsAccentIcon = showsAccentIcon
        self.lineSpacing = lineSpacing
    }

    var body: some View {
        VStack(alignment: .leading, spacing: lineSpacing) {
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


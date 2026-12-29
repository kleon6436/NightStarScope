import SwiftUI

// MARK: - StarInfoMacView

/// クリックした天体の情報を表示する macOS 用 popover ビュー
struct StarInfoMacView: View {
    let starPosition: StarPosition

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            // 名前・見出し
            HStack(alignment: .firstTextBaseline) {
                Image(systemName: "star.fill")
                    .foregroundStyle(.yellow)
                Text(displayName)
                    .font(.headline)
            }

            Divider()

            // 見出し列の幅は言語で変わるため固定せず、Grid に最も長い見出しへ合わせさせる。
            Grid(alignment: .leading, horizontalSpacing: Spacing.sm, verticalSpacing: Spacing.xs) {
                infoRow(
                    icon: "sparkles",
                    label: L10n.tr("等級"),
                    value: L10n.number(starPosition.star.magnitude, fractionDigits: 1)
                )
                infoRow(
                    icon: "arrow.up.circle",
                    label: L10n.tr("仰角"),
                    value: DisplayFormat.degrees(starPosition.altitude)
                )
                infoRow(icon: "arrow.clockwise.circle", label: L10n.tr("方位"), value: azimuthText)
            }

            // 地平線上/下
            HStack(spacing: Spacing.xxs) {
                Image(systemName: starPosition.altitude > 0 ? "checkmark.circle.fill" : "xmark.circle.fill")
                    .foregroundStyle(starPosition.altitude > 0 ? .green : .secondary)
                Text(starPosition.altitude > 0 ? L10n.tr("地平線の上") : L10n.tr("地平線の下"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Divider()

            // 赤経・赤緯 (J2000.0)
            Text(L10n.format("赤経 %.2f°  赤緯 %.2f°", starPosition.star.ra, starPosition.star.dec))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding()
        .frame(minWidth: Self.minimumWidth, alignment: .leading)
        .fixedSize()
    }

    private var displayName: String {
        starPosition.star.name.isEmpty
            ? L10n.format("%.1f 等星", starPosition.star.magnitude)
            : starPosition.star.localizedName
    }

    private var azimuthText: String {
        let az = starPosition.azimuth
        return StarMapPresentation.azimuthName(for: az) + " " + DisplayFormat.degrees(az)
    }

    /// 各項目を行単位で揃え、値を読み取りやすくする。
    private func infoRow(icon: String, label: String, value: String) -> some View {
        GridRow {
            Label(label, systemImage: icon)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.subheadline.monospacedDigit())
        }
    }

    /// ポップオーバーの最小幅。内容が長い言語ではこれより広がる。
    private static let minimumWidth: CGFloat = 240
}

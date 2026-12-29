import SwiftUI
import CoreLocation

/// 複数地点ダッシュボードで表示対象を選び直すシート。
struct DashboardLocationPickerSheet: View {
    let viewModel: DashboardViewModel
    @Binding var isPresented: Bool

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            header
            content
            footer
        }
        .padding(Spacing.md)
        .frame(minWidth: Self.minimumWidth, minHeight: Self.minimumHeight)
    }

    private static let minimumWidth: CGFloat = 520
    private static let minimumHeight: CGFloat = 420
    private static let listMinimumHeight: CGFloat = 300

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.sm) {
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(L10n.tr("比較する地点を選択"))
                    .font(.title2.bold())
                Text(L10n.format("%d件まで選択できます", DashboardViewModel.maxSelection))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Text(
                L10n.format(
                    "%d/%d 件を選択中",
                    viewModel.selectedIDs.count,
                    DashboardViewModel.maxSelection
                )
            )
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
        }
    }

    /// 選択はその場で反映されるため、取り消しは置かず「完了」だけを右下に出す。
    private var footer: some View {
        HStack {
            Spacer()
            Button(L10n.tr("完了")) {
                close()
            }
            .keyboardShortcut(.defaultAction)
        }
        // Return に加えて Esc でも閉じられるよう、見えない取り消しボタンを重ねる。
        .background {
            Button(L10n.tr("閉じる")) {
                close()
            }
            .keyboardShortcut(.cancelAction)
            .opacity(0)
            .accessibilityHidden(true)
        }
    }

    @ViewBuilder
    private var content: some View {
        if viewModel.availableFavorites.isEmpty {
            ContentUnavailableView(
                L10n.tr("お気に入り地点がありません"),
                systemImage: "star",
                description: Text(L10n.tr("メインウィンドウのサイドバーから追加してください"))
            )
        } else {
            VStack(alignment: .leading, spacing: Spacing.xs) {
                List {
                    ForEach(viewModel.availableFavorites) { favorite in
                        Toggle(isOn: selectionBinding(for: favorite.id)) {
                            DashboardLocationPickerRow(
                                favorite: favorite,
                                accessibilityHint: !viewModel.selectedIDs.contains(favorite.id) && !viewModel.canSelectMore
                                    ? L10n.tr("選択上限に達しました")
                                    : nil
                            )
                        }
                        .toggleStyle(.checkbox)
                        .disabled(!viewModel.selectedIDs.contains(favorite.id) && !viewModel.canSelectMore)
                    }
                }
                .listStyle(.inset)
                .frame(minHeight: Self.listMinimumHeight)

                if viewModel.selectedIDs.count == DashboardViewModel.maxSelection {
                    Text(L10n.tr("これ以上選択できません"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func close() {
        isPresented = false
        dismiss()
    }

    private func selectionBinding(for id: UUID) -> Binding<Bool> {
        Binding(
            get: { viewModel.selectedIDs.contains(id) },
            set: { newValue in
                let isSelected = viewModel.selectedIDs.contains(id)
                guard newValue != isSelected else { return }
                viewModel.toggleSelection(id)
            }
        )
    }
}

/// お気に入り地点を選択用に整形する行ビュー。
private struct DashboardLocationPickerRow: View {
    let favorite: FavoriteLocation
    let accessibilityHint: String?

    var body: some View {
        Group {
            SelectedLocationSummaryContent(
                locationName: favorite.name,
                coordinate: CLLocationCoordinate2D(latitude: favorite.latitude, longitude: favorite.longitude),
                titleFont: .body,
                coordinateFont: .caption2,
                showsAccentIcon: false
            )
            .padding(.vertical, Spacing.xxs / 2)
        }
        .modifier(DashboardAccessibilityHintModifier(hint: accessibilityHint))
    }
}

private struct DashboardAccessibilityHintModifier: ViewModifier {
    let hint: String?

    func body(content: Content) -> some View {
        if let hint {
            content.accessibilityHint(Text(hint))
        } else {
            content
        }
    }
}

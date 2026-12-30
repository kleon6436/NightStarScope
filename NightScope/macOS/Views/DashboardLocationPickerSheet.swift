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
            Text(L10n.tr("比較する地点を選択"))
                .font(.title2.bold())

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
        // Return に加えて Esc でも閉じられるようにする。
        .onExitCommand(perform: close)
    }

    @ViewBuilder
    private var content: some View {
        if viewModel.availableFavorites.isEmpty {
            ContentUnavailableView(
                L10n.tr("お気に入り地点がありません"),
                systemImage: "star",
                description: Text(L10n.tr("ダッシュボードの検索欄から地点を登録するか、メインウィンドウのサイドバーで追加してください"))
            )
        } else {
            // 上限の案内はヘッダー右の「n/6 件を選択中」にまとめる。上限に達した行は選べなくなり、読み上げでも伝える。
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

import SwiftUI

/// 観測モードを選ぶツールバー用メニュー。選択ロジックはここ 1 か所に保つ。
struct ObservationModeMenu: View {
    @Bindable var observationModePreference: ObservationModePreference

    var body: some View {
        Menu {
            // 選択中の印はメニュー標準のチェックマーク列に出す。
            Picker(L10n.tr("観測モード"), selection: $observationModePreference.mode) {
                ForEach(ObservationMode.allCases) { mode in
                    Label(L10n.tr(mode.titleKey), systemImage: mode.iconSystemName)
                        .help(L10n.tr(mode.descriptionKey))
                        .tag(mode)
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            // どの観測モードが効いているかはアイコンだけでは伝わらないため、名称も出す。
            Label(
                L10n.tr(observationModePreference.mode.shortTitleKey),
                systemImage: observationModePreference.mode.iconSystemName
            )
            .labelStyle(.titleAndIcon)
            .lineLimit(1)
        }
        .menuStyle(.borderlessButton)
        .help(tooltip)
        .accessibilityLabel(L10n.tr("observation.mode.change"))
    }

    private var tooltip: String {
        L10n.format(
            "%@\n%@",
            L10n.tr("observation.mode.change"),
            L10n.tr(observationModePreference.mode.descriptionKey)
        )
    }
}

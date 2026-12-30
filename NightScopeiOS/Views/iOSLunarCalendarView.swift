import SwiftUI

/// 月齢カレンダータブ。月ごとのグリッドと、選んだ夜の詳細を縦に並べる。
struct iOSLunarCalendarView: View {
    let viewModel: LunarCalendarViewModel
    @Binding var selectedTab: AppTab

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.md) {
                    LunarCalendarView(viewModel: viewModel)
                        .contentCard()
                    if let day = viewModel.selectedDay {
                        LunarNightDetailPanel(
                            day: day,
                            timeZone: viewModel.timeZone,
                            isSouthernHemisphere: viewModel.isSouthernHemisphere,
                            onOpenNight: openNight
                        )
                    }
                }
                .padding(.horizontal, Spacing.sm)
                .padding(.bottom, Spacing.sm)
            }
            .navigationTitle(L10n.tr("月齢カレンダー"))
            .navigationSubtitle(L10n.tr("月の満ち欠けと月明かりの少ない夜"))
            // 大タイトルをバーの行に置き、タイトルの上に空のバーぶんの余白が残らないようにする。
            .toolbarTitleDisplayMode(.inlineLarge)
            .scrollEdgeEffectStyle(.soft, for: .top)
            .dynamicTypeSize(...LunarCalendarStyle.maximumTypeSize)
        }
    }

    private func openNight(_ night: Date) {
        viewModel.openNight(night)
        // 選んだ夜の詳細をすぐ確認できるよう、空模様タブへ移る。
        selectedTab = .today
    }
}

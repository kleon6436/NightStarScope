import SwiftUI

/// macOS の月齢カレンダーウィンドウ。左にグリッド、右に選んだ夜の詳細を置く。
struct LunarCalendarWindowView: View {
    let viewModel: LunarCalendarViewModel
    @Environment(\.openWindow) private var openWindow

    static let windowID = "lunarCalendar"
    static let mainWindowID = "main"

    var body: some View {
        HStack(alignment: .top, spacing: Spacing.md) {
            ScrollView {
                LunarCalendarView(viewModel: viewModel)
                    .padding(Spacing.md)
            }
            .frame(minWidth: LayoutMacOS.lunarCalendarGridMinWidth)

            Group {
                if let day = viewModel.selectedDay {
                    LunarNightDetailPanel(
                        day: day,
                        timeZone: viewModel.timeZone,
                        isSouthernHemisphere: viewModel.isSouthernHemisphere,
                        onOpenNight: openNight
                    )
                }
            }
            .frame(width: LayoutMacOS.lunarCalendarDetailWidth)
            .padding([.top, .trailing], Spacing.md)
        }
        .frame(minWidth: LayoutMacOS.lunarCalendarMinWidth, minHeight: LayoutMacOS.lunarCalendarMinHeight)
        .navigationTitle(L10n.tr("月齢カレンダー"))
    }

    private func openNight(_ night: Date) {
        viewModel.openNight(night)
        MainWindowActivator.bringToFront(openWindow: openWindow)
    }

    /// SwiftUI は WindowGroup(id:) のウィンドウに「<id>-AppWindow-<連番>」形式の識別子を付ける。
    static func isMainWindow(identifier: String?) -> Bool {
        guard let identifier else { return false }
        return identifier == mainWindowID || identifier.hasPrefix(mainWindowID + "-")
    }
}

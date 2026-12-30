import SwiftUI

/// 選択中の日付を月単位で切り替えられるカレンダービュー。
struct CalendarView: View {
    struct WeekdayHeaderItem: Identifiable, Equatable {
        let id: Int
        let label: String
    }

    @Binding var selectedDate: Date
    let timeZone: TimeZone
    var cellHeight: CGFloat = 32
    /// 「今日」として強調する観測日。nil なら暦日の今日を使う。
    var today: Date?
    @State private var displayMonth: Date

    init(selectedDate: Binding<Date>, timeZone: TimeZone = .current, cellHeight: CGFloat = 32, today: Date? = nil) {
        _selectedDate = selectedDate
        self.timeZone = timeZone
        self.cellHeight = cellHeight
        self.today = today
        _displayMonth = State(initialValue: selectedDate.wrappedValue)
    }

    private var calendar: Calendar {
        ObservationTimeZone.gregorianCalendar(timeZone: timeZone)
    }

    private var weekdayLabels: [String] {
        WeekLayout.orderedWeekdaySymbols(FormatterFactory.localeSymbols().veryShortStandaloneWeekdaySymbols)
    }

    private var weekdayHeaderItems: [WeekdayHeaderItem] {
        Self.makeWeekdayHeaderItems(from: weekdayLabels)
    }

    static func makeWeekdayHeaderItems(from labels: [String]) -> [WeekdayHeaderItem] {
        labels.enumerated().map { index, label in
            WeekdayHeaderItem(id: index, label: label)
        }
    }

    var body: some View {
        VStack(spacing: Spacing.xs) {
            // 月ナビゲーションヘッダー
            HStack {
                Button { shiftMonth(by: -1) } label: {
                    Image(systemName: AppIcons.Controls.chevronLeft)
                        .font(.body.bold())
                        .frame(width: Self.navigationButtonSize, height: Self.navigationButtonSize)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .accessibilityLabel(L10n.tr("前の月"))

                Spacer()

                Text(monthTitle)
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)

                Spacer()

                Button { shiftMonth(by: 1) } label: {
                    Image(systemName: AppIcons.Controls.chevronRight)
                        .font(.body.bold())
                        .frame(width: Self.navigationButtonSize, height: Self.navigationButtonSize)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .accessibilityLabel(L10n.tr("次の月"))
            }

            // 曜日ヘッダー
            HStack(spacing: 0) {
                ForEach(weekdayHeaderItems) { item in
                    Text(item.label)
                        .font(.body)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                }
            }
            .accessibilityHidden(true)

            // 日付グリッド（7列）
            LazyVGrid(
                columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 7),
                spacing: Spacing.xs / 4
            ) {
                ForEach(Array(days.enumerated()), id: \.offset) { _, day in
                    if let day = day {
                        CalendarDayCell(
                            date: day,
                            timeZone: timeZone,
                            isSelected: calendar.isDate(day, inSameDayAs: selectedDate),
                            isToday: today.map { calendar.isDate(day, inSameDayAs: $0) }
                                ?? ObservationTimeZone.isDateInToday(day, timeZone: timeZone),
                            cellHeight: cellHeight,
                            onTap: { selectedDate = day }
                        )
                    } else {
                        Color.clear.frame(maxWidth: .infinity, minHeight: cellHeight)
                    }
                }
            }
        }
        .padding(Spacing.xs)
        .frame(maxWidth: .infinity)
        .monthSwipe { shiftMonth(by: $0) }
        .onChange(of: selectedDate) {
            if !calendar.isDate(selectedDate, equalTo: displayMonth, toGranularity: .month) {
                displayMonth = selectedDate
            }
        }
    }

    // 当月の日付配列（先頭と末尾は空白セル nil で埋め、常に 6 週分にそろえる）
    private var days: [Date?] {
        guard
            let range = calendar.range(of: .day, in: .month, for: displayMonth),
            let firstDay = calendar.date(from: calendar.dateComponents([.year, .month], from: displayMonth))
        else { return [] }

        let weekday = calendar.component(.weekday, from: firstDay)  // 1=日, 7=土
        var result: [Date?] = Array(repeating: nil, count: WeekLayout.leadingBlankCount(weekday: weekday))
        for day in range {
            if let date = calendar.date(byAdding: .day, value: day - 1, to: firstDay) {
                result.append(date)
            }
        }
        // 月によって行数が変わると、月を送るたびに下の内容が上下に動く。
        result += Array(repeating: nil, count: max(WeekLayout.gridCellCount - result.count, 0))
        return result
    }

    /// 月送りボタンの大きさ。iOS は指で押せる 44pt、macOS はポインタ向けの 32pt。
    private static var navigationButtonSize: CGFloat {
        #if os(iOS)
        44
        #else
        32
        #endif
    }

    private var monthTitle: String {
        DateFormatters.monthTitleString(from: displayMonth, timeZone: timeZone)
    }

    private func shiftMonth(by value: Int) {
        displayMonth = calendar.date(byAdding: .month, value: value, to: displayMonth) ?? displayMonth
    }
}

// MARK: - Month Swipe

extension View {
    /// iOS では左右のスワイプで月を送る（左へ払うと翌月）。macOS では何もしない。
    /// - Parameter onShift: 送る月数（+1 / -1）を受け取る。
    @ViewBuilder
    func monthSwipe(onShift: @escaping (Int) -> Void) -> some View {
        #if os(iOS)
        simultaneousGesture(
            DragGesture(minimumDistance: MonthSwipe.minimumDistance).onEnded { value in
                let horizontal = value.translation.width
                // 縦スクロールと取り違えないよう、横方向が十分に優勢なときだけ月を送る。
                guard abs(horizontal) > abs(value.translation.height) * MonthSwipe.horizontalDominance else { return }
                onShift(horizontal < 0 ? 1 : -1)
            }
        )
        #else
        self
        #endif
    }
}

private enum MonthSwipe {
    static let minimumDistance: CGFloat = 30
    static let horizontalDominance: CGFloat = 2
}

/// 1日分のセルを表すボタンビュー。
struct CalendarDayCell: View {
    let date: Date
    let timeZone: TimeZone
    let isSelected: Bool
    let isToday: Bool
    var cellHeight: CGFloat = 32
    let onTap: () -> Void

    private var calendar: Calendar {
        ObservationTimeZone.gregorianCalendar(timeZone: timeZone)
    }
    private var dayNumber: Int { calendar.component(.day, from: date) }

    /// アクセント色で塗った選択中の円に載せる文字色。
    /// macOS は利用者がアクセント色を選べるため、選択面用のシステム色に任せる。
    private static var selectedTextColor: Color {
        #if os(macOS)
        Color(nsColor: .alternateSelectedControlTextColor)
        #else
        Color.white
        #endif
    }

    private var accessibilityDateLabel: String {
        var label = DateFormatters.fullDateString(from: date, timeZone: timeZone)
        let separator = L10n.tr("list.separator")
        if isSelected { label += separator + L10n.tr("選択中") }
        if isToday { label += separator + L10n.tr("今日") }
        return label
    }

    var body: some View {
        Button(action: onTap) {
            Text("\(dayNumber)")
                // 選択中は太字にして、明るいアクセント色でも数字が埋もれないようにする。
                .font(.body.weight(isSelected ? .semibold : .regular))
                .frame(maxWidth: .infinity, minHeight: cellHeight)
                .foregroundStyle(isSelected ? Self.selectedTextColor : isToday ? Color.accentColor : Color.primary)
                .background(
                    Circle()
                        .fill(
                            isSelected ? Color.accentColor :
                            isToday    ? Color.accentColor.opacity(0.15) :
                                         Color.clear
                        )
                        .padding(1)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityDateLabel)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

#Preview {
    CalendarView(selectedDate: .constant(Date()))
        .frame(width: 280)
        .padding()
}

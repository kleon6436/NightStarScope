import XCTest
@testable import NightScope

@MainActor
final class ViewHelperTests: XCTestCase {

    // MARK: - CalendarView.makeWeekdayHeaderItems

    func test_makeWeekdayHeaderItems_preservesLabelsAndUsesUniqueIDs() {
        let labels = ["S", "M", "T", "W", "T", "F", "S"]

        let items = CalendarView.makeWeekdayHeaderItems(from: labels)

        XCTAssertEqual(items.map(\.label), labels)
        XCTAssertEqual(items.map(\.id), Array(0..<labels.count))
        XCTAssertEqual(Set(items.map(\.id)).count, labels.count)
    }

    // MARK: - WeekLayout

    func test_orderedWeekdaySymbols_rotatesToFirstWeekday() {
        let sundayFirst = ["Su", "Mo", "Tu", "We", "Th", "Fr", "Sa"]

        XCTAssertEqual(WeekLayout.orderedWeekdaySymbols(sundayFirst, firstWeekday: 1), sundayFirst)
        XCTAssertEqual(
            WeekLayout.orderedWeekdaySymbols(sundayFirst, firstWeekday: 2),
            ["Mo", "Tu", "We", "Th", "Fr", "Sa", "Su"]
        )
        XCTAssertEqual(
            WeekLayout.orderedWeekdaySymbols(sundayFirst, firstWeekday: 7),
            ["Sa", "Su", "Mo", "Tu", "We", "Th", "Fr"]
        )
        XCTAssertEqual(WeekLayout.orderedWeekdaySymbols([], firstWeekday: 2), [])
    }

    func test_leadingBlankCount_countsDaysFromFirstWeekday() {
        // 木曜 (5) が 1 日の月。
        XCTAssertEqual(WeekLayout.leadingBlankCount(weekday: 5, firstWeekday: 1), 4)
        XCTAssertEqual(WeekLayout.leadingBlankCount(weekday: 5, firstWeekday: 2), 3)
        XCTAssertEqual(WeekLayout.leadingBlankCount(weekday: 5, firstWeekday: 7), 5)
        // 日曜 (1) が 1 日で月曜始まりなら、空白は 6。
        XCTAssertEqual(WeekLayout.leadingBlankCount(weekday: 1, firstWeekday: 2), 6)
        XCTAssertEqual(WeekLayout.leadingBlankCount(weekday: 2, firstWeekday: 2), 0)
    }

    // MARK: - DisplayFormat

    func test_coordinate_usesPeriodDecimalSeparatorRegardlessOfLocale() {
        XCTAssertEqual(
            DisplayFormat.coordinate(latitude: 35.6812, longitude: 139.7671),
            "35.6812°, 139.7671°"
        )
        XCTAssertEqual(
            DisplayFormat.coordinate(latitude: -33.8688, longitude: 151.2093),
            "-33.8688°, 151.2093°"
        )
    }

    func test_conciseMessage_keepsOnlySummaryBeforeDetail() {
        XCTAssertEqual(
            DetailErrorOverlay.conciseMessage("A network error occurred: The operation couldn’t be completed. (Errors error 0.)"),
            "A network error occurred"
        )
        XCTAssertEqual(
            DetailErrorOverlay.conciseMessage("ネットワークエラーが発生しました: 接続できません"),
            "ネットワークエラーが発生しました"
        )
    }

    func test_conciseMessage_returnsWholeMessageWithoutDetail() {
        XCTAssertEqual(DetailErrorOverlay.conciseMessage("光害データの取得に失敗しました"), "光害データの取得に失敗しました")
        XCTAssertEqual(DetailErrorOverlay.conciseMessage(": detail only"), ": detail only")
        XCTAssertEqual(DetailErrorOverlay.conciseMessage("12:30 に失敗"), "12:30 に失敗")
    }

    /// サイドバーとダッシュボードで同じ地点の Bortle が「4」と「4.3」に食い違わないよう、桁数は 1 桁に固定する。
    func test_bortle_alwaysShowsOneFractionDigit() {
        XCTAssertEqual(DisplayFormat.bortle(4), L10n.number(4, fractionDigits: 1))
        XCTAssertEqual(DisplayFormat.bortle(4.26), L10n.number(4.3, fractionDigits: 1))
    }

    func test_hours_usesLocaleUnitAndFixedFractionDigits() {
        XCTAssertEqual(DisplayFormat.hours(8, locale: Locale(identifier: "ja_JP")), "8.0時間")
        XCTAssertEqual(DisplayFormat.hours(8, locale: Locale(identifier: "en_US")), "8.0 hr")
        XCTAssertEqual(DisplayFormat.hours(3.54, locale: Locale(identifier: "en_US")), "3.5 hr")
    }

    func test_nightTimeRangeString_joinsTimesWithCatalogSeparator() throws {
        let timeZone = try XCTUnwrap(TimeZone(identifier: "Asia/Tokyo"))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let start = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 8, day: 12, hour: 21, minute: 5)))
        let end = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 8, day: 13, hour: 3, minute: 30)))

        XCTAssertEqual(
            DateFormatters.nightTimeRangeString(from: start, to: end, timeZone: timeZone),
            L10n.format("%@ 〜 %@", "21:05", "03:30")
        )
    }

    // MARK: - SearchResultsLayout.needsScroll

    func test_needsScroll_returnsFalseWhenResultsFitVisibleCapacity() {
        XCTAssertFalse(SearchResultsLayout.needsScroll(resultCount: 2, visibleRowCapacity: 2.5))
        XCTAssertFalse(SearchResultsLayout.needsScroll(resultCount: 3, visibleRowCapacity: 3.38))
    }

    func test_needsScroll_returnsTrueWhenResultsExceedVisibleCapacity() {
        XCTAssertTrue(SearchResultsLayout.needsScroll(resultCount: 3, visibleRowCapacity: 2.5))
        XCTAssertTrue(SearchResultsLayout.needsScroll(resultCount: 4, visibleRowCapacity: 3.38))
    }

    // MARK: - LunarCalendarWindowView.isMainWindow

    func test_isMainWindow_matchesOnlyMainWindowGroupIdentifiers() {
        XCTAssertTrue(LunarCalendarWindowView.isMainWindow(identifier: "main"))
        XCTAssertTrue(LunarCalendarWindowView.isMainWindow(identifier: "main-AppWindow-1"))
        XCTAssertFalse(LunarCalendarWindowView.isMainWindow(identifier: "dashboard-AppWindow-1"))
        XCTAssertFalse(LunarCalendarWindowView.isMainWindow(identifier: "lunarCalendar"))
        XCTAssertFalse(LunarCalendarWindowView.isMainWindow(identifier: "mainframe"))
        XCTAssertFalse(LunarCalendarWindowView.isMainWindow(identifier: nil))
    }
}

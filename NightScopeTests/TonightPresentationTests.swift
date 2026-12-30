import XCTest
import CoreLocation
@testable import NightScope

// MARK: - Fixtures

/// タイムゾーン依存の判定を検証するため、全フィクスチャを Asia/Tokyo 固定で組み立てる。
private let tokyoTimeZone = TestTimeZones.tokyo

private func jst(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
    let calendar = ObservationTimeZone.gregorianCalendar(timeZone: tokyoTimeZone)
    var components = DateComponents()
    components.year = year
    components.month = month
    components.day = day
    components.hour = hour
    components.minute = minute
    return calendar.date(from: components) ?? Date()
}

private func makeHour(
    _ date: Date,
    cloudCover: Double,
    weatherCode: Int = 0,
    precipitation: Double = 0,
    temperature: Double = 15,
    dewpoint: Double = 2
) -> HourlyWeather {
    HourlyWeather(
        date: date,
        temperatureCelsius: temperature,
        cloudCoverPercent: cloudCover,
        precipitationMM: precipitation,
        windSpeedKmh: 5,
        humidityPercent: 50,
        dewpointCelsius: dewpoint,
        weatherCode: weatherCode,
        visibilityMeters: 20_000,
        windGustsKmh: nil,
        windSpeedKmh500hpa: nil
    )
}

/// 18:00〜翌 06:00 を 15 分刻みでサンプリングした 1 夜分のフィクスチャ。
/// `darkStartHour`〜`darkEndHour` の間だけ天文薄明が終わっている状態にする。
private func makeTokyoNight(
    date: Date = jst(2026, 8, 12),
    darkStartHour: Int = 20,
    darkEndHour: Int = 4,
    moonPhase: Double = 0.02,
    moonAltitude: Double = -10,
    window: (startHour: Int, endHour: Int, peakHour: Int)? = (22, 26, 24)
) -> NightSummary {
    let eveningStart = date.addingTimeInterval(18 * 3600)
    let sampleCount = 12 * 4  // 12 時間 × 15 分刻み
    let darkStart = date.addingTimeInterval(TimeInterval(darkStartHour) * 3600)
    let darkEnd = date.addingTimeInterval(TimeInterval(darkEndHour + 24) * 3600)

    let events: [AstroEvent] = (0..<sampleCount).map { step in
        let eventDate = eveningStart.addingTimeInterval(TimeInterval(step) * 900)
        let isDark = eventDate >= darkStart && eventDate < darkEnd
        return AstroEvent(
            date: eventDate,
            galacticCenterAltitude: 28,
            galacticCenterAzimuth: 190,
            sunAltitude: isDark ? -22 : -5,
            moonAltitude: moonAltitude,
            moonPhase: moonPhase
        )
    }

    let windows: [ViewingWindow] = window.map { spec in
        [
            ViewingWindow(
                start: date.addingTimeInterval(TimeInterval(spec.startHour) * 3600),
                end: date.addingTimeInterval(TimeInterval(spec.endHour) * 3600),
                peakTime: date.addingTimeInterval(TimeInterval(spec.peakHour) * 3600),
                peakAltitude: 32,
                peakAzimuth: 180
            )
        ]
    } ?? []

    return NightSummary(
        date: date,
        location: CLLocationCoordinate2D(latitude: 35.6762, longitude: 139.6503),
        events: events,
        viewingWindows: windows,
        moonPhaseAtMidnight: moonPhase,
        timeZoneIdentifier: tokyoTimeZone.identifier
    )
}

/// 暗夜 8 時間（20:00〜04:00）を隙間なく覆う 1 時間ごとの予報。
private func makeCoveringWeather(
    date: Date = jst(2026, 8, 12),
    cloudCover: Double = 5,
    cloudyHours: Set<Int> = [],
    cloudyCloudCover: Double = 90
) -> DayWeatherSummary {
    let hours = (20...27).map { hour -> HourlyWeather in
        let isCloudy = cloudyHours.contains(hour % 24)
        return makeHour(
            date.addingTimeInterval(TimeInterval(hour) * 3600),
            cloudCover: isCloudy ? cloudyCloudCover : cloudCover
        )
    }
    return DayWeatherSummary(date: date, nighttimeHours: hours)
}

// MARK: - NightVerdictPresentation

final class TonightPresentationTests: XCTestCase {
    private func makeVerdict(
        score: Int?,
        summary: NightSummary = makeTokyoNight(),
        weather: DayWeatherSummary? = nil,
        hasReliableWeather: Bool = false
    ) -> NightVerdictPresentation {
        NightVerdictPresentation(
            index: score.map { makeTestIndex(score: $0) },
            summary: summary,
            weather: weather,
            hasReliableWeather: hasReliableWeather
        )
    }

    func test_headline_perTier() {
        XCTAssertEqual(makeVerdict(score: 95).headline, L10n.tr("絶好の星空日和"))
        XCTAssertEqual(makeVerdict(score: 80).headline, L10n.tr("今夜は星見向き"))
        XCTAssertEqual(makeVerdict(score: 60).headline, L10n.tr("条件はまずまず"))
        XCTAssertEqual(makeVerdict(score: 40).headline, L10n.tr("今夜はやや不向き"))
        XCTAssertEqual(makeVerdict(score: 10).headline, L10n.tr("今夜は星見に不向き"))
    }

    func test_headline_notTonight_usesNeutralWording() {
        func headline(score: Int) -> String {
            NightVerdictPresentation(
                index: makeTestIndex(score: score),
                summary: makeTokyoNight(),
                weather: nil,
                hasReliableWeather: false,
                isTonight: false
            ).headline
        }
        XCTAssertEqual(headline(score: 95), L10n.tr("絶好の星空日和"))
        XCTAssertEqual(headline(score: 80), L10n.tr("この夜は星見向き"))
        XCTAssertEqual(headline(score: 60), L10n.tr("条件はまずまず"))
        XCTAssertEqual(headline(score: 40), L10n.tr("この夜はやや不向き"))
        XCTAssertEqual(headline(score: 10), L10n.tr("この夜は星見に不向き"))
    }

    func test_axis_onDaylightSavingStartDay_staysAtWallClockSixPMToSixAM() {
        let newYork = TimeZone(identifier: "America/New_York") ?? .current
        let calendar = ObservationTimeZone.gregorianCalendar(timeZone: newYork)
        // 2026-03-08 は 02:00 に夏時間へ切り替わる日。00:00 + 18h だと 19:00 になってしまう。
        let day = calendar.date(from: DateComponents(year: 2026, month: 3, day: 8)) ?? Date()
        let summary = NightSummary(
            date: day,
            location: CLLocationCoordinate2D(latitude: 40.7, longitude: -74.0),
            events: [],
            viewingWindows: [],
            moonPhaseAtMidnight: 0,
            timeZoneIdentifier: newYork.identifier
        )
        let timeline = NightTimelineModel(summary: summary, nighttimeHours: [])

        XCTAssertEqual(
            timeline.axisStart,
            calendar.date(from: DateComponents(year: 2026, month: 3, day: 8, hour: 18))
        )
        XCTAssertEqual(
            timeline.axisEnd,
            calendar.date(from: DateComponents(year: 2026, month: 3, day: 9, hour: 6))
        )
    }

    func test_headline_missingIndex_showsCalculating() {
        XCTAssertEqual(makeVerdict(score: nil).headline, L10n.tr("計算中"))
    }

    func test_reason_rainWithBrightMoonAndHighDew_keepsTwoHighestPriorityClauses() {
        let rainyHour = makeHour(
            jst(2026, 8, 12, 22),
            cloudCover: 95,
            weatherCode: 63,
            precipitation: 2.0,
            temperature: 15,
            dewpoint: 14.5   // 気温との差 0.5℃ → 結露リスク高
        )
        let weather = DayWeatherSummary(date: jst(2026, 8, 12), nighttimeHours: [rainyHour])
        let verdict = makeVerdict(
            score: 20,
            summary: makeTokyoNight(moonPhase: 0.5),
            weather: weather,
            hasReliableWeather: true
        )

        XCTAssertEqual(weather.dewRiskLevel, .high)
        let clauses = verdict.reason.components(separatedBy: L10n.tr("reason.separator"))
        XCTAssertEqual(clauses.count, 2, "節は最大 2 つに制限される")
        XCTAssertEqual(clauses.first, L10n.format("%@で雲量%@", L10n.tr("雨"), L10n.percent(95)))
        XCTAssertEqual(clauses.last, L10n.tr("明るい月明かりあり"))
        XCTAssertFalse(verdict.reason.contains(L10n.tr("結露リスク高")), "優先度の低い結露は切り捨てる")
    }

    func test_reason_clearSkyWithNewMoonAndGoodTier_mentionsNoMoonlight() {
        let weather = makeCoveringWeather(cloudCover: 5)
        let verdict = makeVerdict(
            score: 80,
            summary: makeTokyoNight(moonPhase: 0.02),
            weather: weather,
            hasReliableWeather: true
        )

        XCTAssertEqual(
            verdict.reason,
            L10n.format("%@・雲量%@", L10n.tr("快晴"), L10n.percent(5))
                + L10n.tr("reason.separator")
                + L10n.tr("月明かりはほぼなし")
        )
    }

    func test_reason_noDarkHours_leadsWithNoDarkTime() {
        // 白夜など暗い時間が無い夜は指数が 0 になる。快晴でも理由の先頭で伝える。
        let summary = NightSummary(
            date: jst(2026, 8, 12),
            location: CLLocationCoordinate2D(latitude: 35.6762, longitude: 139.6503),
            events: [],
            viewingWindows: [],
            moonPhaseAtMidnight: 0.02,
            timeZoneIdentifier: tokyoTimeZone.identifier
        )
        let verdict = makeVerdict(
            score: 0,
            summary: summary,
            weather: makeCoveringWeather(cloudCover: 5),
            hasReliableWeather: true
        )

        XCTAssertTrue(verdict.reason.hasPrefix(L10n.tr("暗い時間なし") + L10n.tr("reason.separator")))
    }

    func test_reason_unreliableWeather_reportsMissingData() {
        let verdict = makeVerdict(
            score: 60,
            summary: makeTokyoNight(moonPhase: 0.25),   // illumination 0.5 → 月の言及なし
            weather: makeCoveringWeather(),
            hasReliableWeather: false
        )

        XCTAssertEqual(verdict.reason, L10n.tr("天気データなし"))
    }

    // MARK: - NightTimelineModel

    private let timelineDate = jst(2026, 8, 12)

    private func makeTimeline(
        summary: NightSummary? = nil,
        nighttimeHours: [HourlyWeather] = []
    ) -> NightTimelineModel {
        NightTimelineModel(
            summary: summary ?? makeTokyoNight(date: timelineDate),
            nighttimeHours: nighttimeHours
        )
    }

    func test_axis_spansEveningSixToNextMorningSix() {
        let timeline = makeTimeline()
        XCTAssertEqual(timeline.axisStart, jst(2026, 8, 12, 18))
        XCTAssertEqual(timeline.axisEnd, jst(2026, 8, 13, 6))
        XCTAssertEqual(timeline.totalSeconds, 12 * 3600, accuracy: 0.001)
    }

    func test_fraction_mapsAndClamps() {
        let timeline = makeTimeline()
        XCTAssertEqual(timeline.fraction(of: jst(2026, 8, 12, 21)), 0.25, accuracy: 0.0001)
        XCTAssertEqual(timeline.fraction(of: jst(2026, 8, 13, 0)), 0.5, accuracy: 0.0001)
        XCTAssertEqual(timeline.fraction(of: jst(2026, 8, 12, 12)), 0, accuracy: 0.0001)
        XCTAssertEqual(timeline.fraction(of: jst(2026, 8, 13, 9)), 1, accuracy: 0.0001)
    }

    func test_darkSegmentAndTwilightSegments_areComplementary() throws {
        let timeline = makeTimeline()
        let dark = try XCTUnwrap(timeline.darkSegment)
        XCTAssertEqual(dark.startFraction, 2.0 / 12.0, accuracy: 0.0001)   // 20:00
        XCTAssertEqual(dark.endFraction, 10.0 / 12.0, accuracy: 0.0001)    // 04:00

        let twilight = timeline.twilightSegments
        XCTAssertEqual(twilight.count, 2)
        XCTAssertEqual(twilight[0].start, 0, accuracy: 0.0001)
        XCTAssertEqual(twilight[0].end, dark.startFraction, accuracy: 0.0001)
        XCTAssertEqual(twilight[1].start, dark.endFraction, accuracy: 0.0001)
        XCTAssertEqual(twilight[1].end, 1, accuracy: 0.0001)
    }

    func test_twilightSegments_coverWholeAxisWhenNoDarkHours() {
        let summary = NightSummary(
            date: timelineDate,
            location: CLLocationCoordinate2D(latitude: 35.6762, longitude: 139.6503),
            events: [],
            viewingWindows: [],
            moonPhaseAtMidnight: 0.02,
            timeZoneIdentifier: tokyoTimeZone.identifier
        )
        let timeline = makeTimeline(summary: summary)

        XCTAssertNil(timeline.darkSegment)
        XCTAssertEqual(timeline.twilightSegments.count, 1)
        XCTAssertEqual(timeline.twilightSegments[0].start, 0, accuracy: 0.0001)
        XCTAssertEqual(timeline.twilightSegments[0].end, 1, accuracy: 0.0001)
        XCTAssertNil(timeline.darkRangeText)
    }

    func test_milkyWaySegment_usesBestViewingWindow() throws {
        let timeline = makeTimeline()
        let segment = try XCTUnwrap(timeline.milkyWaySegment)
        XCTAssertEqual(segment.start, 4.0 / 12.0, accuracy: 0.0001)   // 22:00
        XCTAssertEqual(segment.end, 8.0 / 12.0, accuracy: 0.0001)     // 翌 02:00
        XCTAssertEqual(segment.peak, 6.0 / 12.0, accuracy: 0.0001)    // 翌 00:00
    }

    func test_milkyWaySegment_isNilWithoutWindow() {
        let timeline = makeTimeline(summary: makeTokyoNight(date: timelineDate, window: nil))
        XCTAssertNil(timeline.milkyWaySegment)
    }

    func test_cloudSamples_keepOnlyHoursInsideAxisAndStaySorted() {
        let hours = [
            makeHour(jst(2026, 8, 13, 1), cloudCover: 40),
            makeHour(jst(2026, 8, 12, 17), cloudCover: 10),   // 軸より前
            makeHour(jst(2026, 8, 12, 22), cloudCover: 20),
            makeHour(jst(2026, 8, 13, 7), cloudCover: 60)     // 軸より後
        ]
        let samples = makeTimeline(nighttimeHours: hours).cloudSamples

        XCTAssertEqual(samples.count, 2)
        XCTAssertEqual(samples.map(\.cloudCoverPercent), [20, 40])
        XCTAssertEqual(samples[0].fraction, 4.0 / 12.0, accuracy: 0.0001)
        XCTAssertEqual(samples[1].fraction, 7.0 / 12.0, accuracy: 0.0001)
        XCTAssertEqual(samples[0].precipitationMM, 0, accuracy: 0.0001)
    }

    func test_currentTimeFraction_isNilOutsideAxis() throws {
        let timeline = makeTimeline()
        XCTAssertEqual(try XCTUnwrap(timeline.currentTimeFraction(at: jst(2026, 8, 12, 21))), 0.25, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(timeline.currentTimeFraction(at: jst(2026, 8, 12, 18))), 0, accuracy: 0.0001)
        // 日中や別の夜では現在時刻の印を出さない。
        XCTAssertNil(timeline.currentTimeFraction(at: jst(2026, 8, 12, 12)))
        XCTAssertNil(timeline.currentTimeFraction(at: jst(2026, 8, 13, 9)))
    }

    func test_hasPrecipitation_ignoresHoursOutsideAxis() {
        XCTAssertFalse(makeTimeline(nighttimeHours: [makeHour(jst(2026, 8, 12, 22), cloudCover: 80)]).hasPrecipitation)
        XCTAssertTrue(makeTimeline(nighttimeHours: [
            makeHour(jst(2026, 8, 12, 22), cloudCover: 80, precipitation: 1.2)
        ]).hasPrecipitation)
        // 軸より前の雨は今夜の帯に出ないので数えない。
        XCTAssertFalse(makeTimeline(nighttimeHours: [
            makeHour(jst(2026, 8, 12, 17), cloudCover: 80, precipitation: 1.2)
        ]).hasPrecipitation)
    }

    func test_tickLabels_areEveryThreeHours() {
        let ticks = makeTimeline().tickLabels
        XCTAssertEqual(ticks.count, 5)
        XCTAssertEqual(ticks.map(\.text), ["18:00", "21:00", "00:00", "03:00", "06:00"])
        XCTAssertEqual(ticks.first?.fraction ?? -1, 0, accuracy: 0.0001)
        XCTAssertEqual(ticks.last?.fraction ?? -1, 1, accuracy: 0.0001)
    }

    func test_darkTexts_reflectSummary() {
        let timeline = makeTimeline()
        XCTAssertEqual(timeline.darkRangeText, L10n.format("%@ 〜 %@", "20:00", "04:00"))
        XCTAssertEqual(timeline.darkHoursText, DisplayFormat.hours(8.0))
        XCTAssertEqual(timeline.milkyWayRangeText, L10n.format("%@ 〜 %@", "22:00", "02:00"))
    }

    // MARK: - NightTimelineModel: 軸

    /// 15 分刻みの 1 夜分。`sunsetHour`〜`sunriseHour`（観測日 0 時からの時間, 24 超は翌日）だけ太陽が沈んでいる。
    /// 実際の計算と同じく正午から 24 時間ぶんを並べる。
    private func makeNight(
        date: Date = jst(2026, 12, 20),
        sunsetHour: Double,
        sunriseHour: Double,
        darkStartHour: Double? = nil,
        darkEndHour: Double? = nil
    ) -> NightSummary {
        let events: [AstroEvent] = (0..<96).map { step in
            let hour = 12 + Double(step) * 0.25
            let isNight = hour >= sunsetHour && hour < sunriseHour
            let isDark = darkStartHour.map { hour >= $0 } == true && darkEndHour.map { hour < $0 } == true
            return AstroEvent(
                date: date.addingTimeInterval(hour * 3600),
                galacticCenterAltitude: -20,
                galacticCenterAzimuth: 190,
                sunAltitude: isDark ? -22 : (isNight ? -8 : 20),
                moonAltitude: -10,
                moonPhase: 0.02
            )
        }
        return NightSummary(
            date: date,
            location: CLLocationCoordinate2D(latitude: 60.17, longitude: 24.94),
            events: events,
            viewingWindows: [],
            moonPhaseAtMidnight: 0.02,
            timeZoneIdentifier: tokyoTimeZone.identifier
        )
    }

    /// 高緯度の冬（日没 15:20、日の出 09:10）: 軸は 15:00〜翌 10:00 に広がり、薄明が両端に見える。
    func test_axis_followsSunsetAndSunriseOnLongWinterNight() throws {
        let date = jst(2026, 12, 20)
        let summary = makeNight(date: date, sunsetHour: 15.25, sunriseHour: 33.25, darkStartHour: 17.75, darkEndHour: 31.0)
        let timeline = makeTimeline(summary: summary)

        XCTAssertEqual(timeline.axisStart, jst(2026, 12, 20, 15))
        XCTAssertEqual(timeline.axisEnd, jst(2026, 12, 21, 10))
        XCTAssertEqual(timeline.axisStartText, "15:00")
        XCTAssertEqual(timeline.axisEndText, "10:00")

        // 19 時間の軸は 4 時間刻み（16・20・0・4・8 時）。
        XCTAssertEqual(timeline.tickLabels.map(\.text), ["16:00", "20:00", "00:00", "04:00", "08:00"])
        XCTAssertEqual(timeline.tickLabels.first?.fraction ?? -1, 1.0 / 19.0, accuracy: 0.0001)

        let dark = try XCTUnwrap(timeline.darkSegment)
        XCTAssertEqual(dark.startFraction, 2.75 / 19.0, accuracy: 0.0001)   // 17:45
        XCTAssertEqual(dark.endFraction, 16.0 / 19.0, accuracy: 0.0001)     // 翌 07:00
        XCTAssertEqual(timeline.twilightSegments.count, 2, "暗夜の前後に薄明帯が残る")
    }

    /// 高緯度の夏（日没 22:40、日の出 03:50）: 軸は 22:00〜翌 04:00 に縮み、1 時間刻みではなく 2 時間刻みになる。
    func test_axis_shrinksOnShortSummerNight() {
        let summary = makeNight(date: jst(2026, 6, 20), sunsetHour: 22.75, sunriseHour: 27.75)
        let timeline = makeTimeline(summary: summary)

        XCTAssertEqual(timeline.axisStart, jst(2026, 6, 20, 22))
        XCTAssertEqual(timeline.axisEnd, jst(2026, 6, 21, 4))
        XCTAssertEqual(timeline.tickLabels.map(\.text), ["22:00", "00:00", "02:00", "04:00"])
    }

    /// 太陽が沈まない夜は、従来どおり 18:00〜翌 06:00 を軸にする。
    func test_axis_fallsBackWhenSunNeverSets() {
        let summary = makeNight(date: jst(2026, 6, 20), sunsetHour: 99, sunriseHour: 99)
        let timeline = makeTimeline(summary: summary)

        XCTAssertEqual(timeline.axisStart, jst(2026, 6, 20, 18))
        XCTAssertEqual(timeline.axisEnd, jst(2026, 6, 21, 6))
    }

    func test_axis_usesExplicitHoursWhenGiven() {
        let summary = makeNight(sunsetHour: 15.25, sunriseHour: 33.25)
        let timeline = NightTimelineModel(summary: summary, nighttimeHours: [], axisStartHour: 18, axisEndHour: 6)

        XCTAssertEqual(timeline.axisStart, jst(2026, 12, 20, 18))
        XCTAssertEqual(timeline.axisEnd, jst(2026, 12, 21, 6))
    }

    func test_tickStepHours_keepsAtMostFiveIntervals() {
        XCTAssertEqual(NightTimelineModel.tickStepHours(totalSeconds: 4 * 3600), 1)
        XCTAssertEqual(NightTimelineModel.tickStepHours(totalSeconds: 6 * 3600), 2)
        XCTAssertEqual(NightTimelineModel.tickStepHours(totalSeconds: 12 * 3600), 3)
        XCTAssertEqual(NightTimelineModel.tickStepHours(totalSeconds: 15 * 3600), 3)
        XCTAssertEqual(NightTimelineModel.tickStepHours(totalSeconds: 19 * 3600), 4)
        XCTAssertEqual(NightTimelineModel.tickStepHours(totalSeconds: 24 * 3600), 6)
    }

    // MARK: - NightTimelineModel: 雲ストリップ

    /// 予報が 23 時からしか無い夜は、18〜22:30 を塗らずに空けておく。
    func test_cloudSegments_doNotExtendBeyondForecastHours() {
        let hours = [
            makeHour(jst(2026, 8, 12, 23), cloudCover: 30),
            makeHour(jst(2026, 8, 13, 0), cloudCover: 60, precipitation: 0.4)
        ]
        let segments = makeTimeline(nighttimeHours: hours).cloudSegments

        XCTAssertEqual(segments.count, 2)
        XCTAssertEqual(segments[0].start, 4.5 / 12.0, accuracy: 0.0001)   // 22:30
        XCTAssertEqual(segments[0].end, 5.5 / 12.0, accuracy: 0.0001)     // 23:30
        XCTAssertEqual(segments[1].start, 5.5 / 12.0, accuracy: 0.0001)
        XCTAssertEqual(segments[1].end, 6.5 / 12.0, accuracy: 0.0001)     // 00:30
        XCTAssertEqual(segments.map(\.cloudCoverPercent), [30, 60])
        XCTAssertEqual(segments[1].precipitationMM, 0.4, accuracy: 0.0001)
    }

    /// 軸の両端のサンプルは軸の内側だけを覆い、予報が欠けた時間は隙間のまま残す。
    func test_cloudSegments_clampToAxisAndLeaveGaps() {
        let hours = [
            makeHour(jst(2026, 8, 12, 18), cloudCover: 10),
            makeHour(jst(2026, 8, 12, 21), cloudCover: 20),
            makeHour(jst(2026, 8, 13, 6), cloudCover: 30)
        ]
        let segments = makeTimeline(nighttimeHours: hours).cloudSegments

        XCTAssertEqual(segments.count, 3)
        XCTAssertEqual(segments[0].start, 0, accuracy: 0.0001)
        XCTAssertEqual(segments[0].end, 0.5 / 12.0, accuracy: 0.0001)     // 18:30
        XCTAssertEqual(segments[1].start, 2.5 / 12.0, accuracy: 0.0001)   // 20:30（18:30〜20:30 は隙間）
        XCTAssertEqual(segments[1].end, 3.5 / 12.0, accuracy: 0.0001)
        XCTAssertEqual(segments[2].start, 11.5 / 12.0, accuracy: 0.0001)
        XCTAssertEqual(segments[2].end, 1, accuracy: 0.0001)
    }

    func test_cloudSegments_areEmptyWithoutForecast() {
        XCTAssertTrue(makeTimeline().cloudSegments.isEmpty)
    }

    /// 高緯度の夏など、天文薄明が深夜 0 時以降に始まる夜でも暗夜区間を描画できる。
    func test_darkSegment_whenDarknessStartsAfterMidnight() throws {
        // 暗夜: 翌 01:00〜04:00
        let summary = makeTokyoNight(date: timelineDate, darkStartHour: 25, darkEndHour: 4, window: nil)
        let timeline = makeTimeline(summary: summary)

        let dark = try XCTUnwrap(timeline.darkSegment)
        XCTAssertEqual(dark.startFraction, 7.0 / 12.0, accuracy: 0.0001)   // 翌 01:00
        XCTAssertEqual(dark.endFraction, 10.0 / 12.0, accuracy: 0.0001)    // 翌 04:00
        XCTAssertEqual(timeline.darkRangeText, L10n.format("%@ 〜 %@", "01:00", "04:00"))
    }

    // MARK: - BestNightPicker

    private let referenceDate = jst(2026, 8, 1, 12)

    private typealias Night = (
        summary: NightSummary,
        index: StarGazingIndex?,
        weather: DayWeatherSummary?,
        isReliableWeather: Bool
    )

    private func night(
        day: Int,
        score: Int?,
        weather: DayWeatherSummary? = nil,
        isReliableWeather: Bool = true
    ) -> Night {
        let date = jst(2026, 8, day)
        return (
            makeTokyoNight(date: date),
            score.map { makeTestIndex(score: $0) },
            weather,
            isReliableWeather
        )
    }

    func test_pick_returnsNilWhenNoCandidates() {
        XCTAssertNil(BestNightPicker.pick(nights: [], referenceDate: referenceDate))
        XCTAssertNil(
            BestNightPicker.pick(
                nights: [night(day: 12, score: nil), night(day: 13, score: nil)],
                referenceDate: referenceDate
            )
        )
    }

    func test_pick_choosesHighestScoreAndSkipsUnscoredNights() throws {
        let nights = [
            night(day: 12, score: 40),
            night(day: 13, score: nil),
            night(day: 14, score: 85),
            night(day: 15, score: 60)
        ]
        let pick = try XCTUnwrap(BestNightPicker.pick(nights: nights, referenceDate: referenceDate))

        XCTAssertEqual(pick.index.score, 85)
        XCTAssertEqual(pick.summary.date, jst(2026, 8, 14))
    }

    func test_pick_breaksScoreTieByLongerObservableWindow() throws {
        let clearDate = jst(2026, 8, 14)
        let cloudyDate = jst(2026, 8, 13)
        let nights: [Night] = [
            (
                makeTokyoNight(date: cloudyDate),
                makeTestIndex(score: 70),
                makeCoveringWeather(date: cloudyDate, cloudyHours: [20, 21, 22, 23]),
                true
            ),
            (
                makeTokyoNight(date: clearDate),
                makeTestIndex(score: 70),
                makeCoveringWeather(date: clearDate),
                true
            )
        ]
        let pick = try XCTUnwrap(BestNightPicker.pick(nights: nights, referenceDate: referenceDate))

        XCTAssertEqual(pick.summary.date, clearDate, "同点なら観測可能時間が長い夜を選ぶ")
        XCTAssertEqual(pick.windowText, L10n.format("%@ 〜 %@", "20:00", "04:00"))
    }

    func test_pick_breaksRemainingTieByEarlierDate() throws {
        let nights = [night(day: 15, score: 70), night(day: 13, score: 70)]
        let pick = try XCTUnwrap(BestNightPicker.pick(nights: nights, referenceDate: referenceDate))

        XCTAssertEqual(pick.summary.date, jst(2026, 8, 13))
        XCTAssertNil(pick.windowText, "天気が無ければ観測可能時間帯は算出できない")
    }

    func test_reasonText_includesCloudCoverOnlyWithReliableWeather() throws {
        let date = jst(2026, 8, 12)
        let weather = makeCoveringWeather(date: date, cloudCover: 5)
        let darkHours = DisplayFormat.hours(8.0)

        let reliable = try XCTUnwrap(
            BestNightPicker.pick(
                nights: [(makeTokyoNight(date: date), makeTestIndex(score: 80), weather, true)],
                referenceDate: referenceDate
            )
        )
        XCTAssertEqual(reliable.reasonText, L10n.format("雲量%@・暗夜%@", L10n.percent(5), darkHours))

        let unreliable = try XCTUnwrap(
            BestNightPicker.pick(
                nights: [(makeTokyoNight(date: date), makeTestIndex(score: 80), weather, false)],
                referenceDate: referenceDate
            )
        )
        XCTAssertEqual(unreliable.reasonText, L10n.format("暗夜%@", darkHours))
    }

    func test_isWorthHighlighting_trueForFairOrBetter() throws {
        let nights = [night(day: 12, score: 50), night(day: 13, score: 49)]
        let pick = try XCTUnwrap(BestNightPicker.pick(nights: nights, referenceDate: referenceDate))

        XCTAssertEqual(pick.index.tier, .fair)
        XCTAssertTrue(pick.isWorthHighlighting)
    }

    func test_isWorthHighlighting_trueWhenPoorNightClearlyLeads() throws {
        let nights = [night(day: 12, score: 45), night(day: 13, score: 25)]
        let pick = try XCTUnwrap(BestNightPicker.pick(nights: nights, referenceDate: referenceDate))

        XCTAssertEqual(pick.index.tier, .poor)
        XCTAssertTrue(pick.isWorthHighlighting)
    }

    func test_isWorthHighlighting_falseWhenPoorNightIsTheOnlyCandidate() throws {
        let pick = try XCTUnwrap(
            BestNightPicker.pick(nights: [night(day: 12, score: 45)], referenceDate: referenceDate)
        )

        XCTAssertEqual(pick.index.tier, .poor)
        XCTAssertFalse(pick.isWorthHighlighting, "比較対象が無い夜は「抜けている」と言えない")
    }

    func test_isWorthHighlighting_trueWhenFairNightIsTheOnlyCandidate() throws {
        let pick = try XCTUnwrap(
            BestNightPicker.pick(nights: [night(day: 12, score: 50)], referenceDate: referenceDate)
        )

        XCTAssertEqual(pick.index.tier, .fair)
        XCTAssertTrue(pick.isWorthHighlighting)
    }

    func test_isWorthHighlighting_falseWhenPoorNightsAreClose() throws {
        let nights = [night(day: 12, score: 45), night(day: 13, score: 40)]
        let pick = try XCTUnwrap(BestNightPicker.pick(nights: nights, referenceDate: referenceDate))

        XCTAssertEqual(pick.index.tier, .poor)
        XCTAssertFalse(pick.isWorthHighlighting)
    }

    // MARK: - ForecastCardPresentation

    func test_darkStartText_usesEveningDarkStartInGivenTimeZone() {
        let night = makeTokyoNight(date: jst(2026, 8, 12))
        let sut = ForecastCardPresentation(
            night: night,
            weather: nil,
            timeZone: night.timeZone,
            isReliableWeather: false,
            hasPartialWeather: false,
            isForecastOutOfRange: false,
            hasWeatherLoadError: false
        )

        XCTAssertEqual(sut.darkStartText, "20:00")
    }

    /// 「今夜」「明夜」は暦日ではなく、渡された観測日（アプリ全体の「今日」）を基準にする。
    /// 深夜 02:00（観測日は前日の 8/12）なら、8/12 の夜が「今夜」、8/13 の夜が「明夜」。
    func test_relativeNightLabel_usesCurrentObservationDate() {
        func label(night day: Int, observationDate: Date) -> String? {
            let night = makeTokyoNight(date: jst(2026, 8, day))
            return ForecastCardPresentation(
                night: night,
                weather: nil,
                timeZone: night.timeZone,
                isReliableWeather: false,
                hasPartialWeather: false,
                isForecastOutOfRange: false,
                hasWeatherLoadError: false,
                currentObservationDate: observationDate
            ).relativeNightLabel
        }

        let afterMidnightObservationDate = jst(2026, 8, 12)
        XCTAssertNil(label(night: 11, observationDate: afterMidnightObservationDate))
        XCTAssertEqual(label(night: 12, observationDate: afterMidnightObservationDate), L10n.tr("今夜"))
        XCTAssertEqual(label(night: 13, observationDate: afterMidnightObservationDate), L10n.tr("明夜"))
        XCTAssertNil(label(night: 14, observationDate: afterMidnightObservationDate))

        // 時刻を含む日付を渡しても、その日の夜として判定する
        let afterSunrise = jst(2026, 8, 13, 7)
        XCTAssertNil(label(night: 12, observationDate: afterSunrise))
        XCTAssertEqual(label(night: 13, observationDate: afterSunrise), L10n.tr("今夜"))
        XCTAssertEqual(label(night: 14, observationDate: afterSunrise), L10n.tr("明夜"))
    }

    func test_darkStartText_isNilWithoutDarkHours() {
        let night = NightSummary.placeholder
        let sut = ForecastCardPresentation(
            night: night,
            weather: nil,
            timeZone: night.timeZone,
            isReliableWeather: false,
            hasPartialWeather: false,
            isForecastOutOfRange: false,
            hasWeatherLoadError: false
        )

        XCTAssertNil(sut.darkStartText)
    }
}

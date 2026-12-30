import XCTest
import CoreLocation
import MapKit
import SwiftUI
import ImageIO
@testable import NightScope

@MainActor
final class StarMapViewModelTests: XCTestCase {
    final class InMemoryLocationStorage: LocationStorage {
        var latitude: Double?
        var longitude: Double?
        var name: String?
        var timeZoneIdentifier: String?
    }

    struct NoopLocationSearchService: LocationSearchServicing {
        func search(query: String) async throws -> [MKMapItem] {
            []
        }
    }

    actor FixedLocationNameResolver: LocationNameResolving {
        let resolvedName: String
        let timeZoneIdentifier: String?

        init(resolvedName: String, timeZoneIdentifier: String?) {
            self.resolvedName = resolvedName
            self.timeZoneIdentifier = timeZoneIdentifier
        }

        func resolveDetails(for coordinate: CLLocationCoordinate2D) async -> ResolvedLocationDetails {
            ResolvedLocationDetails(name: resolvedName, timeZoneIdentifier: timeZoneIdentifier)
        }
    }

    private func waitUntil(
        timeout: TimeInterval = 1.0,
        file: StaticString = #filePath,
        line: UInt = #line,
        condition: @escaping @MainActor () -> Bool
    ) async {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() {
                return
            }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTFail("条件を満たすまでにタイムアウトしました", file: file, line: line)
    }

    private func makeTokyoAppController() -> AppController {
        let storage = InMemoryLocationStorage()
        storage.latitude = 35.6762
        storage.longitude = 139.6503
        storage.name = "東京"
        storage.timeZoneIdentifier = "Asia/Tokyo"

        let locationController = LocationController(
            storage: storage,
            searchService: NoopLocationSearchService(),
            locationNameResolver: FixedLocationNameResolver(
                resolvedName: "東京",
                timeZoneIdentifier: "Asia/Tokyo"
            )
        )

        return AppController(
            locationController: locationController,
            calculationService: MockNightCalculationService()
        )
    }

    private func observationCalendar(for timeZone: TimeZone) -> Calendar {
        ObservationTimeZone.gregorianCalendar(timeZone: timeZone)
    }

    private func makeStaticComputationDependency() -> StarMapComputationDependency {
        StarMapComputationDependency(
            computeSnapshot: { _, _, _, _, _, _ in
                StarMapComputation.Snapshot(
                    starField: .empty,
                    sunAltitude: -20,
                    moonAltitude: -10,
                    moonAzimuth: 180,
                    moonPhase: 0.1,
                    galacticCenterAltitude: 30,
                    galacticCenterAzimuth: 180,
                    constellationLines: [],
                    constellationLabels: [],
                    planetPositions: [],
                    meteorShowerRadiants: [],
                    milkyWayBandPoints: []
                )
            }
        )
    }

    func test_StarMapPresentation_azimuthName_normalizesDegrees() {
        XCTAssertEqual(StarMapPresentation.azimuthName(for: -1), L10n.tr("北"))
        XCTAssertEqual(StarMapPresentation.azimuthName(for: 44), L10n.tr("北東"))
        XCTAssertEqual(StarMapPresentation.azimuthName(for: 225), L10n.tr("南西"))
        XCTAssertEqual(StarMapPresentation.azimuthName(for: 359), L10n.tr("北"))
    }

    func test_StarMapPresentation_azimuthName_supportsEightDirections() {
        XCTAssertEqual(StarMapPresentation.azimuthName(for: 0), L10n.tr("北"))
        XCTAssertEqual(StarMapPresentation.azimuthName(for: 45), L10n.tr("北東"))
        XCTAssertEqual(StarMapPresentation.azimuthName(for: 90), L10n.tr("東"))
        XCTAssertEqual(StarMapPresentation.azimuthName(for: 135), L10n.tr("南東"))
        XCTAssertEqual(StarMapPresentation.azimuthName(for: 180), L10n.tr("南"))
        XCTAssertEqual(StarMapPresentation.azimuthName(for: 225), L10n.tr("南西"))
        XCTAssertEqual(StarMapPresentation.azimuthName(for: 270), L10n.tr("西"))
        XCTAssertEqual(StarMapPresentation.azimuthName(for: 315), L10n.tr("北西"))
    }

    func test_StarMapPresentation_timeString_formatsMinutes() {
        XCTAssertEqual(StarMapPresentation.timeString(from: 0), "00:00")
        XCTAssertEqual(StarMapPresentation.timeString(from: 61), "01:01")
        XCTAssertEqual(StarMapPresentation.timeString(from: 1_439), "23:59")
    }

    func test_StarMapLayout_clampedFOV_limitsRange() {
        XCTAssertEqual(StarMapLayout.clampedFOV(20), StarMapLayout.minFOV)
        XCTAssertEqual(StarMapLayout.clampedFOV(90), 90)
        XCTAssertEqual(StarMapLayout.clampedFOV(160), StarMapLayout.maxFOV)
    }

    func test_StarMapViewModel_initialFOV_usesNaturalDefaultFieldOfView() {
        let appController = makeTokyoAppController()
        let viewModel = StarMapViewModel(appController: appController)

        XCTAssertEqual(StarMapLayout.defaultFOV, 60, accuracy: 0.001)
        XCTAssertEqual(viewModel.fov, StarMapLayout.defaultFOV, accuracy: 0.001)
    }

    func test_StarMapCanvasView_zoomedFOV_clampsAndFollowsScrollDirection() {
        XCTAssertEqual(
            StarMapCanvasView.zoomedFOV(currentFOV: 90, scrollDeltaY: 1, preciseScrolling: false),
            86,
            accuracy: 0.001
        )
        XCTAssertEqual(
            StarMapCanvasView.zoomedFOV(currentFOV: 90, scrollDeltaY: -1, preciseScrolling: true),
            91.2,
            accuracy: 0.001
        )
        XCTAssertEqual(
            StarMapCanvasView.zoomedFOV(currentFOV: 31, scrollDeltaY: 10, preciseScrolling: false),
            StarMapLayout.minFOV,
            accuracy: 0.001
        )
    }

    func test_StarMapCanvasView_cardinalLabelHelpers_placeLabelsInFixedBottomOverlay() {
        XCTAssertEqual(
            StarMapCanvasView.cardinalOverlayY(sizeHeight: 400),
            400 - Double(StarMapLayout.cardinalLabelBottomInset),
            accuracy: 0.0001
        )
        XCTAssertEqual(
            StarMapCanvasView.cardinalOverlayY(sizeHeight: 400, bottomInset: 140),
            260,
            accuracy: 0.0001
        )
        XCTAssertEqual(
            StarMapCanvasView.clampedCardinalLabelX(-5, sizeWidth: 320),
            Double(StarMapLayout.cardinalLabelSidePadding),
            accuracy: 0.0001
        )
        XCTAssertEqual(
            StarMapCanvasView.clampedCardinalLabelX(400, sizeWidth: 320),
            320 - Double(StarMapLayout.cardinalLabelSidePadding),
            accuracy: 0.0001
        )

        let placements = StarMapCanvasView.cardinalLabelPlacements(
            size: CGSize(width: 320, height: 400),
            centerAlt: 30,
            centerAz: 0,
            roll: 0,
            fov: 90
        )
        XCTAssertEqual(placements.map(\.label), [L10n.tr("北"), L10n.tr("北東"), L10n.tr("北西")])
    }

    func test_StarMapCanvasView_horizonProjection_matchesProjectedAltitudeZeroPoints() {
        let size = CGSize(width: 390, height: 844)
        let centerAlt = 10.0
        let centerAz = 0.0
        let fov = 60.0

        for roll in [0.0, 25.0] {
            for azimuth in stride(from: -20.0, through: 20.0, by: 10.0) {
                let point = GnomonicProjectionMath.projectPoint(
                    size: size,
                    centerAlt: centerAlt,
                    centerAz: centerAz,
                    roll: roll,
                    fov: fov,
                    altitudeDegrees: 0,
                    azimuthDegrees: azimuth
                )

                XCTAssertNotNil(point)
                if let point {
                    XCTAssertEqual(
                        GnomonicProjectionMath.horizonLineValue(
                            size: size,
                            centerAlt: centerAlt,
                            centerAz: centerAz,
                            roll: roll,
                            fov: fov,
                            point: point
                        ),
                        0,
                        accuracy: 0.001
                    )
                }
            }
        }
    }

    func test_StarDisplayDensity_usesExpectedThresholdsAndLabels() {
        XCTAssertTrue(StarDisplayDensity.maximum.settingsLabel.contains(StarDisplayDensity.maximum.title))
        XCTAssertTrue(StarDisplayDensity.maximum.settingsLabel.contains("7.5"))
        XCTAssertTrue(StarDisplayDensity.large.settingsLabel.contains(StarDisplayDensity.large.title))
        XCTAssertTrue(StarDisplayDensity.large.settingsLabel.contains("6.8"))
        XCTAssertTrue(StarDisplayDensity.medium.settingsLabel.contains(StarDisplayDensity.medium.title))
        XCTAssertTrue(StarDisplayDensity.medium.settingsLabel.contains("6.0"))
        XCTAssertTrue(StarDisplayDensity.small.settingsLabel.contains(StarDisplayDensity.small.title))
        XCTAssertTrue(StarDisplayDensity.small.settingsLabel.contains("5.0"))

        XCTAssertEqual(StarDisplayDensity.maximum.maxMagnitude, 7.5, accuracy: 0.0001)
        XCTAssertEqual(StarDisplayDensity.large.maxMagnitude, 6.8, accuracy: 0.0001)
        XCTAssertEqual(StarDisplayDensity.medium.maxMagnitude, 6.0, accuracy: 0.0001)
        XCTAssertEqual(StarDisplayDensity.small.maxMagnitude, 5.0, accuracy: 0.0001)
    }

    func test_StarMapDisplaySettings_load_usesDefaultsAndPersistedValues() {
        let densityKey = StarDisplayDensity.defaultsKey
        let constellationLinesKey = StarMapDisplaySettings.showsConstellationLinesDefaultsKey
        let constellationLabelsKey = StarMapDisplaySettings.showsConstellationLabelsDefaultsKey
        let planetsKey = StarMapDisplaySettings.showsPlanetsDefaultsKey
        let meteorShowersKey = StarMapDisplaySettings.showsMeteorShowersDefaultsKey
        let milkyWayKey = StarMapDisplaySettings.showsMilkyWayDefaultsKey
        let previousDensityValue = UserDefaults.standard.object(forKey: densityKey)
        let previousConstellationLinesValue = UserDefaults.standard.object(forKey: constellationLinesKey)
        let previousConstellationLabelsValue = UserDefaults.standard.object(forKey: constellationLabelsKey)
        let previousPlanetsValue = UserDefaults.standard.object(forKey: planetsKey)
        let previousMeteorShowersValue = UserDefaults.standard.object(forKey: meteorShowersKey)
        let previousMilkyWayValue = UserDefaults.standard.object(forKey: milkyWayKey)

        defer {
            if let previousDensityValue {
                UserDefaults.standard.set(previousDensityValue, forKey: densityKey)
            } else {
                UserDefaults.standard.removeObject(forKey: densityKey)
            }

            if let previousConstellationLinesValue {
                UserDefaults.standard.set(previousConstellationLinesValue, forKey: constellationLinesKey)
            } else {
                UserDefaults.standard.removeObject(forKey: constellationLinesKey)
            }

            if let previousConstellationLabelsValue {
                UserDefaults.standard.set(previousConstellationLabelsValue, forKey: constellationLabelsKey)
            } else {
                UserDefaults.standard.removeObject(forKey: constellationLabelsKey)
            }

            if let previousPlanetsValue {
                UserDefaults.standard.set(previousPlanetsValue, forKey: planetsKey)
            } else {
                UserDefaults.standard.removeObject(forKey: planetsKey)
            }

            if let previousMeteorShowersValue {
                UserDefaults.standard.set(previousMeteorShowersValue, forKey: meteorShowersKey)
            } else {
                UserDefaults.standard.removeObject(forKey: meteorShowersKey)
            }

            if let previousMilkyWayValue {
                UserDefaults.standard.set(previousMilkyWayValue, forKey: milkyWayKey)
            } else {
                UserDefaults.standard.removeObject(forKey: milkyWayKey)
            }
        }

        UserDefaults.standard.removeObject(forKey: densityKey)
        UserDefaults.standard.removeObject(forKey: constellationLinesKey)
        UserDefaults.standard.removeObject(forKey: constellationLabelsKey)
        UserDefaults.standard.removeObject(forKey: planetsKey)
        UserDefaults.standard.removeObject(forKey: meteorShowersKey)
        UserDefaults.standard.removeObject(forKey: milkyWayKey)

        XCTAssertEqual(StarMapDisplaySettings.load(), .defaultValue)

        UserDefaults.standard.set(StarDisplayDensity.small.rawValue, forKey: densityKey)
        UserDefaults.standard.set(false, forKey: constellationLinesKey)
        UserDefaults.standard.set(false, forKey: constellationLabelsKey)
        UserDefaults.standard.set(false, forKey: planetsKey)
        UserDefaults.standard.set(false, forKey: meteorShowersKey)
        UserDefaults.standard.set(false, forKey: milkyWayKey)

        XCTAssertEqual(
            StarMapDisplaySettings.load(),
            StarMapDisplaySettings(
                density: .small,
                showsConstellationLines: false,
                showsConstellationLabels: false,
                showsPlanets: false,
                showsMeteorShowers: false,
                showsMilkyWay: false
            )
        )
    }

    func test_StarMapViewModel_setShowsConstellationLines_updatesDisplaySettings() {
        let appController = makeTokyoAppController()
        let viewModel = StarMapViewModel(appController: appController)

        viewModel.setShowsConstellationLines(false)

        XCTAssertFalse(viewModel.showsConstellationLines)
        XCTAssertFalse(viewModel.displaySettings.showsConstellationLines)
        XCTAssertTrue(viewModel.displaySettings.showsConstellationLabels)
        XCTAssertTrue(viewModel.displaySettings.showsPlanets)
    }

    func test_StarMapViewModel_updatesConstellationLineVisibilityWhenSettingsChange() async {
        let (settingsChanges, settingsContinuation) = AsyncStream<StarMapDisplaySettings>.makeStream()
        let initialSettings = StarMapDisplaySettings(density: .medium, showsConstellationLines: true)
        let settingsDependency = StarMapSettingsDependency(
            currentSettings: { initialSettings },
            changes: { settingsChanges }
        )
        let viewModel = StarMapViewModel(
            appController: makeTokyoAppController(),
            settingsDependency: settingsDependency,
            computationDependency: makeStaticComputationDependency()
        )

        XCTAssertTrue(viewModel.showsConstellationLines)
        XCTAssertTrue(viewModel.showsConstellationLabels)
        XCTAssertTrue(viewModel.showsPlanets)
        XCTAssertTrue(viewModel.showsMeteorShowers)
        XCTAssertTrue(viewModel.showsMilkyWay)
        XCTAssertEqual(viewModel.displaySettings.density, .medium)

        settingsContinuation.yield(
            StarMapDisplaySettings(
                density: .medium,
                showsConstellationLines: false,
                showsConstellationLabels: false,
                showsPlanets: false,
                showsMeteorShowers: false,
                showsMilkyWay: false
            )
        )

        await waitUntil {
            !viewModel.showsConstellationLines
                && !viewModel.showsConstellationLabels
                && !viewModel.showsPlanets
                && !viewModel.showsMeteorShowers
                && !viewModel.showsMilkyWay
        }

        XCTAssertFalse(viewModel.displaySettings.showsConstellationLines)
        XCTAssertFalse(viewModel.displaySettings.showsConstellationLabels)
        XCTAssertFalse(viewModel.displaySettings.showsPlanets)
        XCTAssertFalse(viewModel.displaySettings.showsMeteorShowers)
        XCTAssertFalse(viewModel.displaySettings.showsMilkyWay)
    }

    func test_StarMapViewModel_generatesMoonAltitudeTimelineForNightRange() {
        let appController = makeTokyoAppController()
        let viewModel = StarMapViewModel(appController: appController)

        XCTAssertFalse(viewModel.observationConditionTimeline.isEmpty)
        XCTAssertTrue(
            viewModel.observationConditionTimeline.allSatisfy { sample in
                sample.sunAltitude <= 90 && sample.sunAltitude >= -90
            }
        )
        XCTAssertGreaterThan(viewModel.timeSliderMaximumMinutes, 0)
        XCTAssertGreaterThanOrEqual(viewModel.timeSliderFraction, 0)
        XCTAssertLessThanOrEqual(viewModel.timeSliderFraction, 1)
    }

    func test_ObservationHeatBarView_qualityLabel_doesNotTreatAstronomicalTwilightAsGood() {
        XCTAssertEqual(
            ObservationHeatBarView.qualityLabel(
                moonAltitude: -10,
                moonPhase: 0,
                sunAltitude: -16
            ),
            L10n.tr("観測条件に注意")
        )
        XCTAssertEqual(
            ObservationHeatBarView.qualityLabel(
                moonAltitude: -10,
                moonPhase: 0,
                sunAltitude: -20
            ),
            L10n.tr("観測条件が良い")
        )
    }

    func test_ObservationHeatBarView_moonImpactScore_usesMoonlightThresholds() {
        XCTAssertGreaterThan(
            ObservationHeatBarView.moonImpactScore(moonAltitude: 5, moonPhase: 0.5),
            0.35
        )
        XCTAssertGreaterThan(
            ObservationHeatBarView.moonImpactScore(moonAltitude: 10, moonPhase: 0.25),
            0.65
        )
        XCTAssertLessThan(
            ObservationHeatBarView.moonImpactScore(moonAltitude: 40, moonPhase: 0),
            0.12
        )
    }

    func test_ObservationHeatBarView_combinedImpactScore_accumulatesSunAndMoon() {
        let sunOnly = ObservationHeatBarView.sunImpactScore(for: -15)
        let moonOnly = ObservationHeatBarView.moonImpactScore(moonAltitude: 10, moonPhase: 0.25)
        let combined = ObservationHeatBarView.combinedImpactScore(
            moonAltitude: 10,
            moonPhase: 0.25,
            sunAltitude: -15
        )

        XCTAssertGreaterThan(combined, sunOnly)
        XCTAssertGreaterThan(combined, moonOnly)
        XCTAssertEqual(
            ObservationHeatBarView.qualityLabel(
                moonAltitude: 10,
                moonPhase: 0.25,
                sunAltitude: -15
            ),
            L10n.tr("観測条件は厳しい")
        )
    }

    func test_ObservationHeatBarView_conditionStateText_reportsMoonlightSeverity() {
        XCTAssertEqual(
            ObservationHeatBarView.conditionStateText(
                moonAltitude: 35,
                moonPhase: 0.5,
                sunAltitude: -25
            ),
            L10n.tr("月明かりの影響が強い")
        )
        XCTAssertEqual(
            ObservationHeatBarView.conditionStateText(
                moonAltitude: 20,
                moonPhase: 0.1,
                sunAltitude: -25
            ),
            L10n.tr("月明かりの影響が小さい")
        )
        XCTAssertEqual(
            ObservationHeatBarView.conditionStateText(
                moonAltitude: -5,
                moonPhase: 0.5,
                sunAltitude: -25
            ),
            L10n.tr("月は地平線の下です")
        )
        XCTAssertEqual(
            ObservationHeatBarView.conditionStateText(
                moonAltitude: 0,
                moonPhase: 0.5,
                sunAltitude: -25
            ),
            L10n.tr("月は地平線の下です")
        )
    }

    func test_StarMapMotionPose_make_convertsBackVectorToSkyPose() {
        let northHorizon = StarMapMotionPose.make(
            rotationMatrix: StarMapMotionMatrix(
                m11: 0, m12: -1, m13: 0,
                m21: 0, m22: 0, m23: 1,
                m31: -1, m32: 0, m33: 0
            )
        )
        XCTAssertEqual(northHorizon.azimuth, 0, accuracy: 0.001)
        XCTAssertEqual(northHorizon.altitude, 0, accuracy: 0.001)

        let eastHorizon = StarMapMotionPose.make(
            rotationMatrix: StarMapMotionMatrix(
                m11: -1, m12: 0, m13: 0,
                m21: 0, m22: 0, m23: 1,
                m31: 0, m32: 1, m33: 0
            )
        )
        XCTAssertEqual(eastHorizon.azimuth, 90, accuracy: 0.001)
        XCTAssertEqual(eastHorizon.altitude, 0, accuracy: 0.001)

        let southEastHorizon = StarMapMotionPose.make(
            rotationMatrix: StarMapMotionMatrix(
                m11: -0.707_107, m12: 0.707_107, m13: 0,
                m21: 0, m22: 0, m23: 1,
                m31: 0.707_107, m32: 0.707_107, m33: 0
            )
        )
        XCTAssertEqual(southEastHorizon.azimuth, 135, accuracy: 0.001)
        XCTAssertEqual(southEastHorizon.altitude, 0, accuracy: 0.001)
    }

    func test_StarMapMotionPose_make_tracksUpwardAndDownwardTilt() {
        let northUpward = StarMapMotionPose.make(
            rotationMatrix: StarMapMotionMatrix(
                m11: 0, m12: -1, m13: 0,
                m21: -0.5, m22: 0, m23: 0.866_025,
                m31: -0.866_025, m32: 0, m33: -0.5
            )
        )
        XCTAssertEqual(northUpward.azimuth, 0, accuracy: 0.001)
        XCTAssertEqual(northUpward.altitude, 30, accuracy: 0.001)

        let northDownward = StarMapMotionPose.make(
            rotationMatrix: StarMapMotionMatrix(
                m11: 0, m12: -1, m13: 0,
                m21: 0.5, m22: 0, m23: 0.866_025,
                m31: -0.866_025, m32: 0, m33: 0.5
            )
        )
        XCTAssertEqual(northDownward.azimuth, 0, accuracy: 0.001)
        // 下向きも実際の向きどおりに扱う（-10° で頭打ちにしない）。
        XCTAssertEqual(northDownward.altitude, -30, accuracy: 0.001)
    }

    func test_StarMapMotionPose_make_tracksScreenRollInPortrait() {
        let rolledPose = StarMapMotionPose.make(
            rotationMatrix: StarMapMotionMatrix(
                m11: 0, m12: 0, m13: 1,
                m21: 0, m22: -1, m23: 0,
                m31: -1, m32: 0, m33: 0
            )
        )

        XCTAssertEqual(rolledPose.azimuth, 0, accuracy: 0.001)
        XCTAssertEqual(rolledPose.altitude, 0, accuracy: 0.001)
        XCTAssertEqual(rolledPose.roll, 90, accuracy: 0.001)
    }

    func test_StarMapMotionPose_make_appliesInterfaceOrientationToRoll() {
        let landscapePose = StarMapMotionPose.make(
            rotationMatrix: StarMapMotionMatrix(
                m11: 0, m12: -1, m13: 0,
                m21: 0, m22: 0, m23: 1,
                m31: -1, m32: 0, m33: 0
            ),
            screenOrientation: .landscapeLeft
        )

        XCTAssertEqual(landscapePose.azimuth, 0, accuracy: 0.001)
        XCTAssertEqual(landscapePose.altitude, 0, accuracy: 0.001)
        XCTAssertEqual(landscapePose.roll, -90, accuracy: 0.001)
    }

    func test_StarMapMotionPose_smoothed_wrapsAzimuthAcrossNorthWithoutJump() {
        let previous = StarMapMotionPose(azimuth: 359, altitude: 44)
        let next = StarMapMotionPose(azimuth: 1, altitude: 46)

        let smoothed = StarMapMotionPose.smoothed(previous: previous, next: next)

        XCTAssertEqual(smoothed.azimuth, 359.36, accuracy: 0.001)
        XCTAssertEqual(smoothed.altitude, 44.36, accuracy: 0.001)
    }

    func test_StarMapMotionPose_smoothed_respondsFasterToLargeMovement() {
        let previous = StarMapMotionPose(azimuth: 10, altitude: 20)
        let next = StarMapMotionPose(azimuth: 50, altitude: 45)

        let smoothed = StarMapMotionPose.smoothed(previous: previous, next: next)

        XCTAssertEqual(smoothed.azimuth, 23.6, accuracy: 0.001)
        XCTAssertEqual(smoothed.altitude, 27.5, accuracy: 0.001)
    }

    func test_StarMapCameraFieldOfView_visibleHorizontalDegrees_matchesViewportAndOrientation() {
        let fieldOfView = StarMapCameraFieldOfView(
            landscapeHorizontalDegrees: 90,
            sensorWidth: 4_000,
            sensorHeight: 3_000
        )
        let landscapeDegrees = fieldOfView.visibleHorizontalDegrees(
            viewportSize: CGSize(width: 400, height: 300),
            screenOrientation: .landscapeRight
        )
        let portraitDegrees = fieldOfView.visibleHorizontalDegrees(
            viewportSize: CGSize(width: 300, height: 400),
            screenOrientation: .portrait
        )
        let narrowPortraitDegrees = fieldOfView.visibleHorizontalDegrees(
            viewportSize: CGSize(width: 390, height: 844),
            screenOrientation: .portrait
        )

        XCTAssertNotNil(landscapeDegrees)
        XCTAssertNotNil(portraitDegrees)
        XCTAssertNotNil(narrowPortraitDegrees)
        // videoFieldOfView は横長向きの水平視野角なので、横長でアスペクトが一致すればそのまま返る。
        XCTAssertEqual(landscapeDegrees ?? 0, 90, accuracy: 0.001)
        // 縦持ちでは画面水平方向がセンサー短辺になる: 2·atan(tan45° / (4/3))
        XCTAssertEqual(portraitDegrees ?? 0, 73.7398, accuracy: 0.001)
        // 縦長ビューポートでは左右が切り取られる: 2·atan(tan45° × 390/844)
        XCTAssertEqual(narrowPortraitDegrees ?? 0, 49.6019, accuracy: 0.001)
    }

    func test_StarMapCameraSessionActivationState_rejectsStaleRequests() {
        var state = StarMapCameraSessionActivationState()

        let firstOnGeneration = state.update(isActive: true)
        let offGeneration = state.update(isActive: false)
        let secondOnGeneration = state.update(isActive: true)

        XCTAssertFalse(state.matches(generation: firstOnGeneration, isActive: true))
        XCTAssertFalse(state.matches(generation: offGeneration, isActive: false))
        XCTAssertTrue(state.matches(generation: secondOnGeneration, isActive: true))
    }

    func test_StarMapCameraSessionState_derivesVisibilityAndRunState() {
        let activeState = StarMapCameraSessionState(
            isGyroMode: true,
            isBackgroundEnabled: true,
            isAuthorized: true,
            hasCameraHardware: true,
            isSceneActive: true
        )
        let hiddenButPreparedState = StarMapCameraSessionState(
            isGyroMode: true,
            isBackgroundEnabled: false,
            isAuthorized: true,
            hasCameraHardware: true,
            isSceneActive: true
        )
        let backgroundedState = StarMapCameraSessionState(
            isGyroMode: true,
            isBackgroundEnabled: true,
            isAuthorized: true,
            hasCameraHardware: true,
            isSceneActive: false
        )
        let unauthorizedState = StarMapCameraSessionState(
            isGyroMode: true,
            isBackgroundEnabled: true,
            isAuthorized: false,
            hasCameraHardware: true,
            isSceneActive: true
        )

        XCTAssertTrue(activeState.shouldKeepPreviewAttached)
        XCTAssertTrue(activeState.isCameraBackgroundVisible)
        XCTAssertTrue(activeState.shouldRunSession)
        XCTAssertTrue(hiddenButPreparedState.shouldKeepPreviewAttached)
        XCTAssertFalse(hiddenButPreparedState.isCameraBackgroundVisible)
        XCTAssertFalse(hiddenButPreparedState.shouldRunSession)
        XCTAssertTrue(backgroundedState.shouldKeepPreviewAttached)
        XCTAssertTrue(backgroundedState.isCameraBackgroundVisible)
        XCTAssertFalse(backgroundedState.shouldRunSession)
        XCTAssertFalse(unauthorizedState.shouldKeepPreviewAttached)
        XCTAssertFalse(unauthorizedState.isCameraBackgroundVisible)
        XCTAssertFalse(unauthorizedState.shouldRunSession)
    }

    func test_StarMapCameraPreviewRotation_fallbackAngle_matchesExpectedOrientations() {
        XCTAssertEqual(
            StarMapCameraPreviewRotation.fallbackAngle(for: .portrait),
            90,
            accuracy: 0.001
        )
        XCTAssertEqual(
            StarMapCameraPreviewRotation.fallbackAngle(for: .portraitUpsideDown),
            270,
            accuracy: 0.001
        )
        XCTAssertEqual(
            StarMapCameraPreviewRotation.fallbackAngle(for: .landscapeLeft),
            180,
            accuracy: 0.001
        )
        XCTAssertEqual(
            StarMapCameraPreviewRotation.fallbackAngle(for: .landscapeRight),
            0,
            accuracy: 0.001
        )
    }

    func test_StarMapViewModel_recomputesWhenStarDisplayDensityChanges() async {
        let key = StarDisplayDensity.defaultsKey
        let previousValue = UserDefaults.standard.string(forKey: key)
        UserDefaults.standard.set(StarDisplayDensity.maximum.rawValue, forKey: key)
        defer {
            if let previousValue {
                UserDefaults.standard.set(previousValue, forKey: key)
            } else {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }

        let appController = makeTokyoAppController()
        let viewModel = StarMapViewModel(appController: appController)

        // StarMapViewModel は Observation へ移行したため、Combine の購読ではなく値をポーリングで待つ。
        viewModel.activatePresentationIfNeeded()
        await waitUntil(timeout: 5) { !viewModel.starField.isEmpty }
        let initialCount = viewModel.starField.count
        XCTAssertGreaterThan(initialCount, 0)

        viewModel.setStarDisplayDensity(.small)

        await waitUntil(timeout: 5) { viewModel.starField.count < initialCount }
    }

    func test_StarMapViewModel_initialPose_usesResetAltitude() {
        let appController = makeTokyoAppController()
        let viewModel = StarMapViewModel(appController: appController)
        let size = CGSize(width: 860, height: 620)

        viewModel.viewAzimuth = 123
        viewModel.viewAltitude = 10
        viewModel.viewRoll = 25
        viewModel.updateCanvasSize(size)
        viewModel.prepareForStarMapPresentation()
        viewModel.applyInitialPoseIfNeeded()

        XCTAssertEqual(viewModel.viewAzimuth, 0)
        XCTAssertEqual(viewModel.viewAltitude, StarMapLayout.resetAltitude, accuracy: 0.001)
        XCTAssertEqual(viewModel.viewRoll, 0, accuracy: 0.001)
    }

    func test_StarMapViewModel_prepareForStarMapPresentation_onlyAppliesInitialPoseOnce() {
        let appController = makeTokyoAppController()
        let viewModel = StarMapViewModel(appController: appController)
        let size = CGSize(width: 860, height: 620)

        viewModel.updateCanvasSize(size)
        viewModel.prepareForStarMapPresentation()
        viewModel.applyInitialPoseIfNeeded()
        viewModel.viewAzimuth = 148
        viewModel.viewAltitude = 33
        viewModel.viewRoll = 5

        viewModel.prepareForStarMapPresentation()
        viewModel.applyInitialPoseIfNeeded()

        XCTAssertEqual(viewModel.viewAzimuth, 148, accuracy: 0.001)
        XCTAssertEqual(viewModel.viewAltitude, 33, accuracy: 0.001)
        XCTAssertEqual(viewModel.viewRoll, 5, accuracy: 0.001)
    }

    func test_StarMapViewModel_activatePresentationIfNeeded_syncsOnlyOnFirstActivation() {
        let appController = makeTokyoAppController()
        let viewModel = StarMapViewModel(appController: appController)
        let timeZone = appController.locationController.selectedTimeZone
        let calendar = observationCalendar(for: timeZone)
        let firstReferenceDate = calendar.date(from: DateComponents(
            year: 2026,
            month: 4,
            day: 10,
            hour: 21,
            minute: 15
        ))!
        let secondReferenceDate = calendar.date(from: DateComponents(
            year: 2026,
            month: 4,
            day: 11,
            hour: 23,
            minute: 45
        ))!

        appController.selectedDate = ObservationTimeZone.startOfDay(
            for: firstReferenceDate,
            timeZone: timeZone
        )
        viewModel.activatePresentationIfNeeded(referenceDate: firstReferenceDate)
        let firstDisplayDate = viewModel.displayDate

        viewModel.displayDate = secondReferenceDate
        viewModel.activatePresentationIfNeeded(referenceDate: secondReferenceDate)

        XCTAssertEqual(firstDisplayDate, firstReferenceDate)
        XCTAssertEqual(viewModel.displayDate, secondReferenceDate)
    }

    func test_StarMapViewModel_resetToNorth_usesResetAltitude() {
        let appController = makeTokyoAppController()
        let viewModel = StarMapViewModel(appController: appController)

        viewModel.viewAzimuth = 180
        viewModel.viewAltitude = 60
        viewModel.viewRoll = -40
        viewModel.resetToNorth()

        XCTAssertEqual(viewModel.viewAzimuth, 0)
        XCTAssertEqual(viewModel.viewAltitude, StarMapLayout.resetAltitude, accuracy: 0.001)
        XCTAssertEqual(viewModel.viewRoll, 0, accuracy: 0.001)
    }

    func test_StarMapViewModel_resetToNow_updatesObservationDateAndDisplayDate() {
        let appController = makeTokyoAppController()
        let viewModel = StarMapViewModel(appController: appController)
        let timeZone = appController.locationController.selectedTimeZone
        let calendar = observationCalendar(for: timeZone)
        let previousDate = calendar.date(from: DateComponents(year: 2026, month: 8, day: 12))!
        let referenceDate = calendar.date(from: DateComponents(
            year: 2025,
            month: 1,
            day: 1,
            hour: 21,
            minute: 7
        ))!

        appController.selectedDate = previousDate
        viewModel.syncWithSelectedDate(referenceDate: previousDate)

        viewModel.resetToNow(referenceDate: referenceDate)

        let selectedComponents = calendar.dateComponents([.year, .month, .day], from: appController.selectedDate)
        let displayComponents = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: viewModel.displayDate)

        XCTAssertEqual(selectedComponents.year, 2025)
        XCTAssertEqual(selectedComponents.month, 1)
        XCTAssertEqual(selectedComponents.day, 1)
        XCTAssertEqual(displayComponents.year, 2025)
        XCTAssertEqual(displayComponents.month, 1)
        XCTAssertEqual(displayComponents.day, 1)
        XCTAssertEqual(displayComponents.hour, 21)
        XCTAssertEqual(displayComponents.minute, 7)
    }

    func test_StarMapViewModel_displayDate_updatesTimeSliderMinutes() {
        let appController = makeTokyoAppController()
        let viewModel = StarMapViewModel(appController: appController)
        let calendar = observationCalendar(for: appController.locationController.selectedTimeZone)
        let targetDate = calendar.date(from: DateComponents(
            year: 2026,
            month: 4,
            day: 10,
            hour: 22,
            minute: 45
        ))!

        viewModel.displayDate = targetDate

        let realMinutes = 22 * 60 + 45
        var expectedOffset = Double(realMinutes) - viewModel.nightStartMinutes
        if expectedOffset < 0 { expectedOffset += 1_440 }
        expectedOffset = max(0, min(viewModel.nightDurationMinutes, expectedOffset))

        XCTAssertEqual(viewModel.timeSliderMinutes, expectedOffset, accuracy: 0.001)
        XCTAssertEqual(viewModel.displayTimeString, "22:45")
    }

    func test_StarMapViewModel_setTimeSliderMinutes_updatesDisplayDateKeepingDate() {
        let appController = makeTokyoAppController()
        let viewModel = StarMapViewModel(appController: appController)
        let calendar = observationCalendar(for: appController.locationController.selectedTimeZone)
        let baseDate = calendar.date(from: DateComponents(
            year: 2026,
            month: 4,
            day: 10,
            hour: 21,
            minute: 15
        ))!
        appController.selectedDate = baseDate
        viewModel.displayDate = baseDate

        let sliderOffset = min(120.0, viewModel.nightDurationMinutes)
        viewModel.setTimeSliderMinutes(sliderOffset)

        let components = calendar.dateComponents(
            [.year, .month, .day, .hour, .minute],
            from: viewModel.displayDate
        )
        let expectedRealMinutes = (viewModel.nightStartMinutes + sliderOffset)
            .truncatingRemainder(dividingBy: 1_440)
        XCTAssertEqual(components.year, 2026)
        XCTAssertEqual(components.month, 4)
        XCTAssertEqual(components.day, 10)
        XCTAssertEqual(components.hour, Int(expectedRealMinutes) / 60)
        XCTAssertEqual(components.minute, Int(expectedRealMinutes) % 60)
        XCTAssertEqual(viewModel.timeSliderMinutes, sliderOffset, accuracy: 0.001)
    }

    func test_StarMapViewModel_timeSliderInteraction_commitsFinalDateOnEnd() {
        let appController = makeTokyoAppController()
        let viewModel = StarMapViewModel(appController: appController)
        let calendar = observationCalendar(for: appController.locationController.selectedTimeZone)
        let baseDate = calendar.date(from: DateComponents(
            year: 2026,
            month: 4,
            day: 10,
            hour: 20,
            minute: 0
        ))!
        appController.selectedDate = baseDate
        viewModel.displayDate = baseDate

        viewModel.beginTimeSliderInteraction()
        viewModel.setTimeSliderMinutes(90)

        XCTAssertTrue(viewModel.isTimeSliderScrubbing)
        XCTAssertEqual(viewModel.timeSliderMinutes, 90, accuracy: 0.001)

        viewModel.endTimeSliderInteraction()

        let components = calendar.dateComponents(
            [.year, .month, .day, .hour, .minute],
            from: viewModel.displayDate
        )
        let expectedRealMinutes = (viewModel.nightStartMinutes + 90)
            .truncatingRemainder(dividingBy: 1_440)
        XCTAssertEqual(components.year, 2026)
        XCTAssertEqual(components.month, 4)
        XCTAssertEqual(components.day, 10)
        XCTAssertEqual(components.hour, Int(expectedRealMinutes) / 60)
        XCTAssertEqual(components.minute, Int(expectedRealMinutes) % 60)
        XCTAssertFalse(viewModel.isTimeSliderScrubbing)
    }

    func test_StarMapViewModel_finalizeTransientInteractionState_commitsPendingSliderDate() {
        let appController = makeTokyoAppController()
        let viewModel = StarMapViewModel(appController: appController)
        let calendar = observationCalendar(for: appController.locationController.selectedTimeZone)
        let baseDate = calendar.date(from: DateComponents(
            year: 2026,
            month: 4,
            day: 10,
            hour: 20,
            minute: 0
        ))!
        appController.selectedDate = baseDate
        viewModel.displayDate = baseDate

        viewModel.beginTimeSliderInteraction()
        viewModel.setTimeSliderMinutes(120)
        viewModel.finalizeTransientInteractionState()

        let components = calendar.dateComponents(
            [.year, .month, .day, .hour, .minute],
            from: viewModel.displayDate
        )
        let expectedRealMinutes = (viewModel.nightStartMinutes + 120)
            .truncatingRemainder(dividingBy: 1_440)
        XCTAssertEqual(components.year, 2026)
        XCTAssertEqual(components.month, 4)
        XCTAssertEqual(components.day, 10)
        XCTAssertEqual(components.hour, Int(expectedRealMinutes) / 60)
        XCTAssertEqual(components.minute, Int(expectedRealMinutes) % 60)
        XCTAssertFalse(viewModel.isTimeSliderScrubbing)
    }

    func test_StarMapViewModel_selectedDateChange_discardsPendingTimeSliderCommit() async {
        let appController = makeTokyoAppController()
        let viewModel = StarMapViewModel(
            appController: appController,
            computationDependency: makeStaticComputationDependency()
        )
        let timeZone = appController.locationController.selectedTimeZone
        let calendar = observationCalendar(for: timeZone)
        let currentDate = calendar.date(from: DateComponents(year: 2026, month: 8, day: 12))!
        let nextDate = calendar.date(from: DateComponents(year: 2026, month: 8, day: 13))!
        let referenceDate = calendar.date(from: DateComponents(
            year: 2025,
            month: 1,
            day: 1,
            hour: 21,
            minute: 0
        ))!

        appController.selectedDate = currentDate
        viewModel.syncWithSelectedDate(referenceDate: referenceDate)
        viewModel.beginTimeSliderInteraction()
        viewModel.setTimeSliderMinutes(90)

        appController.selectedDate = nextDate

        await waitUntil(timeout: 1.0) {
            StarMapDateLogic.observationDate(
                for: viewModel.displayDate,
                timeZone: timeZone,
                nightStartMinutes: viewModel.nightStartMinutes
            ) == nextDate
        }

        try? await Task.sleep(nanoseconds: 120_000_000)

        let observationDate = StarMapDateLogic.observationDate(
            for: viewModel.displayDate,
            timeZone: timeZone,
            nightStartMinutes: viewModel.nightStartMinutes
        )
        XCTAssertEqual(observationDate, nextDate)
    }

    func test_StarMapDateLogic_nightRange_returnsFullDayDuringPolarNight() {
        let timeZone = TimeZone(identifier: "Europe/Oslo")!
        let calendar = observationCalendar(for: timeZone)
        let date = calendar.date(from: DateComponents(year: 2026, month: 12, day: 21))!
        let referenceDate = calendar.date(from: DateComponents(
            year: 2026,
            month: 12,
            day: 21,
            hour: 21,
            minute: 0
        ))!
        let range = StarMapDateLogic.nightRange(
            for: date,
            location: CLLocationCoordinate2D(latitude: 78.2232, longitude: 15.6469),
            timeZone: timeZone,
            referenceDate: referenceDate,
            fallback: .init(startMinutes: 18 * 60, durationMinutes: 600)
        )

        XCTAssertEqual(range.startMinutes, 12 * 60, accuracy: 1)
        XCTAssertEqual(range.durationMinutes, 1_440, accuracy: 1)
    }

    func test_StarMapDateLogic_maxSelectableNightOffset_capsFullDayRange() {
        XCTAssertEqual(
            StarMapDateLogic.maxSelectableNightOffset(nightDurationMinutes: 1_440),
            1_439,
            accuracy: 0.001
        )
        XCTAssertEqual(
            StarMapDateLogic.maxSelectableNightOffset(nightDurationMinutes: 600),
            600,
            accuracy: 0.001
        )
    }

    func test_StarMapDateLogic_nightRange_returnsZeroDurationWhenNoCivilDarkness() {
        let timeZone = TimeZone(identifier: "Europe/Oslo")!
        let calendar = observationCalendar(for: timeZone)
        let date = calendar.date(from: DateComponents(year: 2026, month: 6, day: 21))!
        let referenceDate = calendar.date(from: DateComponents(
            year: 2026,
            month: 6,
            day: 21,
            hour: 23,
            minute: 0
        ))!
        let range = StarMapDateLogic.nightRange(
            for: date,
            location: CLLocationCoordinate2D(latitude: 78.2232, longitude: 15.6469),
            timeZone: timeZone,
            referenceDate: referenceDate,
            fallback: .init(startMinutes: 18 * 60, durationMinutes: 600)
        )

        XCTAssertEqual(range.startMinutes, 23 * 60, accuracy: 1)
        XCTAssertEqual(range.durationMinutes, 0, accuracy: 0.1)
    }

    func test_StarMapViewModel_syncWithSelectedDate_snapsDaytimeToSelectedEvening() throws {
        let appController = makeTokyoAppController()
        let viewModel = StarMapViewModel(appController: appController)
        let calendar = observationCalendar(for: appController.locationController.selectedTimeZone)
        let selectedDate = calendar.date(from: DateComponents(year: 2026, month: 8, day: 12))!
        let referenceDate = calendar.date(from: DateComponents(
            year: 2025,
            month: 1,
            day: 1,
            hour: 6,
            minute: 7
        ))!

        appController.selectedDate = selectedDate
        viewModel.syncWithSelectedDate(referenceDate: referenceDate)

        let twilight = try XCTUnwrap(
            MilkyWayCalculator.findSunsetSunriseMinutes(
                date: selectedDate,
                location: appController.locationController.selectedLocation,
                timeZone: appController.locationController.selectedTimeZone
            )
        )
        let components = calendar.dateComponents(
            [.year, .month, .day, .hour, .minute],
            from: viewModel.displayDate
        )
        XCTAssertEqual(components.year, 2026)
        XCTAssertEqual(components.month, 8)
        XCTAssertEqual(components.day, 12)
        XCTAssertEqual(components.hour, Int(twilight.sunsetMinutes) / 60)
        XCTAssertEqual(components.minute, Int(twilight.sunsetMinutes) % 60)
        XCTAssertEqual(viewModel.timeSliderMinutes, 0, accuracy: 0.001)
    }

    func test_StarMapViewModel_syncWithSelectedDate_keepsCurrentTimeDuringNight() {
        let appController = makeTokyoAppController()
        let viewModel = StarMapViewModel(appController: appController)
        let calendar = observationCalendar(for: appController.locationController.selectedTimeZone)
        let selectedDate = calendar.date(from: DateComponents(year: 2026, month: 8, day: 12))!
        let referenceDate = calendar.date(from: DateComponents(
            year: 2025,
            month: 1,
            day: 1,
            hour: 21,
            minute: 7
        ))!

        appController.selectedDate = selectedDate
        viewModel.syncWithSelectedDate(referenceDate: referenceDate)

        let components = calendar.dateComponents(
            [.year, .month, .day, .hour, .minute],
            from: viewModel.displayDate
        )
        XCTAssertEqual(components.year, 2026)
        XCTAssertEqual(components.month, 8)
        XCTAssertEqual(components.day, 12)
        XCTAssertEqual(components.hour, 21)
        XCTAssertEqual(components.minute, 7)
        let realMinutes = 21 * 60 + 7
        var expectedOffset = Double(realMinutes) - viewModel.nightStartMinutes
        if expectedOffset < 0 { expectedOffset += 1_440 }
        expectedOffset = max(0, min(viewModel.nightDurationMinutes, expectedOffset))
        XCTAssertEqual(viewModel.timeSliderMinutes, expectedOffset, accuracy: 0.001)
    }

    func test_StarMapViewModel_syncWithSelectedDate_movesAfterMidnightIntoNextDay() {
        let appController = makeTokyoAppController()
        let viewModel = StarMapViewModel(appController: appController)
        let calendar = observationCalendar(for: appController.locationController.selectedTimeZone)
        let selectedDate = calendar.date(from: DateComponents(year: 2026, month: 8, day: 12))!
        let referenceDate = calendar.date(from: DateComponents(
            year: 2025,
            month: 1,
            day: 1,
            hour: 2,
            minute: 7
        ))!

        appController.selectedDate = selectedDate
        viewModel.syncWithSelectedDate(referenceDate: referenceDate)

        let components = calendar.dateComponents(
            [.year, .month, .day, .hour, .minute],
            from: viewModel.displayDate
        )
        XCTAssertEqual(components.year, 2026)
        XCTAssertEqual(components.month, 8)
        XCTAssertEqual(components.day, 13)
        XCTAssertEqual(components.hour, 2)
        XCTAssertEqual(components.minute, 7)
    }

    func test_StarMapViewModel_setTimeSliderMinutes_keepsObservationNightAcrossMidnight() {
        let appController = makeTokyoAppController()
        let viewModel = StarMapViewModel(appController: appController)
        let calendar = observationCalendar(for: appController.locationController.selectedTimeZone)
        let selectedDate = calendar.date(from: DateComponents(year: 2026, month: 8, day: 12))!
        let referenceDate = calendar.date(from: DateComponents(
            year: 2025,
            month: 1,
            day: 1,
            hour: 2,
            minute: 7
        ))!

        appController.selectedDate = selectedDate
        viewModel.syncWithSelectedDate(referenceDate: referenceDate)
        viewModel.setTimeSliderMinutes(0)

        let twilight = MilkyWayCalculator.findSunsetSunriseMinutes(
            date: selectedDate,
            location: appController.locationController.selectedLocation,
            timeZone: appController.locationController.selectedTimeZone
        )
        let components = calendar.dateComponents(
            [.year, .month, .day, .hour, .minute],
            from: viewModel.displayDate
        )

        XCTAssertEqual(components.year, 2026)
        XCTAssertEqual(components.month, 8)
        XCTAssertEqual(components.day, 12)
        XCTAssertEqual(components.hour, Int((twilight?.sunsetMinutes ?? 0)) / 60)
        XCTAssertEqual(components.minute, Int((twilight?.sunsetMinutes ?? 0)) % 60)
    }

    func test_StarMapViewModel_setTimeSliderMinutes_clampsPolarNightEndpoint() {
        let storage = InMemoryLocationStorage()
        storage.latitude = 78.2232
        storage.longitude = 15.6469
        storage.name = "ロングイェールビーン"
        storage.timeZoneIdentifier = "Europe/Oslo"

        let locationController = LocationController(
            storage: storage,
            searchService: NoopLocationSearchService(),
            locationNameResolver: FixedLocationNameResolver(
                resolvedName: "ロングイェールビーン",
                timeZoneIdentifier: "Europe/Oslo"
            )
        )
        let appController = AppController(
            locationController: locationController,
            calculationService: MockNightCalculationService()
        )
        let viewModel = StarMapViewModel(
            appController: appController,
            computationDependency: makeStaticComputationDependency()
        )
        let timeZone = TimeZone(identifier: "Europe/Oslo")!
        let calendar = observationCalendar(for: timeZone)
        let selectedDate = calendar.date(from: DateComponents(year: 2026, month: 12, day: 21))!
        let referenceDate = calendar.date(from: DateComponents(
            year: 2026,
            month: 12,
            day: 21,
            hour: 21,
            minute: 0
        ))!

        appController.selectedDate = selectedDate
        viewModel.syncWithSelectedDate(referenceDate: referenceDate)
        viewModel.setTimeSliderMinutes(1_440)

        let components = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: viewModel.displayDate)
        XCTAssertEqual(viewModel.nightDurationMinutes, 1_440, accuracy: 1)
        XCTAssertEqual(viewModel.timeSliderMaximumMinutes, 1_439, accuracy: 0.001)
        XCTAssertEqual(viewModel.timeSliderMinutes, 1_439, accuracy: 0.001)
        XCTAssertEqual(components.year, 2026)
        XCTAssertEqual(components.month, 12)
        XCTAssertEqual(components.day, 22)
        XCTAssertEqual(components.hour, 11)
        XCTAssertEqual(components.minute, 59)
    }

    func test_StarMapViewModel_updatesTimeSliderWhenTimeZoneChanges() async {
        let storage = InMemoryLocationStorage()
        storage.latitude = 35.6762
        storage.longitude = 139.6503
        storage.name = "東京"
        storage.timeZoneIdentifier = "Asia/Tokyo"

        let locationController = LocationController(
            storage: storage,
            searchService: NoopLocationSearchService(),
            locationNameResolver: FixedLocationNameResolver(
                resolvedName: "ロサンゼルス",
                timeZoneIdentifier: "America/Los_Angeles"
            )
        )
        let appController = AppController(
            locationController: locationController,
            calculationService: MockNightCalculationService()
        )
        let viewModel = StarMapViewModel(appController: appController)
        var utcCalendar = Calendar(identifier: .gregorian)
        utcCalendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        let displayDate = utcCalendar.date(from: DateComponents(
            year: 2026,
            month: 8,
            day: 12,
            hour: 4,
            minute: 0
        ))!

        viewModel.displayDate = displayDate
        let initialTimeSliderMinutes = viewModel.timeSliderMinutes

        locationController.selectCoordinate(
            CLLocationCoordinate2D(latitude: 34.0522, longitude: -118.2437)
        )

        await waitUntil(timeout: 2.0) {
            locationController.selectedTimeZone.identifier == "America/Los_Angeles"
                && abs(viewModel.timeSliderMinutes - initialTimeSliderMinutes) > 0.5
        }

        let expectedRealMinutes = StarMapDateLogic.clockMinutes(
            for: displayDate,
            timeZone: locationController.selectedTimeZone
        )
        let expectedOffset = StarMapDateLogic.realMinutesToNightOffset(
            expectedRealMinutes,
            nightStartMinutes: viewModel.nightStartMinutes,
            nightDurationMinutes: viewModel.nightDurationMinutes
        )

        XCTAssertEqual(locationController.selectedTimeZone.identifier, "America/Los_Angeles")
        XCTAssertEqual(viewModel.timeSliderMinutes, expectedOffset, accuracy: 0.001)
    }

    func test_StarMapViewModel_timeZoneChange_reanchorsDisplayDateToObservationNight() async {
        let storage = InMemoryLocationStorage()
        storage.latitude = 35.6762
        storage.longitude = 139.6503
        storage.name = "東京"
        storage.timeZoneIdentifier = "Asia/Tokyo"

        let locationController = LocationController(
            storage: storage,
            searchService: NoopLocationSearchService(),
            locationNameResolver: FixedLocationNameResolver(
                resolvedName: "ロサンゼルス",
                timeZoneIdentifier: "America/Los_Angeles"
            )
        )
        let appController = AppController(
            locationController: locationController,
            calculationService: MockNightCalculationService()
        )
        let viewModel = StarMapViewModel(appController: appController)
        let tokyo = TestTimeZones.tokyo
        let losAngeles = TimeZone(identifier: "America/Los_Angeles")!
        let tokyoCalendar = ObservationTimeZone.gregorianCalendar(timeZone: tokyo)
        var utcCalendar = Calendar(identifier: .gregorian)
        utcCalendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .current

        appController.selectedDate = tokyoCalendar.date(from: DateComponents(
            year: 2026,
            month: 8,
            day: 12
        ))!
        let initialDisplayDate = utcCalendar.date(from: DateComponents(
            year: 2026,
            month: 8,
            day: 12,
            hour: 4,
            minute: 0
        ))!
        viewModel.displayDate = initialDisplayDate

        locationController.selectCoordinate(
            CLLocationCoordinate2D(latitude: 34.0522, longitude: -118.2437)
        )

        let expectedDate = StarMapDateLogic.resolvedPresentationDate(
            for: appController.selectedDate,
            referenceDate: initialDisplayDate,
            location: CLLocationCoordinate2D(latitude: 34.0522, longitude: -118.2437),
            timeZone: losAngeles
        )

        // VM の再同期は購読経由で非同期に走るため、VM 自身の状態を待つ。
        await waitUntil(timeout: 2.0) {
            viewModel.displayDate == expectedDate
        }

        XCTAssertEqual(locationController.selectedTimeZone.identifier, losAngeles.identifier)
        XCTAssertEqual(viewModel.displayDate, expectedDate)
    }

    func test_StarMapViewModel_setObservationDate_preservesDisplayedNightTime() {
        let appController = makeTokyoAppController()
        let viewModel = StarMapViewModel(appController: appController)
        let tokyo = TestTimeZones.tokyo
        let calendar = ObservationTimeZone.gregorianCalendar(timeZone: tokyo)

        let selectedDate = calendar.date(from: DateComponents(year: 2026, month: 8, day: 12))!
        let nextDate = calendar.date(from: DateComponents(year: 2026, month: 8, day: 13))!
        let referenceDate = calendar.date(from: DateComponents(
            year: 2025,
            month: 1,
            day: 1,
            hour: 21,
            minute: 7
        ))!

        appController.selectedDate = selectedDate
        viewModel.syncWithSelectedDate(referenceDate: referenceDate)
        viewModel.setObservationDate(nextDate)

        let displayComponents = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: viewModel.displayDate)
        let selectedComponents = calendar.dateComponents([.year, .month, .day], from: appController.selectedDate)

        XCTAssertEqual(selectedComponents.year, 2026)
        XCTAssertEqual(selectedComponents.month, 8)
        XCTAssertEqual(selectedComponents.day, 13)
        XCTAssertEqual(displayComponents.year, 2026)
        XCTAssertEqual(displayComponents.month, 8)
        XCTAssertEqual(displayComponents.day, 13)
        XCTAssertEqual(displayComponents.hour, 21)
        XCTAssertEqual(displayComponents.minute, 7)
    }

    func test_StarMapViewModel_locationChange_clearsTerrainAndIgnoresStaleFetch() async {
        let appController = makeTokyoAppController()
        let losAngeles = CLLocationCoordinate2D(latitude: 34.0522, longitude: -118.2437)
        let sanFrancisco = CLLocationCoordinate2D(latitude: 37.7749, longitude: -122.4194)
        let terrainDependency = StarMapTerrainDependency(
            fetchProfile: { latitude, longitude in
                switch (latitude, longitude) {
                case (34.0522, -118.2437):
                    try? await Task.sleep(nanoseconds: 150_000_000)
                    return TerrainProfile(horizonAngles: Array(repeating: 2, count: 72))
                case (37.7749, -122.4194):
                    try? await Task.sleep(nanoseconds: 20_000_000)
                    return TerrainProfile(horizonAngles: Array(repeating: 3, count: 72))
                default:
                    try? await Task.sleep(nanoseconds: 20_000_000)
                    return TerrainProfile(horizonAngles: Array(repeating: 1, count: 72))
                }
            }
        )
        let viewModel = StarMapViewModel(
            appController: appController,
            terrainDependency: terrainDependency,
            computationDependency: makeStaticComputationDependency()
        )
        viewModel.activatePresentationIfNeeded()

        await waitUntil(timeout: 1.0) {
            viewModel.terrainProfile?.horizonAngles.first == 1
        }

        appController.locationController.selectCoordinate(losAngeles)

        await waitUntil(timeout: 1.0) {
            viewModel.terrainProfile == nil
        }

        appController.locationController.selectCoordinate(sanFrancisco)

        await waitUntil(timeout: 1.0) {
            viewModel.terrainProfile?.horizonAngles.first == 3
        }

        try? await Task.sleep(nanoseconds: 220_000_000)

        XCTAssertEqual(viewModel.terrainProfile?.horizonAngles.first, 3)
    }

    func test_StarMapViewModel_terrainFetchState_reflectsLoadingAndResult() async {
        let appController = makeTokyoAppController()
        let losAngeles = CLLocationCoordinate2D(latitude: 34.0522, longitude: -118.2437)
        let terrainDependency = StarMapTerrainDependency(
            fetchProfile: { latitude, longitude in
                if latitude == losAngeles.latitude && longitude == losAngeles.longitude {
                    try? await Task.sleep(nanoseconds: 120_000_000)
                    return nil
                }
                try? await Task.sleep(nanoseconds: 20_000_000)
                return TerrainProfile(horizonAngles: Array(repeating: 1, count: 72))
            }
        )

        let viewModel = StarMapViewModel(
            appController: appController,
            terrainDependency: terrainDependency,
            computationDependency: makeStaticComputationDependency()
        )
        viewModel.activatePresentationIfNeeded()

        await waitUntil(timeout: 1.0) {
            viewModel.terrainFetchState == .available
                && viewModel.terrainProfile?.horizonAngles.first == 1
        }

        appController.locationController.selectCoordinate(losAngeles)

        await waitUntil(timeout: 1.0) {
            viewModel.terrainFetchState == .loading
                && viewModel.terrainProfile == nil
        }

        await waitUntil(timeout: 1.0) {
            viewModel.terrainFetchState == .unavailable
                && viewModel.terrainProfile == nil
        }
    }

    func test_StarMapViewModel_setObservationDate_triggersNightRecalculation() async {
        let calculationService = MockNightCalculationService()
        let storage = InMemoryLocationStorage()
        storage.latitude = 35.6762
        storage.longitude = 139.6503
        storage.name = "東京"
        storage.timeZoneIdentifier = "Asia/Tokyo"
        let locationController = LocationController(
            storage: storage,
            searchService: NoopLocationSearchService(),
            locationNameResolver: FixedLocationNameResolver(
                resolvedName: "東京",
                timeZoneIdentifier: "Asia/Tokyo"
            )
        )
        let appController = AppController(
            locationController: locationController,
            calculationService: calculationService
        )
        let viewModel = StarMapViewModel(appController: appController)
        let tokyo = TestTimeZones.tokyo
        let calendar = ObservationTimeZone.gregorianCalendar(timeZone: tokyo)
        let nextDate = calendar.date(from: DateComponents(year: 2026, month: 8, day: 13))!

        viewModel.setObservationDate(nextDate)

        await waitUntil {
            appController.selectedDate == nextDate
        }

        for _ in 0..<30 {
            let nightCalls = await calculationService.getNightSummaryCallCount()
            if nightCalls > 0 {
                break
            }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }

        let nightCallCount = await calculationService.getNightSummaryCallCount()
        XCTAssertGreaterThanOrEqual(nightCallCount, 1)
    }

    func test_StarMapViewModel_terrainCacheKey_roundsCoordinatesConsistently() {
        XCTAssertEqual(
            StarMapViewModel.terrainCacheKey(latitude: 35.1234, longitude: 139.5678),
            "35.123,139.568"
        )
        XCTAssertEqual(
            StarMapViewModel.terrainCacheKey(latitude: -35.1251, longitude: -139.5651),
            "-35.125,-139.565"
        )
    }

    func test_ConstellationData_containsAll88IAUConstellationsIncludingSouthernSky() {
        XCTAssertEqual(ConstellationData.constellations.count, 88)

        let englishNames = Set(ConstellationData.constellations.map(\.englishName))
        XCTAssertEqual(englishNames.count, 88)

        ["Crux", "Centaurus", "Carina", "Musca", "Pavo", "Tucana", "Indus", "Octans"].forEach {
            XCTAssertTrue(englishNames.contains($0), "\($0) が星座カタログに含まれていません")
        }
    }

    func test_ConstellationData_englishDisplayName_normalizesPreferredLabels() {
        let displayNames = Dictionary(
            uniqueKeysWithValues: ConstellationData.constellations.map { ($0.englishName, $0.englishDisplayName) }
        )

        XCTAssertEqual(displayNames["Boötes"], "Bootes")
        XCTAssertEqual(displayNames["Corona Austrina"], "Corona Australis")
        XCTAssertEqual(displayNames["Serpens Caput"], "Serpens")
    }

    func test_ConstellationEntry_resolvedDisplayName_normalizesTranslatedEnglishLabels() {
        let entry = ConstellationEntry(
            japaneseName: "うしかい座",
            englishName: "Boötes",
            centerRA: 0,
            centerDec: 0,
            segments: []
        )

        XCTAssertEqual(
            entry.resolvedDisplayName(localizedJapaneseName: "Boötes", preferredLanguage: "en"),
            "Bootes"
        )
        XCTAssertEqual(
            entry.resolvedDisplayName(localizedJapaneseName: "うしかい座", preferredLanguage: "en"),
            "Bootes"
        )
        XCTAssertEqual(
            entry.resolvedDisplayName(localizedJapaneseName: "うしかい座", preferredLanguage: "ja"),
            "うしかい座"
        )
    }

    func test_ConstellationData_segmentsStayWithinValidEquatorialCoordinateRanges() {
        for constellation in ConstellationData.constellations {
            XCTAssertFalse(constellation.segments.isEmpty, "\(constellation.englishName) に星座線がありません")
            XCTAssertTrue((0...360).contains(constellation.centerRA), "\(constellation.englishName) の中心RAが不正です")
            XCTAssertTrue((-90...90).contains(constellation.centerDec), "\(constellation.englishName) の中心Decが不正です")

            for segment in constellation.segments {
                XCTAssertTrue((0...360).contains(segment.ra1), "\(constellation.englishName) の ra1 が不正です")
                XCTAssertTrue((0...360).contains(segment.ra2), "\(constellation.englishName) の ra2 が不正です")
                XCTAssertTrue((-90...90).contains(segment.dec1), "\(constellation.englishName) の dec1 が不正です")
                XCTAssertTrue((-90...90).contains(segment.dec2), "\(constellation.englishName) の dec2 が不正です")
            }
        }
    }

    func test_StarMapComputation_southernLatitudeShowsMajorSouthernConstellationLabels() {
        let snapshot = StarMapComputation.compute(
            latitude: -45,
            longitude: 0,
            julianDate: 2_461_041.5,
            localSiderealTime: 186,
            activeMeteorShowers: [],
            starDisplayDensity: .small
        )

        let visibleLabelNames = Set(snapshot.constellationLabels.map(\.name))
        let expectedVisibleLabels = ["Crux", "Centaurus", "Carina", "Musca", "Triangulum Australe"]
            .compactMap { englishName in
                ConstellationData.constellations.first(where: { $0.englishName == englishName })?.localizedName
            }

        expectedVisibleLabels.forEach {
            XCTAssertTrue(visibleLabelNames.contains($0), "\($0) が南半球スナップショットに表示されていません")
        }
        XCTAssertGreaterThan(snapshot.constellationLines.count, 20)
    }

    func test_StarMapCanvasView_optimizedConstellationLabelPlacements_avoidsOverlaps() {
        let candidates = [
            ConstellationLabelCandidate(
                name: "みなみじゅうじ座",
                anchor: CGPoint(x: 150, y: 100),
                priority: 40
            ),
            ConstellationLabelCandidate(
                name: "ケンタウルス座",
                anchor: CGPoint(x: 154, y: 104),
                priority: 39
            ),
            ConstellationLabelCandidate(
                name: "りゅうこつ座",
                anchor: CGPoint(x: 158, y: 108),
                priority: 38
            )
        ]

        let placements = ConstellationLabelLayoutEngine.optimizedPlacements(
            candidates: candidates,
            canvasSize: CGSize(width: 320, height: 220)
        )

        XCTAssertEqual(placements.count, candidates.count)
        for index in placements.indices {
            for otherIndex in placements.indices where otherIndex > index {
                XCTAssertFalse(
                    placements[index].bounds.insetBy(dx: -4, dy: -2)
                        .intersects(placements[otherIndex].bounds.insetBy(dx: -4, dy: -2)),
                    "星座ラベルが重なっています: \(placements[index].name) / \(placements[otherIndex].name)"
                )
            }
        }
    }

    func test_StarMapCanvasView_optimizedConstellationLabelPlacements_skipsLowerPriorityWhenSpaceRunsOut() {
        let primaryLabel = "みなみのかんむり座"
        let secondaryLabel = "みなみのさんかく座"
        let primarySize = ConstellationLabelLayoutEngine.estimateLabelSize(text: primaryLabel)
        let secondarySize = ConstellationLabelLayoutEngine.estimateLabelSize(text: secondaryLabel)
        let canvasSize = CGSize(
            width: max(primarySize.width, secondarySize.width) + 12,
            height: max(primarySize.height, secondarySize.height) + 12
        )
        let anchor = CGPoint(x: canvasSize.width / 2, y: canvasSize.height / 2)

        let placements = ConstellationLabelLayoutEngine.optimizedPlacements(
            candidates: [
                ConstellationLabelCandidate(
                    name: primaryLabel,
                    anchor: anchor,
                    priority: 30
                ),
                ConstellationLabelCandidate(
                    name: secondaryLabel,
                    anchor: anchor,
                    priority: 10
                )
            ],
            canvasSize: canvasSize
        )

        XCTAssertEqual(placements.map(\.name), [primaryLabel])
    }

    func test_StarMapCanvasView_optimizedConstellationLabelPlacements_clampsIntoCanvasBounds() throws {
        let placements = ConstellationLabelLayoutEngine.optimizedPlacements(
            candidates: [
                ConstellationLabelCandidate(
                    name: "Corona Australis",
                    anchor: CGPoint(x: 6, y: 6),
                    priority: 20
                )
            ],
            canvasSize: CGSize(width: 240, height: 160)
        )

        let placement = try XCTUnwrap(placements.first)
        XCTAssertGreaterThanOrEqual(placement.bounds.minX, 0)
        XCTAssertGreaterThanOrEqual(placement.bounds.minY, 0)
        XCTAssertLessThanOrEqual(placement.bounds.maxX, 240)
        XCTAssertLessThanOrEqual(placement.bounds.maxY, 160)
    }

    func test_StarMapCanvasView_optimizedConstellationLabelPlacements_respectsReservedBottomInset() throws {
        let placements = ConstellationLabelLayoutEngine.optimizedPlacements(
            candidates: [
                ConstellationLabelCandidate(
                    name: "みなみのうお座",
                    anchor: CGPoint(x: 120, y: 150),
                    priority: 20
                )
            ],
            canvasSize: CGSize(width: 240, height: 180),
            reservedBottomInset: 44
        )

        let placement = try XCTUnwrap(placements.first)
        XCTAssertLessThanOrEqual(placement.bounds.maxY, 180 - 44)
    }

    // MARK: - 日付変更後の「現在」

    private func makeTokyoAfterMidnightReference() -> (calendar: Calendar, today: Date, previousDay: Date, now: Date) {
        let calendar = observationCalendar(for: TestTimeZones.tokyo)
        let today = calendar.date(from: DateComponents(year: 2026, month: 1, day: 2))!
        let previousDay = calendar.date(from: DateComponents(year: 2026, month: 1, day: 1))!
        let now = calendar.date(from: DateComponents(year: 2026, month: 1, day: 2, hour: 2, minute: 7))!
        return (calendar, today, previousDay, now)
    }

    func test_StarMapViewModel_currentObservationDate_afterMidnightBelongsToPreviousEvening() {
        let reference = makeTokyoAfterMidnightReference()
        let tokyo = CLLocationCoordinate2D(latitude: 35.6762, longitude: 139.6503)
        let morning = reference.calendar.date(from: DateComponents(year: 2026, month: 1, day: 2, hour: 10))!
        let evening = reference.calendar.date(from: DateComponents(year: 2026, month: 1, day: 2, hour: 21))!

        XCTAssertEqual(
            StarMapViewModel.currentObservationDate(for: reference.now, location: tokyo, timeZone: TestTimeZones.tokyo),
            reference.previousDay
        )
        XCTAssertEqual(
            StarMapViewModel.currentObservationDate(for: morning, location: tokyo, timeZone: TestTimeZones.tokyo),
            reference.today
        )
        XCTAssertEqual(
            StarMapViewModel.currentObservationDate(for: evening, location: tokyo, timeZone: TestTimeZones.tokyo),
            reference.today
        )
    }

    func test_StarMapViewModel_resetToNow_afterMidnightShowsCurrentInstant() {
        let appController = makeTokyoAppController()
        let viewModel = StarMapViewModel(
            appController: appController,
            computationDependency: makeStaticComputationDependency()
        )
        let reference = makeTokyoAfterMidnightReference()

        // 明夜（暦日の今日）を選んでいても、「現在」は進行中の前夜の現在時刻へ戻す。
        appController.selectedDate = reference.today
        viewModel.resetToNow(referenceDate: reference.now)

        XCTAssertEqual(appController.selectedDate, reference.previousDay)
        XCTAssertEqual(viewModel.displayDate, reference.now)
        XCTAssertEqual(viewModel.displayTimeString, "02:07")
    }

    func test_StarMapViewModel_activatePresentationIfNeeded_afterMidnightLaunchShowsCurrentInstant() {
        let appController = makeTokyoAppController()
        let viewModel = StarMapViewModel(
            appController: appController,
            computationDependency: makeStaticComputationDependency()
        )
        let reference = makeTokyoAfterMidnightReference()

        // AppController は深夜の起動で進行中の前夜を「今日」に選ぶため、星図を開いても選択日は動かない。
        appController.onStart(referenceDate: reference.now, refreshExternalData: false)
        XCTAssertEqual(appController.selectedDate, reference.previousDay)
        viewModel.activatePresentationIfNeeded(referenceDate: reference.now)

        XCTAssertEqual(appController.selectedDate, reference.previousDay)
        XCTAssertEqual(viewModel.displayDate, reference.now)
        XCTAssertEqual(viewModel.displayTimeString, "02:07")
    }

    /// 深夜に明夜（暦日の今日）を選んでいる場合、星図を開いても選択日を黙って前夜へ戻さない。
    func test_StarMapViewModel_syncWithSelectedDate_afterMidnightKeepsExplicitNextNight() {
        let appController = makeTokyoAppController()
        let viewModel = StarMapViewModel(
            appController: appController,
            computationDependency: makeStaticComputationDependency()
        )
        let reference = makeTokyoAfterMidnightReference()

        appController.selectedDate = reference.today
        viewModel.activatePresentationIfNeeded(referenceDate: reference.now)
        viewModel.syncWithSelectedDate(referenceDate: reference.now)

        let displayComponents = reference.calendar.dateComponents(
            [.year, .month, .day, .hour, .minute],
            from: viewModel.displayDate
        )
        XCTAssertEqual(appController.selectedDate, reference.today)
        XCTAssertEqual(displayComponents.day, 3)
        XCTAssertEqual(displayComponents.hour, 2)
        XCTAssertEqual(displayComponents.minute, 7)
    }

    /// 星図を開いたまま深夜 0 時を越えて前景復帰しても、選択日は今夜のままで、表示は 24 時間先へ飛ばない。
    func test_StarMapViewModel_openAcrossMidnight_keepsShowingRealInstant() async {
        let appController = makeTokyoAppController()
        let viewModel = StarMapViewModel(
            appController: appController,
            computationDependency: makeStaticComputationDependency()
        )
        let calendar = observationCalendar(for: TestTimeZones.tokyo)
        let tonight = calendar.date(from: DateComponents(year: 2026, month: 8, day: 12))!
        let evening = calendar.date(from: DateComponents(year: 2026, month: 8, day: 12, hour: 23))!
        let afterMidnight = calendar.date(from: DateComponents(year: 2026, month: 8, day: 13, hour: 0, minute: 30))!

        appController.onStart(referenceDate: evening, refreshExternalData: false)
        viewModel.activatePresentationIfNeeded(referenceDate: evening)
        XCTAssertEqual(viewModel.displayDate, evening)

        appController.handleSceneDidBecomeActive(referenceDate: afterMidnight, refreshExternalData: false)
        // 選択日の変更通知はメインキュー経由で届くため、反映の機会を与える。
        try? await Task.sleep(nanoseconds: 50_000_000)

        XCTAssertEqual(appController.selectedDate, tonight)
        XCTAssertEqual(viewModel.displayDate, evening)

        viewModel.resetToNow(referenceDate: afterMidnight)
        XCTAssertEqual(appController.selectedDate, tonight)
        XCTAssertEqual(viewModel.displayDate, afterMidnight)
        XCTAssertEqual(viewModel.displayTimeString, "00:30")
    }

    func test_StarMapViewModel_setObservationDate_afterResetToNowAtMidnightKeepsPickedDate() {
        let appController = makeTokyoAppController()
        let viewModel = StarMapViewModel(
            appController: appController,
            computationDependency: makeStaticComputationDependency()
        )
        let reference = makeTokyoAfterMidnightReference()

        appController.selectedDate = reference.today
        viewModel.resetToNow(referenceDate: reference.now)
        viewModel.setObservationDate(reference.today)

        let displayComponents = reference.calendar.dateComponents(
            [.year, .month, .day, .hour, .minute],
            from: viewModel.displayDate
        )
        XCTAssertEqual(appController.selectedDate, reference.today)
        XCTAssertEqual(displayComponents.day, 3)
        XCTAssertEqual(displayComponents.hour, 2)
        XCTAssertEqual(displayComponents.minute, 7)
    }

    // MARK: - 同一タイムゾーン内の地点変更

    func test_StarMapViewModel_locationChangeWithinSameTimeZone_recomputesSkyForNewLocation() async {
        let appController = makeTokyoAppController()
        // 計算に渡された緯度を sunAltitude に入れて、どの地点で再計算されたかを判別する。
        let viewModel = StarMapViewModel(
            appController: appController,
            terrainDependency: StarMapTerrainDependency(fetchProfile: { _, _ in nil }),
            computationDependency: StarMapComputationDependency(
                computeSnapshot: { latitude, _, _, _, _, _ in
                    StarMapComputation.Snapshot(
                        starField: .empty,
                        sunAltitude: latitude,
                        moonAltitude: -10,
                        moonAzimuth: 180,
                        moonPhase: 0.1,
                        galacticCenterAltitude: 30,
                        galacticCenterAzimuth: 180,
                        constellationLines: [],
                        constellationLabels: [],
                        planetPositions: [],
                        meteorShowerRadiants: [],
                        milkyWayBandPoints: []
                    )
                }
            )
        )
        let calendar = observationCalendar(for: TestTimeZones.tokyo)
        appController.selectedDate = calendar.date(from: DateComponents(year: 2026, month: 8, day: 12))!
        let referenceDate = calendar.date(from: DateComponents(year: 2025, month: 1, day: 1, hour: 22, minute: 0))!
        viewModel.activatePresentationIfNeeded(referenceDate: referenceDate)

        await waitUntil(timeout: 2.0) {
            abs(viewModel.sunAltitude - 35.6762) < 0.0001
        }
        let displayDateBeforeChange = viewModel.displayDate

        // 大阪（同じ Asia/Tokyo）。夜間の表示日時は変わらないが、天体位置は再計算されなければならない。
        appController.locationController.selectCoordinate(
            CLLocationCoordinate2D(latitude: 34.6937, longitude: 135.5023)
        )

        await waitUntil(timeout: 2.0) {
            abs(viewModel.sunAltitude - 34.6937) < 0.0001
        }
        XCTAssertEqual(viewModel.displayDate, displayDateBeforeChange)
        XCTAssertEqual(viewModel.displayTimeString, "22:00")
    }

    // MARK: - 描画ヘルパー

    func test_StarMapCanvasView_cardinalLabelPlacements_doesNotStackOffscreenLabels() {
        let size = CGSize(width: 390, height: 844)
        let placements = StarMapCanvasView.cardinalLabelPlacements(
            size: size,
            centerAlt: 30,
            centerAz: 20,
            roll: 0,
            fov: 60
        )

        // 東 (画面外右) は北東と同じ位置へ寄せられて重なるため表示しない。
        XCTAssertFalse(placements.map(\.label).contains(L10n.tr("東")))
        XCTAssertTrue(placements.map(\.label).contains(L10n.tr("北")))
        XCTAssertTrue(placements.map(\.label).contains(L10n.tr("北東")))
        for index in placements.indices {
            XCTAssertGreaterThanOrEqual(placements[index].x, Double(StarMapLayout.cardinalLabelSidePadding))
            XCTAssertLessThanOrEqual(placements[index].x, size.width - Double(StarMapLayout.cardinalLabelSidePadding))
            for otherIndex in placements.indices where otherIndex > index {
                XCTAssertGreaterThanOrEqual(
                    abs(placements[index].x - placements[otherIndex].x),
                    StarMapLayout.cardinalLabelMinimumSpacing
                )
            }
        }
    }

    func test_StarMapCanvasView_isSelectableForHitTest_excludesBelowHorizonAndTerrain() {
        XCTAssertFalse(StarMapCanvasView.isSelectableForHitTest(altitude: -1, azimuth: 0, terrain: nil))
        XCTAssertTrue(StarMapCanvasView.isSelectableForHitTest(altitude: 0.5, azimuth: 0, terrain: nil))

        let mountains = TerrainProfile(horizonAngles: Array(repeating: 10, count: 72))
        XCTAssertFalse(StarMapCanvasView.isSelectableForHitTest(altitude: 5, azimuth: 90, terrain: mountains))
        XCTAssertTrue(StarMapCanvasView.isSelectableForHitTest(altitude: 15, azimuth: 90, terrain: mountains))

        let lowHorizon = TerrainProfile(horizonAngles: Array(repeating: -3, count: 72))
        XCTAssertTrue(StarMapCanvasView.isSelectableForHitTest(altitude: 0.5, azimuth: 90, terrain: lowHorizon))
        XCTAssertFalse(StarMapCanvasView.isSelectableForHitTest(altitude: -1, azimuth: 90, terrain: lowHorizon))
    }

    func test_StarMapLayout_clampedCameraFOV_allowsNarrowCameraFieldOfView() {
        XCTAssertEqual(StarMapLayout.clampedCameraFOV(20), 20, accuracy: 0.001)
        XCTAssertEqual(StarMapLayout.clampedFOV(20), StarMapLayout.minFOV, accuracy: 0.001)
    }

    func test_StarMapComputation_milkyWayBandSegmentIndexPairs_closesLoopAndSkipsGaps() {
        let fullBand = stride(from: 0.0, to: 360.0, by: 5.0).map {
            MilkyWayBandPoint(az: $0, alt: 10, halfH: 5, li: $0)
        }
        let fullPairs = StarMapComputation.milkyWayBandSegmentIndexPairs(for: fullBand)
        XCTAssertEqual(fullPairs.count, fullBand.count)
        XCTAssertTrue(fullPairs.contains { $0.start == fullBand.count - 1 && $0.end == 0 })

        // 地平線下で 20°〜340° が間引かれた場合: 340→355→0→15 だけがつながる。
        let partialBand = fullBand.filter { $0.li < 20 || $0.li >= 340 }
        let partialPairs = StarMapComputation.milkyWayBandSegmentIndexPairs(for: partialBand)
        let connectedLongitudes = partialPairs.map { (partialBand[$0.start].li, partialBand[$0.end].li) }
        XCTAssertFalse(connectedLongitudes.contains { $0.0 == 15 && $0.1 == 340 })
        XCTAssertTrue(connectedLongitudes.contains { $0.0 == 355 && $0.1 == 0 })
        XCTAssertEqual(partialPairs.count, partialBand.count - 1)
    }

    func test_MoonPhase_litPolygon_rendersCorrectPhaseShapes() {
        XCTAssertEqual(MoonPhase.illumination(phase: 0), 0, accuracy: 1e-9)
        XCTAssertEqual(MoonPhase.illumination(phase: 0.25), 0.5, accuracy: 1e-9)
        XCTAssertEqual(MoonPhase.illumination(phase: 0.5), 1, accuracy: 1e-9)
        XCTAssertEqual(MoonPhase.illumination(phase: 0.75), 0.5, accuracy: 1e-9)

        let center = CGPoint(x: 100, y: 100)
        let radius = 10.0
        func area(_ points: [CGPoint]) -> Double {
            guard points.count >= 3 else { return 0 }
            var sum = 0.0
            for index in points.indices {
                let a = points[index]
                let b = points[(index + 1) % points.count]
                sum += Double(a.x * b.y - b.x * a.y)
            }
            return abs(sum) / 2
        }
        let discArea = Double.pi * radius * radius

        XCTAssertTrue(MoonPhase.litPolygon(center: center, radius: radius, phase: 0).isEmpty)

        // 上弦: 右半分だけが光る
        let firstQuarter = MoonPhase.litPolygon(center: center, radius: radius, phase: 0.25, segments: 64)
        XCTAssertTrue(firstQuarter.allSatisfy { $0.x >= center.x - 1e-6 })
        XCTAssertEqual(area(firstQuarter), discArea / 2, accuracy: discArea * 0.01)

        // 下弦: 左半分だけが光る
        let lastQuarter = MoonPhase.litPolygon(center: center, radius: radius, phase: 0.75, segments: 64)
        XCTAssertTrue(lastQuarter.allSatisfy { $0.x <= center.x + 1e-6 })
        XCTAssertEqual(area(lastQuarter), discArea / 2, accuracy: discArea * 0.01)

        // 満ちていく十三夜: 右側の縁を含み、輝面比に応じた面積になる
        let waxingGibbous = MoonPhase.litPolygon(center: center, radius: radius, phase: 0.4, segments: 64)
        XCTAssertTrue(waxingGibbous.contains { $0.x > center.x + radius - 1e-6 })
        XCTAssertEqual(
            area(waxingGibbous),
            discArea * MoonPhase.illumination(phase: 0.4),
            accuracy: discArea * 0.01
        )

        // 満月: 円全体
        let full = MoonPhase.litPolygon(center: center, radius: radius, phase: 0.5, segments: 64)
        XCTAssertEqual(area(full), discArea, accuracy: discArea * 0.01)
    }

    // MARK: - ジャイロ姿勢の平滑化

    func test_StarMapMotionVectors_smoothed_doesNotSpinWhenCrossingZenith() {
        func vectors(tiltDegrees: Double) -> StarMapMotionVectors {
            // 北の地平線から東西軸まわりに持ち上げた姿勢（tilt > 90° で天頂を越える）
            let radians = tiltDegrees * .pi / 180
            return StarMapMotionVectors(
                forward: (east: 0, north: cos(radians), up: sin(radians)),
                screenUp: (east: 0, north: -sin(radians), up: cos(radians))
            )
        }
        let previous = vectors(tiltDegrees: 89)
        let next = vectors(tiltDegrees: 91)

        // 個別の方位・ロールは天頂を越えると 180° 反転する
        XCTAssertEqual(previous.pose.azimuth, 0, accuracy: 0.001)
        XCTAssertEqual(next.pose.azimuth, 180, accuracy: 0.001)
        XCTAssertEqual(abs(next.pose.roll), 180, accuracy: 0.001)

        let smoothedPose = StarMapMotionVectors.smoothed(previous: previous, next: next).pose
        let basis = GnomonicProjectionMath.cameraBasis(
            centerAlt: smoothedPose.altitude,
            centerAz: smoothedPose.azimuth,
            roll: smoothedPose.roll
        )

        // 描画上のカメラ姿勢は前回からわずかに動くだけで、回転・跳躍しない
        XCTAssertEqual(basis.forward.x, 0, accuracy: 0.001)
        XCTAssertGreaterThan(basis.forward.z, 0.999)
        XCTAssertEqual(basis.right.x, 1, accuracy: 0.001)
        XCTAssertLessThan(basis.up.y, -0.999)
    }

    // MARK: - Star rendering helpers

    func test_StarMapStarStyle_quantizedOpacity_staysWithinHalfStep() {
        XCTAssertEqual(StarMapStarStyle.quantizedOpacityLevel(0), 0)
        XCTAssertEqual(StarMapStarStyle.quantizedOpacityLevel(1), StarMapStarStyle.opacityLevelCount)
        XCTAssertEqual(StarMapStarStyle.quantizedOpacityLevel(-0.5), 0)
        XCTAssertEqual(StarMapStarStyle.quantizedOpacityLevel(1.5), StarMapStarStyle.opacityLevelCount)
        let halfStep = 0.5 / Double(StarMapStarStyle.opacityLevelCount)
        for step in 0...1_000 {
            let opacity = Double(step) / 1_000
            let level = StarMapStarStyle.quantizedOpacityLevel(opacity)
            XCTAssertEqual(StarMapStarStyle.opacity(forLevel: level), opacity, accuracy: halfStep + 1e-12)
        }
        // 1/32 以下の刻み（見た目で区別できない範囲）であること
        XCTAssertLessThanOrEqual(1 / Double(StarMapStarStyle.opacityLevelCount), 1.0 / 32)
    }

    func test_StarMapStarStyle_colorBucket_representativeColorMatchesOriginal() {
        let environment = EnvironmentValues()
        func components(_ color: Color) -> [Float] {
            let resolved = color.resolve(in: environment)
            return [resolved.red, resolved.green, resolved.blue]
        }
        XCTAssertEqual(StarMapStarStyle.colorBucket(forBV: nil), StarMapStarStyle.whiteColorBucket)
        XCTAssertEqual(StarMapStarStyle.colorBucket(forBV: .nan), StarMapStarStyle.whiteColorBucket)
        XCTAssertEqual(StarMapStarStyle.colorBucket(forBV: -5), 0)
        XCTAssertEqual(StarMapStarStyle.colorBucket(forBV: 5), StarMapStarStyle.colorBucketCount - 1)
        XCTAssertEqual(
            StarMapStarStyle.bucketColors.count,
            StarMapStarStyle.colorBucketCount + 1
        )
        var maxDifference: Float = 0
        for step in 0...600 {
            let bv = -0.6 + Double(step) * 0.005
            let bucket = StarMapStarStyle.colorBucket(forBV: bv)
            let original = components(starColorForBV(bv))
            let quantized = components(StarMapStarStyle.bucketColors[bucket])
            for channel in 0..<3 {
                maxDifference = max(maxDifference, abs(original[channel] - quantized[channel]))
            }
        }
        XCTAssertLessThan(maxDifference, 0.01)
        XCTAssertEqual(
            components(StarMapStarStyle.bucketColors[StarMapStarStyle.whiteColorBucket]),
            components(.white)
        )
    }

    func test_StarMapStarStyle_batchKey_roundTrips() {
        for colorBucket in [0, 1, 64, StarMapStarStyle.whiteColorBucket] {
            for level in [0, 1, 31, StarMapStarStyle.opacityLevelCount] {
                let key = StarMapStarStyle.batchKey(colorBucket: colorBucket, opacityLevel: level)
                let components = StarMapStarStyle.components(ofBatchKey: key)
                XCTAssertEqual(components.colorBucket, colorBucket)
                XCTAssertEqual(components.opacityLevel, level)
            }
        }
    }

    func test_StarMapStarStyle_batchedDisc_hasSameAreaAsCircle() {
        let radius = 1.7
        var path = Path()
        StarMapStarStyle.addBatchedDisc(to: &path, center: CGPoint(x: 10, y: 20), radius: radius)
        let vertices = StarMapStarStyle.batchedDiscUnitVertices.map {
            CGPoint(x: 10 + $0.x * radius, y: 20 + $0.y * radius)
        }
        var doubledArea = 0.0
        for index in vertices.indices {
            let a = vertices[index]
            let b = vertices[(index + 1) % vertices.count]
            doubledArea += a.x * b.y - b.x * a.y
        }
        XCTAssertEqual(abs(doubledArea) / 2, Double.pi * radius * radius, accuracy: 1e-9)
        XCTAssertEqual(path.boundingRect.midX, 10, accuracy: 1e-9)
        XCTAssertEqual(path.boundingRect.midY, 20, accuracy: 1e-9)
    }

    func test_StarMapStarStyle_coreOpacity_dependsOnMagnitudeExtinctionAndDaylight() {
        // 夜・高仰角・月なし: 等級による明るさだけ（2 等より暗い星は 1 等級ごとに 0.16 淡くなる）
        XCTAssertEqual(
            StarMapStarStyle.coreOpacity(magnitude: 5, isDark: true, altitude: 45, moonBrightness: 0),
            0.52,
            accuracy: 1e-12
        )
        XCTAssertEqual(
            StarMapStarStyle.coreOpacity(magnitude: 0, isDark: true, altitude: 45, moonBrightness: 0),
            1,
            accuracy: 1e-12
        )
        // 昼間・低仰角では大気消光がかかる
        XCTAssertEqual(
            StarMapStarStyle.coreOpacity(magnitude: 2, isDark: false, altitude: 7.5, moonBrightness: 0),
            0.2 * 0.5,
            accuracy: 1e-12
        )
        XCTAssertEqual(
            StarMapStarStyle.coreOpacity(magnitude: 4, isDark: true, altitude: -1, moonBrightness: 0),
            0
        )
    }

    func test_StarMapStarStyle_drawExtent_includesGlow() {
        let radius = StarMapStarStyle.radius(magnitude: 0)
        XCTAssertEqual(StarMapStarStyle.drawExtent(magnitude: 0), radius * 5, accuracy: 1e-12)
        XCTAssertEqual(StarMapStarStyle.drawExtent(magnitude: 1), StarMapStarStyle.radius(magnitude: 1) * 3,
                       accuracy: 1e-12)
        XCTAssertEqual(StarMapStarStyle.drawExtent(magnitude: 5), StarMapStarStyle.radius(magnitude: 5),
                       accuracy: 1e-12)
    }

    func test_StarMapStarStyle_isPotentiallyVisible_usesExtentOutsideCanvas() {
        let size = CGSize(width: 100, height: 80)
        XCTAssertTrue(StarMapStarStyle.isPotentiallyVisible(CGPoint(x: 50, y: 40), extent: 1, canvasSize: size))
        // 中心が画面外でもグローが画面にかかる
        XCTAssertTrue(StarMapStarStyle.isPotentiallyVisible(CGPoint(x: -9, y: 40), extent: 10, canvasSize: size))
        XCTAssertTrue(StarMapStarStyle.isPotentiallyVisible(CGPoint(x: 50, y: 89), extent: 10, canvasSize: size))
        XCTAssertFalse(StarMapStarStyle.isPotentiallyVisible(CGPoint(x: -11, y: 40), extent: 10, canvasSize: size))
        XCTAssertFalse(StarMapStarStyle.isPotentiallyVisible(CGPoint(x: 111, y: 40), extent: 10, canvasSize: size))
        XCTAssertFalse(StarMapStarStyle.isPotentiallyVisible(CGPoint(x: 50, y: -11), extent: 10, canvasSize: size))
        XCTAssertFalse(StarMapStarStyle.isPotentiallyVisible(CGPoint(x: 50, y: 91), extent: 10, canvasSize: size))
    }

    func test_StarMapCanvasView_isSegmentOutsideCanvas_keepsSegmentsCrossingView() {
        let size = CGSize(width: 100, height: 80)
        // 両端が同じ側の外
        XCTAssertTrue(StarMapCanvasView.isSegmentOutsideCanvas(
            CGPoint(x: -50, y: 10), CGPoint(x: -5, y: 70), canvasSize: size, margin: 2
        ))
        XCTAssertTrue(StarMapCanvasView.isSegmentOutsideCanvas(
            CGPoint(x: 10, y: 200), CGPoint(x: 90, y: 85), canvasSize: size, margin: 2
        ))
        // 両端とも画面外だが画面を横切る
        XCTAssertFalse(StarMapCanvasView.isSegmentOutsideCanvas(
            CGPoint(x: -50, y: 40), CGPoint(x: 150, y: 40), canvasSize: size, margin: 2
        ))
        XCTAssertFalse(StarMapCanvasView.isSegmentOutsideCanvas(
            CGPoint(x: -50, y: -10), CGPoint(x: 50, y: 200), canvasSize: size, margin: 2
        ))
        // 片端が画面内
        XCTAssertFalse(StarMapCanvasView.isSegmentOutsideCanvas(
            CGPoint(x: 50, y: 40), CGPoint(x: 500, y: 40), canvasSize: size, margin: 2
        ))
    }

    func test_ConstellationData_localizedNames_matchesPerEntryLocalizedName() {
        let names = ConstellationData.localizedNames()
        XCTAssertEqual(names, ConstellationData.constellations.map(\.localizedName))
        // 2 回目はキャッシュから同じ結果を返す
        XCTAssertEqual(ConstellationData.localizedNames(), names)
    }

    func test_ConstellationLabelLayoutEngine_estimateLabelSize_isStableAcrossCalls() {
        let first = ConstellationLabelLayoutEngine.estimateLabelSize(text: "Andromeda", fontSize: 11)
        let second = ConstellationLabelLayoutEngine.estimateLabelSize(text: "Andromeda", fontSize: 11)
        let larger = ConstellationLabelLayoutEngine.estimateLabelSize(text: "Andromeda", fontSize: 22)
        XCTAssertEqual(first, second)
        XCTAssertGreaterThan(larger.width, first.width)
    }

    func test_Star_localizedName_usesCachedTranslation() {
        let named = StarCatalog.stars.filter { !$0.name.isEmpty }
        XCTAssertFalse(named.isEmpty)
        for star in named {
            XCTAssertEqual(star.localizedName, L10n.tr(star.name))
        }
    }

    // MARK: - Selection

    /// 計算結果を差し替えられる依存関係。テストから次に返すスナップショットを入れ替える。
    private final class SnapshotBox: @unchecked Sendable {
        private let lock = NSLock()
        private var snapshot: StarMapComputation.Snapshot

        init(_ snapshot: StarMapComputation.Snapshot) {
            self.snapshot = snapshot
        }

        var value: StarMapComputation.Snapshot {
            get { lock.withLock { snapshot } }
            set { lock.withLock { snapshot = newValue } }
        }
    }

    /// 2026-08-15 21:00 JST の東京の空。星・惑星・月が実際の位置にある。
    private func makeTokyoEveningSnapshot() throws -> StarMapComputation.Snapshot {
        let utc = TimeZone(identifier: "UTC") ?? .current
        let date = try XCTUnwrap(
            ObservationTimeZone.gregorianCalendar(timeZone: utc)
                .date(from: DateComponents(year: 2026, month: 8, day: 15, hour: 12))
        )
        let julianDate = MilkyWayCalculator.julianDate(from: date)
        return StarMapComputation.compute(
            latitude: 35.6762,
            longitude: 139.6503,
            julianDate: julianDate,
            localSiderealTime: MilkyWayCalculator.localSiderealTime(jd: julianDate, longitude: 139.6503),
            activeMeteorShowers: [],
            starDisplayDensity: .maximum
        )
    }

    private func makeSnapshot(
        from base: StarMapComputation.Snapshot,
        planets: [PlanetPosition],
        moonAltitude: Double = 35
    ) -> StarMapComputation.Snapshot {
        StarMapComputation.Snapshot(
            starField: base.starField,
            sunAltitude: -30,
            moonAltitude: moonAltitude,
            moonAzimuth: 120,
            moonPhase: 0.25,
            galacticCenterAltitude: 25,
            galacticCenterAzimuth: 190,
            constellationLines: [],
            constellationLabels: [],
            planetPositions: planets,
            meteorShowerRadiants: [],
            milkyWayBandPoints: []
        )
    }

    private func makeSelectionViewModel(box: SnapshotBox) async -> StarMapViewModel {
        let settings = StarMapDisplaySettings(density: .maximum)
        let viewModel = StarMapViewModel(
            appController: makeTokyoAppController(),
            settingsDependency: StarMapSettingsDependency(
                currentSettings: { settings },
                changes: { AsyncStream { $0.finish() } }
            ),
            terrainDependency: StarMapTerrainDependency(fetchProfile: { _, _ in nil }),
            computationDependency: StarMapComputationDependency(computeSnapshot: { _, _, _, _, _, _ in box.value })
        )
        viewModel.activatePresentationIfNeeded()
        await waitUntil { !viewModel.starField.isEmpty }
        return viewModel
    }

    private func jupiter(altitude: Double, azimuth: Double = 150) -> PlanetPosition {
        PlanetPosition(name: "木星", altitude: altitude, azimuth: azimuth, magnitude: -2.3, geocentricDistAU: 5.2)
    }

    func test_StarMapViewModel_select_exposesPlanetDisplayData() async throws {
        let base = try makeTokyoEveningSnapshot()
        let box = SnapshotBox(makeSnapshot(from: base, planets: [jupiter(altitude: 40)]))
        let viewModel = await makeSelectionViewModel(box: box)

        viewModel.select(.planet(name: "木星"))

        let selected = try XCTUnwrap(viewModel.selectedObject)
        XCTAssertEqual(selected.kind, .planet)
        XCTAssertEqual(selected.name, L10n.tr("木星"))
        XCTAssertEqual(selected.magnitude, -2.3)
        XCTAssertEqual(selected.altitude, 40)
        XCTAssertEqual(selected.azimuth, 150)
        XCTAssertEqual(selected.magnitudeText, L10n.number(-2.3, fractionDigits: 1))
        XCTAssertEqual(selected.azimuthText, L10n.tr("南東") + " " + L10n.number(150, fractionDigits: 1) + "°")
    }

    func test_StarMapViewModel_select_exposesStarAndMoonDisplayData() async throws {
        let base = try makeTokyoEveningSnapshot()
        let box = SnapshotBox(makeSnapshot(from: base, planets: []))
        let viewModel = await makeSelectionViewModel(box: box)
        // ベガは 8 月の東京の宵に天頂近くにある。
        let vega = try XCTUnwrap(
            viewModel.starField.starPositions(maxMagnitude: 0.5).first { $0.star.name == "Vega" || $0.star.name == "ベガ" }
        )

        viewModel.select(.star(catalogIndex: vega.catalogIndex))
        let star = try XCTUnwrap(viewModel.selectedObject)
        XCTAssertEqual(star.kind, .star)
        XCTAssertEqual(star.name, vega.star.localizedName)
        XCTAssertEqual(star.magnitude, vega.star.magnitude)
        XCTAssertGreaterThan(star.altitude, 60)

        viewModel.select(.moon)
        let moon = try XCTUnwrap(viewModel.selectedObject)
        XCTAssertEqual(moon.kind, .moon)
        XCTAssertNil(moon.magnitude)
        XCTAssertEqual(moon.altitude, 35)
        XCTAssertEqual(moon.azimuth, 120)
        XCTAssertEqual(
            moon.detail,
            MoonPhase.name(phase: 0.25) + L10n.tr("list.separator") + L10n.format("輝面比 %@", L10n.percent(50))
        )
    }

    func test_StarMapViewModel_select_ignoresObjectsMissingFromSnapshot() async throws {
        let base = try makeTokyoEveningSnapshot()
        let box = SnapshotBox(makeSnapshot(from: base, planets: [jupiter(altitude: 40)]))
        let viewModel = await makeSelectionViewModel(box: box)

        viewModel.select(.planet(name: "土星"))
        XCTAssertNil(viewModel.selectionTarget)

        viewModel.select(.planet(name: "木星"))
        viewModel.select(.meteorShowerRadiant(showerID: "missing"))
        XCTAssertEqual(viewModel.selectionTarget, .planet(name: "木星"), "無効な対象では選択を変えない")

        viewModel.clearSelection()
        XCTAssertNil(viewModel.selectionTarget)
        XCTAssertNil(viewModel.selectedObject)
    }

    /// 時刻を進めて選択中の天体が沈んだら、選択は自動で外れる。
    func test_StarMapViewModel_selection_clearsWhenObjectSets() async throws {
        let base = try makeTokyoEveningSnapshot()
        let box = SnapshotBox(makeSnapshot(from: base, planets: [jupiter(altitude: 12)]))
        let viewModel = await makeSelectionViewModel(box: box)
        viewModel.select(.planet(name: "木星"))
        XCTAssertNotNil(viewModel.selectedObject)

        // 高度が変わっても地平線より上なら選択は続き、表示データは新しい位置になる。
        box.value = makeSnapshot(from: base, planets: [jupiter(altitude: 3, azimuth: 250)])
        viewModel.displayDate = viewModel.displayDate.addingTimeInterval(3600)
        await waitUntil { viewModel.planetPositions.first?.altitude == 3 }
        XCTAssertEqual(viewModel.selectedObject?.altitude, 3)
        XCTAssertEqual(viewModel.selectedObject?.azimuth, 250)

        box.value = makeSnapshot(from: base, planets: [jupiter(altitude: -2, azimuth: 260)])
        viewModel.displayDate = viewModel.displayDate.addingTimeInterval(3600)
        await waitUntil { viewModel.planetPositions.first?.altitude == -2 }
        XCTAssertNil(viewModel.selectionTarget)
    }

    func test_StarMapViewModel_selectableNonStellarObjects_excludesObjectsBelowHorizon() async throws {
        let base = try makeTokyoEveningSnapshot()
        let box = SnapshotBox(
            makeSnapshot(
                from: base,
                planets: [jupiter(altitude: 40), PlanetPosition(name: "土星", altitude: -8, azimuth: 80, magnitude: 0.6, geocentricDistAU: 9)],
                moonAltitude: -5
            )
        )
        let viewModel = await makeSelectionViewModel(box: box)

        XCTAssertEqual(
            viewModel.selectableNonStellarObjects.map(\.target),
            [.planet(name: "木星"), .galacticCenter]
        )
    }

    func test_StarMapViewModel_isAboveObstruction_usesHorizonWithoutTerrain() {
        XCTAssertTrue(StarMapViewModel.isAboveObstruction(altitude: 0.1, azimuth: 90, terrain: nil))
        XCTAssertFalse(StarMapViewModel.isAboveObstruction(altitude: 0, azimuth: 90, terrain: nil))
        XCTAssertFalse(StarMapViewModel.isAboveObstruction(altitude: -1, azimuth: 90, terrain: nil))
    }

    // MARK: - Following current time

    func test_StarMapViewModel_followsCurrentTimeUntilUserPicksATime() throws {
        let appController = makeTokyoAppController()
        let viewModel = StarMapViewModel(appController: appController)
        let calendar = observationCalendar(for: appController.locationController.selectedTimeZone)
        let now = try XCTUnwrap(calendar.date(from: DateComponents(year: 2025, month: 1, day: 1, hour: 21, minute: 7)))
        XCTAssertFalse(viewModel.isFollowingCurrentTime)

        viewModel.resetToNow(referenceDate: now)
        XCTAssertTrue(viewModel.isFollowingCurrentTime)
        XCTAssertEqual(viewModel.displayDate, now)

        let later = now.addingTimeInterval(5 * 60)
        viewModel.advanceToCurrentTimeIfFollowing(referenceDate: later)
        XCTAssertEqual(viewModel.displayDate, later)
        XCTAssertTrue(viewModel.isFollowingCurrentTime)

        // スライダーで時刻を選んだら追従をやめ、その後の時刻の進みでは表示を動かさない。
        viewModel.setTimeSliderMinutes(viewModel.timeSliderMinutes + 60)
        XCTAssertFalse(viewModel.isFollowingCurrentTime)
        let pickedDate = viewModel.displayDate
        viewModel.advanceToCurrentTimeIfFollowing(referenceDate: later.addingTimeInterval(10 * 60))
        XCTAssertEqual(viewModel.displayDate, pickedDate)

        viewModel.resetToNow(referenceDate: later)
        XCTAssertTrue(viewModel.isFollowingCurrentTime)
    }

    /// 昼間は現在時刻を表示できず日没へ寄せるため、追従しない。
    func test_StarMapViewModel_doesNotFollowWhenNowIsDaytime() throws {
        let appController = makeTokyoAppController()
        let viewModel = StarMapViewModel(appController: appController)
        let calendar = observationCalendar(for: appController.locationController.selectedTimeZone)
        let noon = try XCTUnwrap(calendar.date(from: DateComponents(year: 2025, month: 1, day: 1, hour: 12)))

        viewModel.resetToNow(referenceDate: noon)

        XCTAssertFalse(viewModel.isFollowingCurrentTime)
        XCTAssertNotEqual(viewModel.displayDate, noon)
    }

    // MARK: - Label tone

    func test_StarMapLabelTone_switchesWithSunAltitude() {
        XCTAssertEqual(StarMapLabelTone(sunAltitude: -30), .night)
        XCTAssertEqual(StarMapLabelTone(sunAltitude: -12), .night)
        XCTAssertEqual(StarMapLabelTone(sunAltitude: -6), .twilight)
        XCTAssertEqual(StarMapLabelTone(sunAltitude: 7), .twilight)
        XCTAssertEqual(StarMapLabelTone(sunAltitude: 20), .daylight)
    }

    // MARK: - Canvas rendering snapshot

    /// 固定スナップショットで星図 Canvas を描画し PNG に書き出す（描画最適化の前後比較用）。
    /// 出力先は環境変数 `STARMAP_RENDER_DIR`（xcodebuild では `TEST_RUNNER_STARMAP_RENDER_DIR`）、未指定なら一時ディレクトリ。
    func test_StarMapCanvasView_rendersFixedSnapshot() async throws {
        let utc = TimeZone(identifier: "UTC") ?? .current
        var components = DateComponents()
        components.year = 2026
        components.month = 8
        components.day = 15
        components.hour = 12
        let date = try XCTUnwrap(ObservationTimeZone.gregorianCalendar(timeZone: utc).date(from: components))
        let julianDate = MilkyWayCalculator.julianDate(from: date)
        let localSiderealTime = MilkyWayCalculator.localSiderealTime(jd: julianDate, longitude: 139.6503)
        let snapshot = StarMapComputation.compute(
            latitude: 35.6762,
            longitude: 139.6503,
            julianDate: julianDate,
            localSiderealTime: localSiderealTime,
            activeMeteorShowers: [],
            starDisplayDensity: .maximum
        )
        let settings = StarMapDisplaySettings(density: .maximum)
        let viewModel = StarMapViewModel(
            appController: makeTokyoAppController(),
            settingsDependency: StarMapSettingsDependency(
                currentSettings: { settings },
                changes: { AsyncStream { $0.finish() } }
            ),
            terrainDependency: StarMapTerrainDependency(fetchProfile: { _, _ in nil }),
            computationDependency: StarMapComputationDependency(computeSnapshot: { _, _, _, _, _, _ in snapshot })
        )
        viewModel.activatePresentationIfNeeded()
        await waitUntil { !viewModel.starField.isEmpty }
        viewModel.updateCanvasSize(CGSize(width: 900, height: 600))
        viewModel.applyInitialPoseIfNeeded()

        // 見た目比較用の PNG は STARMAP_RENDER_DIR 指定時だけ書き出す（通常のテスト実行では描画成功のみ確認）。
        let outputDirectory = ProcessInfo.processInfo.environment["STARMAP_RENDER_DIR"].map {
            URL(fileURLWithPath: $0, isDirectory: true)
        }
        let poses: [(name: String, azimuth: Double, altitude: Double, fov: Double)] = [
            ("south", 160, 30, 90),
            ("zenith", 20, 70, 110)
        ]
        for pose in poses {
            viewModel.viewAzimuth = pose.azimuth
            viewModel.viewAltitude = pose.altitude
            viewModel.fov = pose.fov
            var canvasView = StarMapCanvasView(viewModel: viewModel, showsCardinalOverlay: false)
            canvasView.scintillationTimeOverride = 1_000
            let content = canvasView.frame(width: 900, height: 600)
            let renderer = ImageRenderer(content: content)
            renderer.scale = 2
            let image: CGImage = try XCTUnwrap(renderer.cgImage)
            XCTAssertEqual(image.width, 1800)
            guard let outputDirectory else { continue }
            let url = outputDirectory.appendingPathComponent("starmap_\(pose.name).png")
            let destination = try XCTUnwrap(
                CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil)
            )
            CGImageDestinationAddImage(destination, image, nil)
            XCTAssertTrue(CGImageDestinationFinalize(destination))
        }
    }

    // MARK: - Equatorial rotation

    /// 回転行列で求めた高度・方位が、従来の altAzFast とカタログ全星で一致するか。
    /// 方位は天頂付近で条件が悪くなる（天頂では未定義）ため、天球上の位置ずれ（方位差 × cos 高度）で比べる。
    func test_SkyRotation_matchesAltAzFast_forFullCatalog() {
        let cases: [(latitude: Double, longitude: Double, julianDate: Double)] = [
            (35.6762, 139.6503, 2_461_268.0),   // 東京
            (69.6492, 18.9553, 2_461_041.5),    // トロムソ（高緯度）
            (-33.8688, 151.2093, 2_461_150.25), // シドニー（南半球）
            (-77.85, 166.67, 2_460_900.75),     // マクマード（南極圏）
            (0.0, -78.5, 2_461_300.1),          // 赤道
            (89.9, 0.0, 2_461_000.6)            // 北極点近傍
        ]
        let catalog = StarCatalog.stars
        let geometry = StarMapComputation.catalogGeometry
        XCTAssertEqual(geometry.x.count, catalog.count)
        var worstAltitude = 0.0
        var worstPosition = 0.0
        for testCase in cases {
            let lst = MilkyWayCalculator.localSiderealTime(jd: testCase.julianDate, longitude: testCase.longitude)
            let latRad = testCase.latitude * .pi / 180
            let observer = MilkyWayCalculator.HorizontalObserver(cosLat: cos(latRad), sinLat: sin(latRad), lst: lst)
            let rotation = MilkyWayCalculator.SkyRotation(latitude: testCase.latitude, localSiderealTime: lst)
            for index in catalog.indices {
                let expected = observer.altAz(ra: catalog[index].ra, dec: catalog[index].dec)
                let actual = rotation.altAz(x: geometry.x[index], y: geometry.y[index], z: geometry.z[index])
                let altitudeError = abs(actual.alt - expected.alt) * .pi / 180
                var azimuthDelta = abs(actual.az - expected.az).truncatingRemainder(dividingBy: 360)
                azimuthDelta = min(azimuthDelta, 360 - azimuthDelta)
                let positionError = azimuthDelta * .pi / 180 * cos(expected.alt * .pi / 180)
                worstAltitude = max(worstAltitude, altitudeError)
                worstPosition = max(worstPosition, positionError)
            }
        }
        print("SkyRotation vs altAzFast: max altitude error \(worstAltitude) rad, max azimuth·cos(alt) error \(worstPosition) rad")
        XCTAssertLessThan(worstAltitude, 1e-6)
        XCTAssertLessThan(worstPosition, 1e-6)
    }

    /// 赤道座標からの直接投影が、従来の高度・方位からの投影と画面上で一致するか。
    func test_EquatorialProjector_matchesAltAzProjection() {
        let catalog = StarCatalog.stars
        let geometry = StarMapComputation.catalogGeometry
        let size = CGSize(width: 900, height: 600)
        let poses: [(alt: Double, az: Double, roll: Double, fov: Double)] = [
            (30, 160, 0, 90), (70, 20, 0, 110), (-5, 300, 15, 40), (85, 0, -30, 150)
        ]
        let lst = MilkyWayCalculator.localSiderealTime(jd: 2_461_268.0, longitude: 139.6503)
        let latRad = 35.6762 * .pi / 180
        let observer = MilkyWayCalculator.HorizontalObserver(cosLat: cos(latRad), sinLat: sin(latRad), lst: lst)
        let rotation = MilkyWayCalculator.SkyRotation(latitude: 35.6762, localSiderealTime: lst)
        var worstPixelError = 0.0
        var visibilityMismatches = 0
        for pose in poses {
            let basis = GnomonicProjectionMath.cameraBasis(centerAlt: pose.alt, centerAz: pose.az, roll: pose.roll)
            let scale = GnomonicProjectionMath.projectionScale(size: size, horizontalFOV: pose.fov)
            let projector = GnomonicProjectionMath.EquatorialProjector(
                cx: size.width / 2, cy: size.height / 2, scale: scale,
                forward: basis.forward, right: basis.right, up: basis.up, rotation: rotation
            )
            for index in catalog.indices {
                let (alt, az) = observer.altAz(ra: catalog[index].ra, dec: catalog[index].dec)
                let expected = GnomonicProjectionMath.projectPoint(
                    cx: size.width / 2, cy: size.height / 2, scale: scale,
                    forward: basis.forward, right: basis.right, up: basis.up,
                    altitudeRadians: alt * .pi / 180, azimuthRadians: az * .pi / 180
                )
                let actual = projector.project(x: geometry.x[index], y: geometry.y[index], z: geometry.z[index])
                switch (expected, actual) {
                case let (expected?, actual?):
                    worstPixelError = max(worstPixelError, hypot(actual.x - expected.x, actual.y - expected.y))
                case (nil, nil):
                    break
                default:
                    visibilityMismatches += 1
                }
            }
        }
        print("EquatorialProjector vs alt/az projection: max error \(worstPixelError) px, mismatches \(visibilityMismatches)")
        XCTAssertLessThan(worstPixelError, 1e-6)
        XCTAssertEqual(visibilityMismatches, 0)
    }

    /// 星座線の端点（高度 -5° への持ち上げを含む）が、従来の高度・方位から作る方向と一致するか。
    func test_StarMapComputation_constellationLines_matchLegacyAltAzClamp() {
        let latitude = -33.8688
        let lst = MilkyWayCalculator.localSiderealTime(jd: 2_461_150.25, longitude: 151.2093)
        let snapshot = StarMapComputation.compute(
            latitude: latitude, longitude: 151.2093, julianDate: 2_461_150.25,
            localSiderealTime: lst, activeMeteorShowers: [], starDisplayDensity: .small
        )
        let latRad = latitude * .pi / 180
        let observer = MilkyWayCalculator.HorizontalObserver(cosLat: cos(latRad), sinLat: sin(latRad), lst: lst)
        var legacy: [((Double, Double, Double), (Double, Double, Double))] = []
        for entry in ConstellationData.constellations {
            for segment in entry.segments {
                let start = observer.altAz(ra: segment.ra1, dec: segment.dec1)
                let end = observer.altAz(ra: segment.ra2, dec: segment.dec2)
                guard start.alt > -15 || end.alt > -15 else { continue }
                legacy.append((
                    GnomonicProjectionMath.altAzToCartesian(
                        alt: max(start.alt, -5) * .pi / 180, az: start.az * .pi / 180
                    ),
                    GnomonicProjectionMath.altAzToCartesian(
                        alt: max(end.alt, -5) * .pi / 180, az: end.az * .pi / 180
                    )
                ))
            }
        }
        XCTAssertEqual(snapshot.constellationLines.count, legacy.count)
        var worst = 0.0
        for (line, expected) in zip(snapshot.constellationLines, legacy) {
            worst = max(worst, abs(line.start.x - expected.0.0), abs(line.start.y - expected.0.1),
                        abs(line.start.z - expected.0.2), abs(line.end.x - expected.1.0),
                        abs(line.end.y - expected.1.1), abs(line.end.z - expected.1.2))
        }
        XCTAssertLessThan(worst, 1e-9)
    }

    /// 地平線カット後の恒星集合と位置が、従来の altAzFast による一覧と一致するか（タップ判定・情報表示用）。
    func test_StarField_starPositions_matchLegacyHorizonCut() {
        let latitude = 69.6492
        let lst = MilkyWayCalculator.localSiderealTime(jd: 2_461_041.5, longitude: 18.9553)
        let snapshot = StarMapComputation.compute(
            latitude: latitude, longitude: 18.9553, julianDate: 2_461_041.5,
            localSiderealTime: lst, activeMeteorShowers: [], starDisplayDensity: .maximum
        )
        let latRad = latitude * .pi / 180
        let observer = MilkyWayCalculator.HorizontalObserver(cosLat: cos(latRad), sinLat: sin(latRad), lst: lst)
        let legacy = StarCatalog.stars.indices.compactMap { index -> (Int, Double, Double)? in
            let star = StarCatalog.stars[index]
            guard star.magnitude <= 2.5 else { return nil }
            let (alt, az) = observer.altAz(ra: star.ra, dec: star.dec)
            return alt > -3 ? (index, alt, az) : nil
        }
        let actual = snapshot.starField.starPositions(maxMagnitude: 2.5)
        XCTAssertEqual(actual.map(\.catalogIndex), legacy.map(\.0))
        for (position, expected) in zip(actual, legacy) {
            XCTAssertEqual(position.altitude, expected.1, accuracy: 1e-9)
            XCTAssertEqual(position.azimuth, expected.2, accuracy: 1e-7)
        }
        XCTAssertEqual(
            snapshot.starField.count,
            StarCatalog.stars.filter { $0.magnitude <= StarDisplayDensity.maximum.maxMagnitude }.count
        )
    }

    /// 視点が動いている間は前回の配置を平行移動で流用し、止まれば最適化の結果に戻る。
    func test_StarMapViewModel_labelPlacements_reuseWhileMovingAndRelayoutWhenSettled() {
        let viewModel = StarMapViewModel(
            appController: makeTokyoAppController(),
            terrainDependency: StarMapTerrainDependency(fetchProfile: { _, _ in nil }),
            computationDependency: makeStaticComputationDependency()
        )
        let size = CGSize(width: 900, height: 600)
        func candidates(offset: Double) -> [ConstellationLabelCandidate] {
            [
                ConstellationLabelCandidate(name: "A", anchor: CGPoint(x: 100 + offset, y: 100), priority: 50),
                ConstellationLabelCandidate(name: "B", anchor: CGPoint(x: 140 + offset, y: 110), priority: 40),
                ConstellationLabelCandidate(name: "C", anchor: CGPoint(x: 600 + offset, y: 400), priority: 30)
            ]
        }
        let base = viewModel.labelPlacements(
            candidates: candidates(offset: 0), canvasSize: size, reservedBottomInset: 0, isViewMoving: true
        )
        // 動いている最中（前フレームから移動）は最適化せず平行移動する。
        let moved = viewModel.labelPlacements(
            candidates: candidates(offset: 10), canvasSize: size, reservedBottomInset: 0, isViewMoving: true
        )
        XCTAssertEqual(moved.map(\.name), base.map(\.name))
        for (movedPlacement, basePlacement) in zip(moved, base) {
            XCTAssertEqual(movedPlacement.origin.x, basePlacement.origin.x + 10, accuracy: 1e-9)
            XCTAssertEqual(movedPlacement.origin.y, basePlacement.origin.y, accuracy: 1e-9)
        }
        // 止まった（前フレームと同じアンカー）ら最適化の結果と一致させる。
        let settled = viewModel.labelPlacements(
            candidates: candidates(offset: 10), canvasSize: size, reservedBottomInset: 0, isViewMoving: true
        )
        XCTAssertEqual(
            settled,
            ConstellationLabelLayoutEngine.optimizedPlacements(
                candidates: candidates(offset: 10), canvasSize: size, reservedBottomInset: 0
            )
        )
        // 大きく動いたら動作中でも配置し直す。
        let farOffset = StarMapViewModel.labelPlacementReuseDistance + 20
        let far = viewModel.labelPlacements(
            candidates: candidates(offset: farOffset), canvasSize: size, reservedBottomInset: 0, isViewMoving: true
        )
        XCTAssertEqual(
            far,
            ConstellationLabelLayoutEngine.optimizedPlacements(
                candidates: candidates(offset: farOffset), canvasSize: size, reservedBottomInset: 0
            )
        )
        // 動いていなければ常に最適化の結果。
        let still = viewModel.labelPlacements(
            candidates: candidates(offset: farOffset + 5), canvasSize: size, reservedBottomInset: 0
        )
        XCTAssertEqual(
            still,
            ConstellationLabelLayoutEngine.optimizedPlacements(
                candidates: candidates(offset: farOffset + 5), canvasSize: size, reservedBottomInset: 0
            )
        )
    }

    // MARK: - 星の見え方

    func test_StarMapStarStyle_radius_makesBrightStarsStandOut() {
        let sirius = StarMapStarStyle.radius(magnitude: -1.46)
        let secondMagnitude = StarMapStarStyle.radius(magnitude: 2)
        let faint = StarMapStarStyle.radius(magnitude: 6.5)
        XCTAssertGreaterThan(sirius, secondMagnitude * 2.5)
        XCTAssertGreaterThan(secondMagnitude, faint)
        XCTAssertLessThan(faint, 1)
        XCTAssertGreaterThan(faint, 0.5)
    }

    func test_StarMapStarStyle_coreOpacity_fallsMonotonicallyWithMagnitude() {
        var previous = Double.infinity
        for magnitude in stride(from: -1.0, through: 7.5, by: 0.5) {
            let opacity = StarMapStarStyle.coreOpacity(
                magnitude: magnitude, isDark: true, altitude: 60, moonBrightness: 0
            )
            XCTAssertLessThanOrEqual(opacity, previous)
            XCTAssertGreaterThan(opacity, 0)
            previous = opacity
        }
        XCTAssertEqual(previous, 0.16, accuracy: 1e-12)
    }

    func test_StarMapStarStyle_twilightLimitingMagnitude_deepensAsSunSets() {
        XCTAssertEqual(StarMapStarStyle.twilightLimitingMagnitude(sunAltitude: 5), 2.5)
        XCTAssertEqual(StarMapStarStyle.twilightLimitingMagnitude(sunAltitude: -6), 4.5, accuracy: 1e-9)
        XCTAssertEqual(StarMapStarStyle.twilightLimitingMagnitude(sunAltitude: -9), 5.5, accuracy: 1e-9)
        XCTAssertEqual(StarMapStarStyle.twilightLimitingMagnitude(sunAltitude: -18), .infinity)
        XCTAssertEqual(StarMapStarStyle.twilightLimitingMagnitude(sunAltitude: -40), .infinity)
    }

    func test_StarMapStarStyle_coreOpacity_hidesFaintStarsInTwilight() {
        let limit = StarMapStarStyle.twilightLimitingMagnitude(sunAltitude: -6)
        XCTAssertEqual(
            StarMapStarStyle.coreOpacity(
                magnitude: 5, isDark: true, altitude: 60, moonBrightness: 0, twilightLimitingMagnitude: limit
            ),
            0
        )
        // 限界より十分明るい星は薄明の影響を受けない。
        XCTAssertEqual(
            StarMapStarStyle.coreOpacity(
                magnitude: 1, isDark: true, altitude: 60, moonBrightness: 0, twilightLimitingMagnitude: limit
            ),
            StarMapStarStyle.coreOpacity(magnitude: 1, isDark: true, altitude: 60, moonBrightness: 0),
            accuracy: 1e-12
        )
    }

    func test_StarMapStarStyle_limitingMagnitude_getsShallowerAtWideFieldOfView() {
        XCTAssertEqual(StarMapStarStyle.limitingMagnitude(fov: StarMapLayout.minFOV), 7.5)
        XCTAssertEqual(StarMapStarStyle.limitingMagnitude(fov: StarMapLayout.defaultFOV), 7.5)
        XCTAssertEqual(StarMapStarStyle.limitingMagnitude(fov: StarMapLayout.maxFOV), 6.0, accuracy: 1e-9)
    }

    // MARK: - 天の川の帯

    func test_MilkyWayBandPoint_defaultEdges_areOffsetInAltitude() {
        let point = MilkyWayBandPoint(az: 90, alt: 30, halfH: 10, li: 0)
        XCTAssertEqual(point.center.z, sin(30 * Double.pi / 180), accuracy: 1e-12)
        XCTAssertEqual(point.upper.z, sin(40 * Double.pi / 180), accuracy: 1e-12)
        XCTAssertEqual(point.lower.z, sin(20 * Double.pi / 180), accuracy: 1e-12)
    }

    func test_MilkyWayBandPoint_edge_scalesWidthAroundCenter() {
        let upper = MilkyWayBandPoint.direction(altitude: 30, azimuth: 100)
        let lower = MilkyWayBandPoint.direction(altitude: 30, azimuth: 80)
        // 帯が地平線に対して立っている（端が同じ高度で方位だけ違う）場合。
        let point = MilkyWayBandPoint(az: 90, alt: 30, halfH: 3, li: 0, upper: upper, lower: lower)

        let full = point.edge(point.upper, widthScale: 1)
        XCTAssertEqual(full.x, upper.x, accuracy: 1e-12)
        XCTAssertEqual(full.y, upper.y, accuracy: 1e-12)
        XCTAssertEqual(full.z, upper.z, accuracy: 1e-12)

        let half = point.edge(point.upper, widthScale: 0.5)
        XCTAssertEqual(half.x * half.x + half.y * half.y + half.z * half.z, 1, accuracy: 1e-12)
        func angle(_ a: MilkyWayBandPoint.Direction, _ b: MilkyWayBandPoint.Direction) -> Double {
            acos(max(-1, min(1, a.x * b.x + a.y * b.y + a.z * b.z)))
        }
        // 半分の幅でも帯は潰れず、中心と端のほぼ中間に来る。
        XCTAssertEqual(angle(point.center, half), angle(point.center, upper) / 2, accuracy: 1e-3)
    }

    func test_computeMilkyWayBandPoints_edgesKeepGalacticLatitudeWidth() throws {
        let points = try makeTokyoEveningSnapshot().milkyWayBandPoints
        XCTAssertFalse(points.isEmpty)
        for point in points {
            let cosine = point.upper.x * point.lower.x + point.upper.y * point.lower.y + point.upper.z * point.lower.z
            let widthDegrees = acos(max(-1, min(1, cosine))) * 180 / .pi
            // 端は銀緯 ±幅の点なので、帯の向きによらず幅（角距離）が保たれる。
            XCTAssertGreaterThan(widthDegrees, 5)
        }
    }

    // MARK: - 星座線の切り詰め

    func test_GnomonicProjectionMath_clippedToNearPlane_keepsVisiblePart() throws {
        let forward = (x: 0.0, y: 1.0, z: 0.0)
        let front = (x: 0.0, y: 1.0, z: 0.0)
        let behind = (x: 1.0, y: -0.5, z: 0.0)

        let whole = try XCTUnwrap(
            GnomonicProjectionMath.clippedToNearPlane(start: front, end: front, forward: forward)
        )
        XCTAssertEqual(whole.end.y, 1)

        let clipped = try XCTUnwrap(
            GnomonicProjectionMath.clippedToNearPlane(start: front, end: behind, forward: forward)
        )
        XCTAssertEqual(clipped.start.y, 1)
        XCTAssertGreaterThan(clipped.end.y, GnomonicProjectionMath.minimumProjectableDot)
        XCTAssertLessThan(clipped.end.y, 0.11)

        let reversed = try XCTUnwrap(
            GnomonicProjectionMath.clippedToNearPlane(start: behind, end: front, forward: forward)
        )
        XCTAssertEqual(reversed.start.x, clipped.end.x, accuracy: 1e-12)

        XCTAssertNil(GnomonicProjectionMath.clippedToNearPlane(start: behind, end: behind, forward: forward))
    }

    // MARK: - ラベル配置

    func test_optimizedPlacements_dropsLabelsWhoseAnchorIsOffCanvas() {
        let placements = ConstellationLabelLayoutEngine.optimizedPlacements(
            candidates: [
                ConstellationLabelCandidate(name: "画面内", anchor: CGPoint(x: 200, y: 150), priority: 10),
                ConstellationLabelCandidate(name: "左の外", anchor: CGPoint(x: -300, y: 150), priority: 90),
                ConstellationLabelCandidate(name: "下の外", anchor: CGPoint(x: 200, y: 900), priority: 80)
            ],
            canvasSize: CGSize(width: 400, height: 300)
        )
        XCTAssertEqual(placements.map(\.name), ["画面内"])
    }

    func test_optimizedPlacements_avoidsOccupiedRectsAndTopInset() throws {
        let anchor = CGPoint(x: 200, y: 150)
        let size = CGSize(width: 400, height: 300)
        let free = try XCTUnwrap(
            ConstellationLabelLayoutEngine.optimizedPlacements(
                candidates: [ConstellationLabelCandidate(name: "オリオン座", anchor: anchor, priority: 1)],
                canvasSize: size
            ).first
        )
        let occupied = free.bounds
        let moved = ConstellationLabelLayoutEngine.optimizedPlacements(
            candidates: [ConstellationLabelCandidate(name: "オリオン座", anchor: anchor, priority: 1)],
            canvasSize: size,
            occupiedRects: [occupied]
        )
        for placement in moved {
            XCTAssertFalse(placement.bounds.intersects(occupied))
        }

        let belowHeader = ConstellationLabelLayoutEngine.optimizedPlacements(
            candidates: [ConstellationLabelCandidate(name: "オリオン座", anchor: CGPoint(x: 200, y: 110), priority: 1)],
            canvasSize: size,
            reservedTopInset: 100
        )
        for placement in belowHeader {
            XCTAssertGreaterThanOrEqual(placement.bounds.minY, 100)
        }
        // ヘッダーの領域にある星座には名前を付けない。
        XCTAssertTrue(
            ConstellationLabelLayoutEngine.optimizedPlacements(
                candidates: [ConstellationLabelCandidate(name: "オリオン座", anchor: CGPoint(x: 200, y: 20), priority: 1)],
                canvasSize: size,
                reservedTopInset: 100
            ).isEmpty
        )
    }

    func test_sideLabelPlacement_flipsLeftOrSkipsNearEdges() throws {
        let canvas = CGSize(width: 300, height: 200)
        let label = CGSize(width: 80, height: 14)

        let right = try XCTUnwrap(
            StarMapCanvasView.sideLabelPlacement(
                for: CGPoint(x: 100, y: 100), objectRadius: 10, labelSize: label, canvasSize: canvas
            )
        )
        XCTAssertGreaterThan(right.bounds.minX, 100)

        let flipped = try XCTUnwrap(
            StarMapCanvasView.sideLabelPlacement(
                for: CGPoint(x: 280, y: 100), objectRadius: 10, labelSize: label, canvasSize: canvas
            )
        )
        XCTAssertLessThan(flipped.bounds.maxX, 280)
        XCTAssertGreaterThanOrEqual(flipped.bounds.minX, 0)

        // 天体が画面の左外にあると、名前の後半だけが見切れて出ていた。
        XCTAssertNil(
            StarMapCanvasView.sideLabelPlacement(
                for: CGPoint(x: -40, y: 100), objectRadius: 17, labelSize: label, canvasSize: canvas
            )
        )
        XCTAssertNil(
            StarMapCanvasView.sideLabelPlacement(
                for: CGPoint(x: 100, y: 198), objectRadius: 10, labelSize: label, canvasSize: canvas
            )
        )
    }

    // MARK: - 選択

    func test_StarMapSpatialIndex_nearest_prefersBrighterStarOverSlightlyCloserFaintStar() throws {
        func position(index: Int, magnitude: Double, azimuth: Double) -> StarPosition {
            StarPosition(
                catalogIndex: index,
                star: Star(name: "", ra: 0, dec: 0, magnitude: magnitude, colorIndex: nil),
                altitude: 45,
                azimuth: azimuth,
                precomputedColor: .white,
                colorBucket: 0
            )
        }
        // 方位角（度）をそのまま x 座標（pt）として投影する。
        let index = StarMapSpatialIndex(
            stars: [position(index: 0, magnitude: 0.5, azimuth: 108), position(index: 1, magnitude: 6, azimuth: 96)],
            projection: { _, azimuthRadians in CGPoint(x: azimuthRadians * 180 / .pi, y: 100) },
            canvasSize: CGSize(width: 300, height: 200),
            maxMagnitude: .infinity,
            minAltitude: 0
        )
        // 暗い星のほうが 4pt 近いが、明るい星を選ぶ。
        let nearest = try XCTUnwrap(index.nearest(to: CGPoint(x: 100, y: 100), threshold: 22))
        XCTAssertEqual(nearest.catalogIndex, 0)
        // 暗い星しか近くに無ければ暗い星を選べる。
        let faint = try XCTUnwrap(index.nearest(to: CGPoint(x: 90, y: 100), threshold: 12))
        XCTAssertEqual(faint.catalogIndex, 1)
    }

    func test_StarField_selectableStarPositions_includeNamedAndNakedEyeStars() async throws {
        let base = try makeTokyoEveningSnapshot()
        let viewModel = await makeSelectionViewModel(box: SnapshotBox(makeSnapshot(from: base, planets: [])))
        let limit = StarMapComputation.selectableUnnamedStarMagnitudeLimit
        let selectable = viewModel.starField.selectableStarPositions()

        XCTAssertFalse(selectable.isEmpty)
        for position in selectable {
            XCTAssertTrue(!position.star.name.isEmpty || position.star.magnitude <= limit)
        }
        XCTAssertGreaterThan(
            selectable.count,
            viewModel.starField.starPositions(maxMagnitude: 2.5).count
        )
    }

    func test_object_forStar_includesEquatorialCoordinatesAsDetail() async throws {
        let base = try makeTokyoEveningSnapshot()
        let viewModel = await makeSelectionViewModel(box: SnapshotBox(makeSnapshot(from: base, planets: [])))
        let position = try XCTUnwrap(viewModel.starField.selectableStarPositions().first)
        viewModel.select(.star(catalogIndex: position.catalogIndex))
        let detail = try XCTUnwrap(viewModel.selectedObject?.detail)
        XCTAssertEqual(detail, L10n.format("赤経 %.2f°  赤緯 %.2f°", position.star.ra, position.star.dec))
    }

    // MARK: - 慣性・ジャイロ

    func test_dragInertiaTranslation_ignoresSmallAndCapsLargeFlicks() throws {
        XCTAssertNil(StarMapCanvasView.dragInertiaTranslation(remaining: CGSize(width: 5, height: 5)))

        let capped = try XCTUnwrap(
            StarMapCanvasView.dragInertiaTranslation(remaining: CGSize(width: 3000, height: 4000))
        )
        XCTAssertEqual(hypot(capped.width, capped.height), StarMapLayout.dragInertiaMaximumDistance, accuracy: 1e-9)
        XCTAssertEqual(capped.width / capped.height, 0.75, accuracy: 1e-9)

        XCTAssertEqual(StarMapCanvasView.dragInertiaProgress(0), 0)
        XCTAssertEqual(StarMapCanvasView.dragInertiaProgress(1), 1)
        XCTAssertEqual(StarMapCanvasView.dragInertiaProgress(2), 1)
        XCTAssertGreaterThan(StarMapCanvasView.dragInertiaProgress(0.5), 0.5)
    }

    func test_StarMapMotionVectors_headingAzimuth_staysStableWhenDeviceLiesFlat() {
        // 視線が東の水平方向: 視線の方位と同じ。
        let level = StarMapMotionVectors(forward: (east: 1, north: 0, up: 0), screenUp: (east: 0, north: 0, up: 1))
        XCTAssertEqual(level.headingAzimuth, 90, accuracy: 1e-9)

        // 端末を水平に置き（視線は真下）、上端を東へ向ける。
        let flat = StarMapMotionVectors(forward: (east: 0, north: 0, up: -1), screenUp: (east: 1, north: 0, up: 0))
        XCTAssertEqual(flat.headingAzimuth, 90, accuracy: 1e-9)

        // 東を向いたまま真上を見上げると、画面の上方向は西を向く。
        let overhead = StarMapMotionVectors(forward: (east: 0, north: 0, up: 1), screenUp: (east: -1, north: 0, up: 0))
        XCTAssertEqual(overhead.headingAzimuth, 90, accuracy: 1e-9)

        // 途中の仰角でも同じ方位を返す。
        let tilted = StarMapMotionVectors(
            forward: (east: cos(Double.pi / 3), north: 0, up: -sin(Double.pi / 3)),
            screenUp: (east: sin(Double.pi / 3), north: 0, up: cos(Double.pi / 3))
        )
        XCTAssertEqual(tilted.headingAzimuth, 90, accuracy: 1e-9)
    }

    func test_StarMapMotionVectors_smoothedDeclination_approachesTargetGradually() {
        XCTAssertEqual(StarMapMotionVectors.smoothedDeclination(previous: nil, target: 353), -7, accuracy: 1e-9)
        XCTAssertEqual(StarMapMotionVectors.smoothedDeclination(previous: -7, target: -6), -6.9, accuracy: 1e-9)
        // 360° をまたぐ差も最短の向きで近づける。
        XCTAssertEqual(StarMapMotionVectors.smoothedDeclination(previous: 179, target: -179), 179.2, accuracy: 1e-9)
    }

    // MARK: - 時刻スライダー

    func test_timeSliderRange_isNeverEmpty() async throws {
        let base = try makeTokyoEveningSnapshot()
        let viewModel = await makeSelectionViewModel(box: SnapshotBox(makeSnapshot(from: base, planets: [])))
        XCTAssertLessThan(viewModel.timeSliderRange.lowerBound, viewModel.timeSliderRange.upperBound)
        XCTAssertEqual(viewModel.isTimeSliderAvailable, viewModel.timeSliderMaximumMinutes > 0)
    }

    // MARK: - ヒートバー

    func test_ObservationHeatBar_conditionStateText_describesThinMoonAsNegligible() {
        XCTAssertEqual(
            ObservationHeatBarView.conditionStateText(moonAltitude: 30, moonPhase: 0.02, sunAltitude: -30),
            L10n.tr("月明かりの影響はほぼありません")
        )
    }

    func test_ObservationHeatBar_legendItems_haveDistinctShortLabels() {
        let items = ObservationHeatBarView.legendItems
        XCTAssertEqual(items.count, 4)
        XCTAssertEqual(Set(items.map(\.shortLabel)).count, 4)
    }
}

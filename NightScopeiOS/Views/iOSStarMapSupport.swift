import SwiftUI
@preconcurrency import AVFoundation
import CoreLocation
import CoreMedia
import Synchronization
import CoreMotion
import UIKit

/// 星空タブの操作状態を header overlay に渡す。
struct iOSStarMapControlState {
    let displaySettings: StarMapDisplaySettings
    let canEnableGyroMode: Bool
    let isGyroMode: Bool
    let isCameraBackgroundVisible: Bool
    let canToggleCameraBackground: Bool
    let cameraButtonHelpText: String
    let cameraButtonHintText: String
    let displayedCameraNotice: CameraNotice?
    let terrainFetchState: StarMapTerrainFetchState

    /// 地形取得状態の色。取得済みは流星群と同じ強調色、失敗は警告色。
    var terrainStatusColor: Color {
        switch terrainFetchState {
        case .idle, .loading:
            .white.opacity(0.7)
        case .available:
            StarMapPalette.meteorAccent
        case .unavailable:
            .orange
        }
    }
}

/// 星空タブの上部に重ねる操作パネル。
struct iOSStarMapHeaderOverlay: View {
    let controlState: iOSStarMapControlState
    let onOpenDisplaySettings: () -> Void
    let onToggleCameraBackground: () -> Void
    let onToggleGyroMode: () -> Void
    /// 視点を北向きへ戻す。タッチ操作のときだけボタンを出す（ジャイロ操作中は端末の向きが視点になる）。
    let onFaceNorth: () -> Void
    let onOpenSettings: () -> Void
    /// 表示中の案内をユーザーが閉じられるときに渡す。nil なら閉じるボタンを出さない。
    var onDismissNotice: (() -> Void)? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    /// 星空やカメラ映像の上に載せる補助テキストの色。「コントラストを上げる」では不透明の白にする。
    private var secondaryTextColor: Color {
        colorSchemeContrast == .increased
            ? .white
            : .white.opacity(IOSDesignTokens.Header.secondaryTextOpacity)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            iOSTabHeaderView(
                title: L10n.tr("星空"),
                titleColor: .white,
                subtitleColor: secondaryTextColor,
                horizontalPadding: Spacing.xs
            ) {
                terrainStatusLabel
            } trailing: {
                GlassEffectContainer {
                    HStack(spacing: Spacing.xs) {
                        if !controlState.isGyroMode {
                            faceNorthButton
                        }
                        displaySettingsButton
                        cameraBackgroundButton
                        gyroToggleButton
                    }
                }
            }

            if let notice = controlState.displayedCameraNotice {
                iOSStarMapNoticeCard(
                    notice: notice,
                    secondaryTextColor: secondaryTextColor,
                    onOpenSettings: onOpenSettings,
                    onDismiss: onDismissNotice
                )
            }
        }
    }

    /// 地形データの取得状態。下部パネルから上部オーバーレイへ移設した。
    private var terrainStatusLabel: some View {
        HStack(spacing: IOSDesignTokens.StarMap.statusIconSpacing) {
            Image(systemName: controlState.terrainFetchState.systemImageName)
                .font(.caption2)
            Text(controlState.terrainFetchState.statusText)
                .font(.caption2)
        }
        .foregroundStyle(controlState.terrainStatusColor)
        .lineLimit(1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L10n.format("地形データ状態: %@", controlState.terrainFetchState.statusText))
    }

    private var faceNorthButton: some View {
        Button(action: onFaceNorth) {
            Image(systemName: "location.north.line")
                .iOSHeaderButtonGlyph()
        }
        .iOSHeaderGlassButtonStyle()
        .help(L10n.tr("北を向く"))
        .accessibilityLabel(L10n.tr("北を向く"))
        .accessibilityHint(L10n.tr("視点を北向きに戻します"))
    }

    private var displaySettingsButton: some View {
        Button(action: onOpenDisplaySettings) {
            Image(systemName: "slider.horizontal.3")
                .iOSHeaderButtonGlyph()
        }
        .iOSHeaderGlassButtonStyle()
        .help(L10n.tr("星空の表示設定を開く"))
        .accessibilityLabel(L10n.tr("星空の表示設定"))
        .accessibilityValue(
            L10n.format(
                "星の表示数 %@、星座線 %@、星座名 %@、惑星 %@、流星群 %@、天の川 %@",
                controlState.displaySettings.density.title,
                controlState.displaySettings.showsConstellationLines ? L10n.tr("オン") : L10n.tr("オフ"),
                controlState.displaySettings.showsConstellationLabels ? L10n.tr("オン") : L10n.tr("オフ"),
                controlState.displaySettings.showsPlanets ? L10n.tr("オン") : L10n.tr("オフ"),
                controlState.displaySettings.showsMeteorShowers ? L10n.tr("オン") : L10n.tr("オフ"),
                controlState.displaySettings.showsMilkyWay ? L10n.tr("オン") : L10n.tr("オフ")
            )
        )
        .accessibilityHint(L10n.tr("星の表示数や星図レイヤーの表示を変更します"))
    }

    private var cameraBackgroundButton: some View {
        Button(action: onToggleCameraBackground) {
            toggleIcon(
                systemName: controlState.isCameraBackgroundVisible ? "camera.fill" : "camera",
                isActive: controlState.isCameraBackgroundVisible
            )
        }
        .iOSHeaderGlassButtonStyle()
        .help(controlState.cameraButtonHelpText)
        .accessibilityLabel(
            controlState.isCameraBackgroundVisible
                ? L10n.tr("カメラ背景をオフにする")
                : L10n.tr("カメラ背景をオンにする")
        )
        .accessibilityValue(controlState.isCameraBackgroundVisible ? L10n.tr("オン") : L10n.tr("オフ"))
        .accessibilityHint(controlState.cameraButtonHintText)
        .disabled(!controlState.canToggleCameraBackground)
    }

    private var gyroToggleButton: some View {
        Button(action: onToggleGyroMode) {
            toggleIcon(
                systemName: controlState.isGyroMode ? "gyroscope" : "hand.draw",
                isActive: controlState.isGyroMode
            )
        }
        .iOSHeaderGlassButtonStyle()
        .help(controlState.isGyroMode ? L10n.tr("タッチ操作に切り替える") : L10n.tr("ジャイロ操作に切り替える"))
        .accessibilityLabel(
            controlState.isGyroMode
                ? L10n.tr("タッチ操作に切り替える")
                : L10n.tr("ジャイロ操作に切り替える")
        )
        .accessibilityHint(
            controlState.canEnableGyroMode ? "" : L10n.tr("この端末ではモーションセンサーを利用できません")
        )
    }

    @ViewBuilder
    private func toggleIcon(systemName: String, isActive: Bool) -> some View {
        let icon = Image(systemName: systemName)
            .iOSHeaderButtonGlyph()

        if reduceMotion {
            icon
        } else {
            icon.symbolEffect(.bounce, value: isActive)
        }
    }
}

/// 星空表示設定を編集する sheet。
struct iOSStarMapDisplaySettingsSheetView: View {
    let motionController: StarMapMotionController
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                StarMapDisplaySettingsSection()
                Section(L10n.tr("コンパス")) {
                    NavigationLink {
                        iOSCompassCalibrationView(motionController: motionController)
                    } label: {
                        Label(L10n.tr("コンパスキャリブレーション"), systemImage: "location.north.fill")
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle(L10n.tr("星空の表示設定"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(L10n.tr("完了")) {
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

/// カメラやモーションセンサーの注意メッセージを表示するカード。
private struct iOSStarMapNoticeCard: View {
    let notice: CameraNotice
    let secondaryTextColor: Color
    let onOpenSettings: () -> Void
    let onDismiss: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            HStack(alignment: .top, spacing: Spacing.xs) {
                Label(notice.title, systemImage: notice.symbolName)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                Spacer(minLength: 0)
                if let onDismiss {
                    Button(action: onDismiss) {
                        Image(systemName: "xmark")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(secondaryTextColor)
                            .frame(
                                width: IOSDesignTokens.minimumTapTarget,
                                height: IOSDesignTokens.minimumTapTarget,
                                alignment: .topTrailing
                            )
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(L10n.tr("閉じる"))
                }
            }
            Text(notice.message)
                .font(.caption)
                .foregroundStyle(secondaryTextColor)
            if notice.showsSettingsButton {
                Button(L10n.tr("設定を開く"), action: onOpenSettings)
                    .buttonStyle(.glass)
                    .accessibilityHint(L10n.format("%@ の設定画面を開きます", AppDisplayName.current))
            }
        }
        .padding(.horizontal, Spacing.sm)
        .padding(.vertical, Spacing.sm)
        .iOSMaterialPanel(
            isGlass: true,
            cornerRadius: Layout.cardCornerRadius,
            showsBorder: false
        )
    }
}

/// カメラ利用可否やモーションセンサーのエラーメッセージをまとめた通知。
struct CameraNotice: Equatable {
    let symbolName: String
    let title: String
    let message: String
    let showsSettingsButton: Bool

    static let cameraUnavailable = CameraNotice(
        symbolName: "camera.slash",
        title: L10n.tr("カメラ背景を利用できません"),
        message: L10n.tr("この環境では背面カメラを利用できないため、星空マップの通常背景を表示しています。"),
        showsSettingsButton: false
    )

    static let cameraRestricted = CameraNotice(
        symbolName: "hand.raised.fill",
        title: L10n.tr("カメラの使用が制限されています"),
        message: L10n.tr("スクリーンタイムやデバイス設定の制限により、この機能は利用できません。"),
        showsSettingsButton: false
    )

    static let cameraPermissionDenied = CameraNotice(
        symbolName: "camera.badge.ellipsis",
        title: L10n.tr("カメラのアクセスが必要です"),
        message: L10n.format(
            "ジャイロモード中に実景と星図を重ねるには、設定から %@ のカメラアクセスを許可してください。",
            AppDisplayName.current
        ),
        showsSettingsButton: true
    )

    static let motionUnavailable = CameraNotice(
        symbolName: "gyroscope",
        title: L10n.tr("ジャイロ操作を利用できません"),
        message: L10n.tr("モーションセンサーを利用できないため、タッチ操作で星空を表示しています。"),
        showsSettingsButton: false
    )

    static let magneticNorthFallback = CameraNotice(
        symbolName: "location.slash",
        title: L10n.tr("磁北を基準に表示しています"),
        message: L10n.format(
            "位置情報を利用できないため、星図の方位が真北から数度ずれることがあります。設定から %@ の位置情報を許可すると真北に合います。",
            AppDisplayName.current
        ),
        showsSettingsButton: true
    )

    static func cameraUnexpectedFailure(_ message: String) -> CameraNotice {
        CameraNotice(
            symbolName: "exclamationmark.triangle.fill",
            title: L10n.tr("カメラを開始できませんでした"),
            message: message,
            showsSettingsButton: false
        )
    }
}

@MainActor
/// CoreMotion と CLLocationManager を使って向き情報を管理する。
@Observable
final class StarMapMotionController: NSObject {
    // SwiftUI の @State は View を作り直すたびに初期値の式を評価する（使われるのは最初の 1 つだけ）。
    // 捨てられる側に CoreMotion・CoreLocation の生成を負わせないよう、初めて使うときに作る。
    // 止めるだけの処理では作らないよう、作成済みかどうかも持つ。
    @ObservationIgnored private var motionManagerIfCreated: CMMotionManager?
    @ObservationIgnored private var headingManagerIfCreated: CLLocationManager?
    private var motionManager: CMMotionManager {
        if let motionManagerIfCreated { return motionManagerIfCreated }
        let manager = CMMotionManager()
        motionManagerIfCreated = manager
        return manager
    }
    private var headingManager: CLLocationManager {
        if let headingManagerIfCreated { return headingManagerIfCreated }
        let manager = CLLocationManager()
        headingManagerIfCreated = manager
        return manager
    }
    /// 平滑化済みの姿勢ベクトル。天頂付近の方位・ロール反転を避けるためベクトルで平滑化する。
    @ObservationIgnored private var lastVectors: StarMapMotionVectors?
    @ObservationIgnored private var screenOrientation: StarMapScreenOrientation = .portrait
    /// `xMagneticNorthZVertical` 使用時の磁気偏角（真北 − 磁気北、度）。
    /// `xTrueNorthZVertical` では CoreMotion が WMM 補正済みのため不要。
    @ObservationIgnored private var latestMagneticDeclination: Double?
    /// 姿勢へ実際に足している磁気偏角。最新値へ少しずつ近づける。
    @ObservationIgnored private var appliedMagneticDeclination: Double?
    /// 位置情報を使えず、磁北基準のまま（真北への補正なし）で姿勢を出しているか。
    private(set) var isUsingUncorrectedMagneticNorth = false

    /// 最新の方位角（平滑化済み・磁気偏角補正済み・ユーザーオフセット未適用）。キャリブレーション UI が参照する。
    /// 45 Hz で変わるため、キャリブレーション UI の表示中だけ配信する（星空画面全体の再描画を避ける）。
    private(set) var calibrationAzimuth: Double = 0
    /// 配信の有無に関わらず保持する最新の方位角。
    @ObservationIgnored private var latestCalibrationAzimuth: Double = 0
    /// キャリブレーション UI が表示中か。true の間だけ `calibrationAzimuth` を毎回更新する。
    @ObservationIgnored private var isPublishingCalibrationAzimuth = false
    /// ユーザーが設定したコンパス補正量（度）。姿勢更新のたびに UserDefaults を読まないようキャッシュする。
    @ObservationIgnored private(set) var compassAzimuthOffset: Double = StarMapMotionController.loadCompassAzimuthOffset()
    @ObservationIgnored private var compassAzimuthOffsetObservationTask: Task<Void, Never>?
    /// 磁気精度（度単位、低いほど精度良好）。`xTrueNorthZVertical` 使用時は nil。
    private(set) var headingAccuracy: Double? = nil
    /// モーション更新が稼働中かどうか。キャリブレーションボタンの有効/無効制御に使う。
    private(set) var isMotionActive: Bool = false

    deinit {
        compassAzimuthOffsetObservationTask?.cancel()
    }

    var canEnableGyroMode: Bool {
        motionManager.isDeviceMotionAvailable && !candidateReferenceFrames.isEmpty
    }

    /// モーション更新を要求済みか。最初の姿勢が届く前でも true になる点が `isMotionActive` と違う。
    var isRunning: Bool {
        motionManagerIfCreated?.isDeviceMotionActive ?? false
    }

    /// キャリブレーション UI の表示状態に合わせて方位角の配信を切り替える。
    func setCalibrationAzimuthPublishing(_ isEnabled: Bool) {
        isPublishingCalibrationAzimuth = isEnabled
        if isEnabled, calibrationAzimuth != latestCalibrationAzimuth {
            calibrationAzimuth = latestCalibrationAzimuth
        }
    }

    private static func loadCompassAzimuthOffset() -> Double {
        UserDefaults.standard.double(forKey: StarMapDisplaySettings.compassAzimuthOffsetDefaultsKey)
    }

    /// コンパス補正量の変更（キャリブレーション画面での保存など）を購読してキャッシュを更新する。
    private func observeCompassAzimuthOffsetIfNeeded() {
        compassAzimuthOffset = Self.loadCompassAzimuthOffset()
        guard compassAzimuthOffsetObservationTask == nil else { return }
        let changes = NotificationCenter.default.userDefaultsChanges()
        compassAzimuthOffsetObservationTask = Task { [weak self] in
            for await _ in changes {
                guard let self else { return }
                self.compassAzimuthOffset = Self.loadCompassAzimuthOffset()
            }
        }
    }

    /// 位置情報の利用が許可されているか。`xTrueNorthZVertical` は位置情報が必要で、
    /// 未許可のまま開始すると CoreMotion がエラーを返すため判定に使う。
    private var isLocationAuthorized: Bool {
        switch headingManager.authorizationStatus {
        case .authorizedWhenInUse, .authorizedAlways:
            true
        default:
            false
        }
    }

    /// 優先順に並べた利用可能な基準座標系。真北系は位置情報が許可されている場合のみ候補にする。
    private var candidateReferenceFrames: [CMAttitudeReferenceFrame] {
        let availableFrames = CMMotionManager.availableAttitudeReferenceFrames()
        var frames: [CMAttitudeReferenceFrame] = []

        if availableFrames.contains(.xTrueNorthZVertical), isLocationAuthorized {
            frames.append(.xTrueNorthZVertical)
        }
        if availableFrames.contains(.xMagneticNorthZVertical) {
            frames.append(.xMagneticNorthZVertical)
        }

        return frames
    }

    func start(
        onPoseUpdate: @escaping (StarMapMotionPose) -> Void,
        onFailure: @escaping () -> Void
    ) {
        let frames = candidateReferenceFrames
        guard !frames.isEmpty, motionManager.isDeviceMotionAvailable else {
            onFailure()
            return
        }
        guard !motionManager.isDeviceMotionActive else { return }

        observeCompassAzimuthOffsetIfNeeded()
        startUpdates(
            referenceFrames: frames,
            onPoseUpdate: onPoseUpdate,
            onFailure: onFailure
        )
    }

    /// 先頭の基準座標系でモーション更新を開始し、エラー時は次の候補（磁北系）へフォールバックする。
    private func startUpdates(
        referenceFrames: [CMAttitudeReferenceFrame],
        onPoseUpdate: @escaping (StarMapMotionPose) -> Void,
        onFailure: @escaping () -> Void
    ) {
        guard let referenceFrame = referenceFrames.first else {
            onFailure()
            return
        }
        let fallbackFrames = Array(referenceFrames.dropFirst())

        lastVectors = nil
        // 位置情報が無いと CLHeading の真北方位も得られず、磁気偏角を補正できない。
        let isUncorrected = referenceFrame == .xMagneticNorthZVertical && !isLocationAuthorized
        if isUsingUncorrectedMagneticNorth != isUncorrected {
            isUsingUncorrectedMagneticNorth = isUncorrected
        }

        // xMagneticNorthZVertical 使用時のみ CLHeading で磁気偏角を補正する。
        // xTrueNorthZVertical は CoreMotion が WMM 補正済みのため CLHeading 不要。
        if referenceFrame == .xMagneticNorthZVertical {
            headingManager.delegate = self
            headingManager.headingFilter = 0
            headingManager.startUpdatingHeading()
        } else {
            headingManager.stopUpdatingHeading()
        }

        motionManager.deviceMotionUpdateInterval = 1.0 / 45
        motionManager.startDeviceMotionUpdates(
            using: referenceFrame,
            to: .main
        ) { [weak self] motion, error in
            guard let self else { return }

            if error != nil {
                // 真北系が失敗した場合（位置情報の権限なし等）は磁北系で再開する。
                self.stop()
                if fallbackFrames.isEmpty {
                    onFailure()
                } else {
                    self.startUpdates(
                        referenceFrames: fallbackFrames,
                        onPoseUpdate: onPoseUpdate,
                        onFailure: onFailure
                    )
                }
                return
            }

            guard let motion else { return }

            let rawVectors = StarMapMotionVectors.make(
                rotationMatrix: StarMapMotionMatrix(rotationMatrix: motion.attitude.rotationMatrix),
                screenOrientation: self.screenOrientation
            )
            // 方位・ロールを個別に平滑化すると天頂付近で 180° 反転して回転・跳躍するため、
            // 視線方向と画面上方向のベクトルを平滑化してから姿勢へ変換する。
            let smoothedVectors = StarMapMotionVectors.smoothed(previous: self.lastVectors, next: rawVectors)
            self.lastVectors = smoothedVectors
            let smoothedPose = smoothedVectors.pose

            // xMagneticNorthZVertical 使用時のみ磁気偏角を加算して真北基準に補正する。
            // 鉛直軸まわりの回転なのでロールはそのまま保たれる。
            let correctedPose: StarMapMotionPose
            var appliedDeclination = 0.0
            if referenceFrame == .xMagneticNorthZVertical,
               let declination = self.latestMagneticDeclination {
                let smoothedDeclination = StarMapMotionVectors.smoothedDeclination(
                    previous: self.appliedMagneticDeclination, target: declination
                )
                self.appliedMagneticDeclination = smoothedDeclination
                appliedDeclination = smoothedDeclination
                correctedPose = StarMapMotionPose(
                    azimuth: smoothedPose.azimuth + smoothedDeclination,
                    altitude: smoothedPose.altitude,
                    roll: smoothedPose.roll
                )
            } else {
                correctedPose = smoothedPose
            }

            // 補正用の方位は端末を水平に寝かせても安定する向きを使う（視線の方位は真下を向くと定まらない）。
            let calibrationAzimuth = StarMapMotionPose.normalizedAzimuth(
                smoothedVectors.headingAzimuth + appliedDeclination
            )
            self.latestCalibrationAzimuth = calibrationAzimuth
            if self.isPublishingCalibrationAzimuth {
                self.calibrationAzimuth = calibrationAzimuth
            }
            if !self.isMotionActive { self.isMotionActive = true }
            onPoseUpdate(correctedPose)
        }
    }

    func updateScreenOrientation(_ screenOrientation: StarMapScreenOrientation) {
        self.screenOrientation = screenOrientation
    }

    func stop() {
        motionManagerIfCreated?.stopDeviceMotionUpdates()
        headingManagerIfCreated?.stopUpdatingHeading()
        lastVectors = nil
        latestMagneticDeclination = nil
        appliedMagneticDeclination = nil
        if isUsingUncorrectedMagneticNorth { isUsingUncorrectedMagneticNorth = false }
        isMotionActive = false
        headingAccuracy = nil
        // calibrationAzimuth はリセットしない。次回 start() 後の最初のコールバックで isMotionActive が
        // true になるまで補正ボタンは無効状態のまま保持されるため、古い値で誤補正するリスクはない。
    }
}

// MARK: - 位置情報デリゲート

extension StarMapMotionController: CLLocationManagerDelegate {
    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateHeading newHeading: CLHeading) {
        guard newHeading.headingAccuracy >= 0 else { return }

        // 磁気偏角 = 真北 − 磁気北。rawPose.azimuth（磁気北基準）に加算することで真北基準へ補正する。
        // 位置情報が未許可だと trueHeading は負値になるため、その場合は偏角を更新せず磁北基準のまま扱う。
        let declination: Double? = newHeading.trueHeading >= 0
            ? newHeading.trueHeading - newHeading.magneticHeading
            : nil
        let accuracy = newHeading.headingAccuracy
        Task { @MainActor [weak self] in
            if let declination {
                self?.latestMagneticDeclination = declination
            }
            let newAccuracy: Double? = accuracy >= 0 ? accuracy : nil
            // headingFilter = 0 で頻繁に届くため、値が変わったときだけ配信する。
            if self?.headingAccuracy != newAccuracy {
                self?.headingAccuracy = newAccuracy
            }
        }
    }
}

@MainActor
/// AVFoundation のカメラセッションを管理する。
@Observable
final class StarMapCameraController: NSObject {
    private(set) var authorizationStatus: AVAuthorizationStatus
    private(set) var hasCameraHardware: Bool
    private(set) var lastErrorMessage: String?
    private(set) var cameraFieldOfView: StarMapCameraFieldOfView?

    let session = AVCaptureSession()
    var previewDevice: AVCaptureDevice? { Self.currentBackCameraDevice() }

    private let sessionQueue = DispatchQueue(label: "NightScope.StarMapCameraSession")
    /// sessionQueue 上の nonisolated 処理からも参照するため Mutex で保護する。
    private let activationState = Mutex(StarMapCameraSessionActivationState())
    @ObservationIgnored private var hasConfiguredSession = false
    @ObservationIgnored private var isConfiguringSession = false

    override init() {
        authorizationStatus = AVCaptureDevice.authorizationStatus(for: .video)
        hasCameraHardware = Self.currentBackCameraDevice() != nil
        cameraFieldOfView = Self.currentCameraFieldOfView()
        super.init()
        observeSessionNotifications()
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    func refreshAuthorizationStatus() {
        authorizationStatus = AVCaptureDevice.authorizationStatus(for: .video)
        hasCameraHardware = Self.currentBackCameraDevice() != nil
        cameraFieldOfView = Self.currentCameraFieldOfView()
    }

    func requestAccess() async -> Bool {
        let currentStatus = AVCaptureDevice.authorizationStatus(for: .video)
        authorizationStatus = currentStatus

        switch currentStatus {
        case .authorized:
            return true
        case .notDetermined:
            let granted = await withCheckedContinuation { continuation in
                AVCaptureDevice.requestAccess(for: .video) { granted in
                    continuation.resume(returning: granted)
                }
            }
            authorizationStatus = AVCaptureDevice.authorizationStatus(for: .video)
            return granted
        case .denied, .restricted:
            return false
        @unknown default:
            return false
        }
    }

    func setSessionActive(_ isActive: Bool) {
        let shouldActivateSession = isActive
            && hasCameraHardware
            && authorizationStatus == .authorized
        let activationGeneration = updateActivationState(
            isActive: shouldActivateSession
        )

        if shouldActivateSession {
            ensureSessionConfigured()
        } else {
            stopSessionIfNeeded(for: activationGeneration)
        }
    }

    private func ensureSessionConfigured() {
        if hasConfiguredSession {
            requestSessionStartIfNeeded()
            return
        }
        guard !isConfiguringSession else { return }
        isConfiguringSession = true
        // 前回の失敗を消し、再試行が同じエラーで失敗しても onChange が発火するようにする。
        lastErrorMessage = nil

        let session = session
        sessionQueue.async {
            guard let device = Self.currentBackCameraDevice() else {
                Task { @MainActor in
                    self.hasCameraHardware = false
                    self.hasConfiguredSession = false
                    self.isConfiguringSession = false
                    self.cameraFieldOfView = nil
                    self.lastErrorMessage = L10n.tr("背面カメラを利用できないため、カメラ背景を開始できません。")
                }
                return
            }

            do {
                let input = try AVCaptureDeviceInput(device: device)
                session.beginConfiguration()
                session.sessionPreset = .high

                if session.inputs.isEmpty {
                    guard session.canAddInput(input) else {
                        session.commitConfiguration()
                        Task { @MainActor in
                            self.hasConfiguredSession = false
                            self.isConfiguringSession = false
                            self.lastErrorMessage = L10n.tr("カメラ入力を追加できませんでした。")
                        }
                        return
                    }

                    session.addInput(input)
                }

                session.commitConfiguration()

                // Raise exposure for nighttime stargazing
                if device.isExposureModeSupported(.continuousAutoExposure),
                   (try? device.lockForConfiguration()) != nil {
                    device.exposureMode = .continuousAutoExposure
                    device.setExposureTargetBias(min(1.5, device.maxExposureTargetBias), completionHandler: nil)
                    device.unlockForConfiguration()
                }

                let cameraFieldOfView = Self.makeCameraFieldOfView(for: device)

                Task { @MainActor in
                    self.hasConfiguredSession = true
                    self.isConfiguringSession = false
                    self.cameraFieldOfView = cameraFieldOfView
                    self.requestSessionStartIfNeeded()
                }
            } catch {
                Task { @MainActor in
                    self.hasConfiguredSession = false
                    self.isConfiguringSession = false
                    self.cameraFieldOfView = nil
                    self.lastErrorMessage = L10n.tr("カメラの初期化に失敗しました。")
                }
            }
        }
    }

    nonisolated private static func currentBackCameraDevice() -> AVCaptureDevice? {
        AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back)
    }

    nonisolated private static func currentCameraFieldOfView() -> StarMapCameraFieldOfView? {
        guard let device = currentBackCameraDevice() else { return nil }
        return makeCameraFieldOfView(for: device)
    }

    nonisolated private static func makeCameraFieldOfView(for device: AVCaptureDevice) -> StarMapCameraFieldOfView {
        let dimensions = CMVideoFormatDescriptionGetDimensions(device.activeFormat.formatDescription)
        // videoFieldOfView はセンサー横長向きの水平視野角（Apple ドキュメント記載）であり、対角視野角ではない。
        return StarMapCameraFieldOfView(
            landscapeHorizontalDegrees: Double(device.activeFormat.videoFieldOfView),
            sensorWidth: dimensions.width,
            sensorHeight: dimensions.height
        )
    }

    private func requestSessionStartIfNeeded() {
        guard let activationGeneration = currentActivationGenerationIfActive() else { return }
        startSessionIfNeeded(for: activationGeneration)
    }

    private func startSessionIfNeeded(for activationGeneration: UInt) {
        let session = session
        sessionQueue.async {
            guard self.matchesActivationState(
                generation: activationGeneration,
                isActive: true
            ) else { return }
            guard !session.isRunning else { return }
            Task { @MainActor in
                self.lastErrorMessage = nil
            }
            session.startRunning()
        }
    }

    private func stopSessionIfNeeded(for activationGeneration: UInt) {
        let session = session
        sessionQueue.async {
            guard self.matchesActivationState(
                generation: activationGeneration,
                isActive: false
            ) else { return }
            guard session.isRunning else { return }
            session.stopRunning()
        }
    }

    private func updateActivationState(isActive: Bool) -> UInt {
        activationState.withLock { $0.update(isActive: isActive) }
    }

    private func currentActivationGenerationIfActive() -> UInt? {
        activationState.withLock { $0.isActive ? $0.generation : nil }
    }

    nonisolated private func matchesActivationState(generation: UInt, isActive: Bool) -> Bool {
        activationState.withLock { $0.matches(generation: generation, isActive: isActive) }
    }

    private func observeSessionNotifications() {
        let center = NotificationCenter.default
        center.addObserver(
            self,
            selector: #selector(handleSessionRuntimeErrorNotification(_:)),
            name: AVCaptureSession.runtimeErrorNotification,
            object: session
        )
        center.addObserver(
            self,
            selector: #selector(handleSessionInterruptionEndedNotification),
            name: AVCaptureSession.interruptionEndedNotification,
            object: session
        )
    }

    @objc nonisolated private func handleSessionRuntimeErrorNotification(_ notification: Notification) {
        let errorCode = (notification.userInfo?[AVCaptureSessionErrorKey] as? AVError)?.code
        Task { @MainActor [weak self, errorCode] in
            self?.handleSessionRuntimeError(errorCode: errorCode)
        }
    }

    @objc nonisolated private func handleSessionInterruptionEndedNotification() {
        Task { @MainActor [weak self] in
            self?.handleSessionInterruptionEnded()
        }
    }

    private func handleSessionRuntimeError(errorCode: AVError.Code?) {
        hasConfiguredSession = false

        guard let errorCode else {
            guard currentActivationGenerationIfActive() != nil else { return }
            lastErrorMessage = L10n.tr("カメラの実行中にエラーが発生しました。")
            return
        }

        if errorCode == .mediaServicesWereReset {
            lastErrorMessage = nil
            guard currentActivationGenerationIfActive() != nil else { return }
            ensureSessionConfigured()
            return
        }

        guard currentActivationGenerationIfActive() != nil else { return }
        lastErrorMessage = L10n.tr("カメラの実行中にエラーが発生しました。")
    }

    private func handleSessionInterruptionEnded() {
        guard currentActivationGenerationIfActive() != nil else { return }
        ensureSessionConfigured()
    }
}

/// AVCaptureVideoPreviewLayer を SwiftUI で使うためのラッパー。
struct StarMapCameraPreviewView: UIViewRepresentable {
    let session: AVCaptureSession
    let screenOrientation: StarMapScreenOrientation
    let videoDevice: AVCaptureDevice?

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.configure(
            session: session,
            screenOrientation: screenOrientation,
            videoDevice: videoDevice
        )
        return view
    }

    func updateUIView(_ uiView: PreviewView, context: Context) {
        uiView.configure(
            session: session,
            screenOrientation: screenOrientation,
            videoDevice: videoDevice
        )
    }

    /// 端末の向きとカメラプレビュー回転を同期する UIView。
    final class PreviewView: UIView {
        private var screenOrientation: StarMapScreenOrientation = .portrait
        private var videoDevice: AVCaptureDevice?
        private var rotationCoordinator: AVCaptureDevice.RotationCoordinator?
        private var rotationObserver: NSKeyValueObservation?

        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }

        var previewLayer: AVCaptureVideoPreviewLayer {
            layer as! AVCaptureVideoPreviewLayer
        }

        func configure(
            session: AVCaptureSession,
            screenOrientation: StarMapScreenOrientation,
            videoDevice: AVCaptureDevice?
        ) {
            previewLayer.videoGravity = .resizeAspectFill
            if previewLayer.session !== session {
                previewLayer.session = session
            }
            self.screenOrientation = screenOrientation
            updateRotationCoordinatorIfNeeded(videoDevice: videoDevice)
            updatePreviewRotation()
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            rebuildRotationCoordinator()
            updatePreviewRotation()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            updatePreviewRotation()
        }

        private func updateRotationCoordinatorIfNeeded(videoDevice: AVCaptureDevice?) {
            guard self.videoDevice?.uniqueID != videoDevice?.uniqueID || rotationCoordinator == nil else {
                return
            }

            self.videoDevice = videoDevice
            rebuildRotationCoordinator()
        }

        private func rebuildRotationCoordinator() {
            rotationObserver = nil
            rotationCoordinator = nil

            guard let videoDevice else { return }

            let rotationCoordinator = AVCaptureDevice.RotationCoordinator(
                device: videoDevice,
                previewLayer: previewLayer
            )
            self.rotationCoordinator = rotationCoordinator
            rotationObserver = rotationCoordinator.observe(
                \.videoRotationAngleForHorizonLevelPreview,
                options: [.initial, .new]
            ) { [weak self] _, _ in
                Task { @MainActor [weak self] in
                    self?.updatePreviewRotation()
                }
            }
        }

        private func updatePreviewRotation() {
            guard let connection = previewLayer.connection else { return }
            let rotationAngle = rotationCoordinator?.videoRotationAngleForHorizonLevelPreview
                ?? StarMapCameraPreviewRotation.fallbackAngle(for: screenOrientation)
            guard connection.isVideoRotationAngleSupported(rotationAngle) else { return }
            connection.videoRotationAngle = rotationAngle
        }
    }
}

/// UIInterfaceOrientation から星空表示用の向きを得る。
extension UIInterfaceOrientation {
    var starMapScreenOrientation: StarMapScreenOrientation {
        switch self {
        case .portrait:
            .portrait
        case .portraitUpsideDown:
            .portraitUpsideDown
        case .landscapeLeft:
            .landscapeLeft
        case .landscapeRight:
            .landscapeRight
        default:
            .portrait
        }
    }
}

private extension StarMapMotionMatrix {
    init(rotationMatrix: CMRotationMatrix) {
        self.init(
            m11: rotationMatrix.m11,
            m12: rotationMatrix.m12,
            m13: rotationMatrix.m13,
            m21: rotationMatrix.m21,
            m22: rotationMatrix.m22,
            m23: rotationMatrix.m23,
            m31: rotationMatrix.m31,
            m32: rotationMatrix.m32,
            m33: rotationMatrix.m33
        )
    }
}

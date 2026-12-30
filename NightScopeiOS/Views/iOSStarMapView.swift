import SwiftUI
@preconcurrency import AVFoundation
import UIKit

/// StarMapCameraController を初めて使うときに 1 回だけ作って保持する。
/// SwiftUI の @State は View を作り直すたびに初期値の式を評価する（使われるのは最初の 1 つだけ）ため、
/// AVCaptureSession の生成やカメラの検出を伴うコントローラを直接 @State に置かず、この入れ物を置く。
@MainActor
private final class StarMapCameraControllerBox {
    /// 作成済みのときだけ返す。止めるだけの処理で、使っていないコントローラを作らないために使う。
    private(set) var controllerIfCreated: StarMapCameraController?

    var controller: StarMapCameraController {
        if let controllerIfCreated { return controllerIfCreated }
        let controller = StarMapCameraController()
        controllerIfCreated = controller
        return controller
    }
}

// MARK: - 星空ビュー
/// 星空マップとカメラ背景、操作パネルを統合する画面。
struct iOSStarMapView: View {
    var viewModel: StarMapViewModel

    @State private var motionController = StarMapMotionController()
    @State private var cameraControllerBox = StarMapCameraControllerBox()
    @State private var isCameraBackgroundEnabled = false
    @State private var isPresentingDisplaySettings = false
    @State private var isRequestingCameraPermission = false
    @State private var cameraNotice: CameraNotice?
    /// ジャイロ操作を開始できなかったときの案内。ユーザーが閉じるか、開始に成功するまで出す。
    @State private var motionNotice: CameraNotice?
    /// 磁北基準で表示している旨の案内を閉じたか。ジャイロ操作を始め直すまで再表示しない。
    @State private var didDismissMagneticNorthNotice = false
    /// 上部ヘッダーの高さ。星座名がタイトルやボタンに重ならないよう、キャンバスへ渡す。
    @State private var topOverlayHeight: CGFloat = 0
    /// 「現在」を押すたびに増やし、触覚フィードバックを鳴らす。
    @State private var nowFeedbackTrigger = 0
    @State private var cameraPermissionRequestID = 0
    @State private var bottomControlPanelHeight: CGFloat = 0
    @State private var isPresentingDatePicker = false
    @State private var interfaceOrientation: UIInterfaceOrientation = .portrait
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL

    private var cameraController: StarMapCameraController { cameraControllerBox.controller }

    var body: some View {
        NavigationStack {
            GeometryReader { proxy in
                ZStack(alignment: .topLeading) {
                    backgroundLayer

                    StarMapCanvasView(
                        viewModel: viewModel,
                        showsCardinalOverlay: true,
                        cardinalOverlayBottomInset: cardinalOverlayBottomInset + proxy.safeAreaInsets.bottom,
                        backgroundColor: controlState.isCameraBackgroundVisible ? .clear : StarMapPalette.canvasBackground,
                        drawsDynamicSky: !controlState.isCameraBackgroundVisible,
                        horizonOverlayStyle: IOSDesignTokens.StarMap.horizonOverlayStyle,
                        fovOverride: cameraAlignedHorizontalFOV,
                        labelTopInset: proxy.safeAreaInsets.top + Spacing.sm + topOverlayHeight
                    )
                        .ignoresSafeArea(edges: [.top, .bottom])

                    topScrim(height: proxy.safeAreaInsets.top + Spacing.sm + topOverlayHeight)

                    topOverlaySection
                        .onGeometryChange(for: CGFloat.self) { proxy in
                            proxy.size.height
                        } action: { newHeight in
                            topOverlayHeight = newHeight
                        }
                        .padding(.horizontal, Spacing.sm)
                        .padding(.top, Spacing.sm)
                    // 選択中の天体のカードは下部パネルのすぐ上に積む。高さはまとめて測り、方位ラベルが隠れないようにする。
                    VStack(spacing: Spacing.xs) {
                        if let selectedObject = viewModel.selectedObject {
                            selectionCard(for: selectedObject)
                                .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .bottom)))
                        }
                        bottomControlPanel
                    }
                    .animation(reduceMotion ? nil : .standard, value: viewModel.selectionTarget)
                    .onGeometryChange(for: CGFloat.self) { proxy in
                        proxy.size.height
                    } action: { newHeight in
                        bottomControlPanelHeight = newHeight
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                }
            }
            // 星図は常に暗い背景（夜空またはカメラ映像）の上に描くため、操作パネルもダーク配色に固定する。
            .environment(\.colorScheme, .dark)
            .toolbarBackground(.hidden, for: .navigationBar)
            // ライト外観でも、暗い星空の上に明るいタブバーが浮かないようにする。
            .toolbarColorScheme(.dark, for: .tabBar)
        }
        .onAppear {
            // 初回は初期化、2 回目以降（タブ復帰）は不在中の地点変更などを反映して再計算する。
            viewModel.refreshPresentationOnAppear()
            updateInterfaceOrientation()
            cameraController.refreshAuthorizationStatus()
            syncMotionState()
            syncCameraSession()
        }
        .onDisappear {
            invalidatePendingCameraPermissionRequest()
            viewModel.finalizeTransientInteractionState()
            stopMotion()
            setIdleTimerDisabled(false)
            cameraControllerBox.controllerIfCreated?.setSessionActive(false)
        }
        .sensoryFeedback(.impact, trigger: viewModel.isGyroMode)
        .sensoryFeedback(.impact(weight: .light), trigger: isCameraBackgroundEnabled)
        .sensoryFeedback(.selection, trigger: nowFeedbackTrigger)
        .sensoryFeedback(.selection, trigger: viewModel.selectionTarget) { _, newTarget in
            // 選んだときだけ鳴らす（選択解除では鳴らさない）。
            newTarget != nil
        }
        .onChange(of: viewModel.isGyroMode) { handleGyroChange() }
        .onChange(of: isCameraBackgroundEnabled) { syncCameraSession() }
        .onChange(of: scenePhase) { _, newPhase in
            handleScenePhaseChange(newPhase)
        }
        // SwiftUI の onReceive は Publisher を受け取る API のため、通知の Publisher をそのまま使う（Combine は import しない）。
        // .task に移すとタブが隠れている間は購読が止まり、向きの変化を取りこぼすため onReceive のままにする。
        .onReceive(NotificationCenter.default.publisher(for: UIDevice.orientationDidChangeNotification)) { _ in
            // デバイスの向き通知はインターフェース回転の完了前に届くことがあるため、次のランループで読み直す。
            Task { @MainActor in
                updateInterfaceOrientation()
            }
        }
        .onChange(of: viewModel.canvasSize) { _, _ in
            // 回転完了後は描画領域サイズが変わるため、ここで確定したインターフェース向きを反映する。
            updateInterfaceOrientation()
        }
        .onChange(of: cameraController.authorizationStatus) { _, newStatus in
            handleCameraAuthorizationChange(newStatus)
        }
        .onChange(of: cameraController.lastErrorMessage) { _, newMessage in
            handleCameraErrorChange(newMessage)
        }
        .sheet(isPresented: $isPresentingDisplaySettings) {
            iOSStarMapDisplaySettingsSheetView(motionController: motionController)
                // 暗い星空の上に明るいシートが出ると暗順応を損なうため、外観モードによらずダークで出す。
                .preferredColorScheme(.dark)
        }
    }

    private var backgroundLayer: some View {
        ZStack {
            // カメラ背景を切り替えても、セッション再構成を避けるため preview は保持する。
            if cameraSessionState.shouldKeepPreviewAttached {
                ZStack {
                    StarMapCameraPreviewView(
                        session: cameraController.session,
                        screenOrientation: screenOrientation,
                        videoDevice: cameraController.previewDevice
                    )
                    .opacity(controlState.isCameraBackgroundVisible ? 1 : 0)
                    .accessibilityHidden(true)

                    LinearGradient(
                        colors: [
                            Color.black.opacity(0.28),
                            Color.black.opacity(0.08),
                            Color.black.opacity(0.22)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .opacity(controlState.isCameraBackgroundVisible ? 1 : 0)
                }
            }
            Color.black.opacity(controlState.isCameraBackgroundVisible ? 0.14 : 1)
        }
        .ignoresSafeArea()
    }

    /// ヘッダーの背後に敷く薄い影。明るい星や天の川の上でもタイトルとボタンを読みやすくする。
    private func topScrim(height: CGFloat) -> some View {
        // 画面全体に広げた透明な面の上端へ重ね、セーフエリアの外（画面の最上部）から敷く。
        Color.clear
            .overlay(alignment: .top) {
                LinearGradient(
                    colors: [.black.opacity(Self.topScrimOpacity), .clear],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: height + Self.topScrimFadeLength)
            }
            .ignoresSafeArea(edges: .top)
            .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private static let topScrimOpacity = 0.45
    /// ヘッダーの下端より先へ影を伸ばして消す長さ（pt）。
    private static let topScrimFadeLength: CGFloat = 32

    /// 磁北基準の案内を出しているか（ほかの案内が無く、まだ閉じていないとき）。
    private var isShowingMagneticNorthNotice: Bool {
        controlState.displayedCameraNotice == .magneticNorthFallback
    }

    private var noticeDismissAction: (() -> Void)? {
        if motionNotice != nil {
            return { motionNotice = nil }
        }
        if isShowingMagneticNorthNotice {
            return { didDismissMagneticNorthNotice = true }
        }
        return nil
    }

    private var topOverlaySection: some View {
        iOSStarMapHeaderOverlay(
            controlState: controlState,
            onOpenDisplaySettings: openDisplaySettings,
            onToggleCameraBackground: toggleCameraBackground,
            onToggleGyroMode: toggleGyroMode,
            onFaceNorth: faceNorth,
            onOpenSettings: openAppSettings,
            onDismissNotice: noticeDismissAction
        )
        .dynamicTypeSize(...IOSDesignTokens.StarMap.maximumOverlayTypeSize)
    }

    // MARK: - 下部コントロール

    /// 選択中の天体の情報カード。キャンバスの外側に置くため、星図のドラッグ・ピンチとは競合しない。
    private func selectionCard(for object: StarMapSelectedObject) -> some View {
        StarMapSelectionInfoView(object: object) {
            viewModel.clearSelection()
        }
        .padding(.leading, Spacing.sm)
        .padding(.trailing, Spacing.xxs)
        .padding(.vertical, Spacing.xxs)
        .iOSMaterialPanel(
            isGlass: true,
            cornerRadius: IOSDesignTokens.StarMap.panelCornerRadius,
            style: .continuous,
            showsBorder: false
        )
        .padding(.horizontal, Spacing.sm)
        .dynamicTypeSize(...IOSDesignTokens.StarMap.maximumOverlayTypeSize)
    }

    private var bottomControlPanel: some View {
        VStack(spacing: Spacing.xs) {
            primaryControlRow
            timelineRow
        }
        .padding(.horizontal, Spacing.sm)
        .padding(.vertical, IOSDesignTokens.StarMap.panelVerticalPadding)
        .iOSMaterialPanel(
            isGlass: true,
            cornerRadius: IOSDesignTokens.StarMap.panelCornerRadius,
            style: .continuous,
            showsBorder: false
        )
        .padding(.horizontal, Spacing.sm)
        .padding(.bottom, bottomControlBottomPadding)
        .dynamicTypeSize(...IOSDesignTokens.StarMap.maximumOverlayTypeSize)
    }

    private var bottomControlBottomPadding: CGFloat {
        Spacing.sm
    }

    private var cardinalOverlayBottomInset: CGFloat {
        // 下部パネルの実高さを使って、方位ラベルが重ならないようにする。
        max(
            StarMapLayout.cardinalLabelBottomInset,
            bottomControlPanelHeight + bottomControlBottomPadding
        )
    }

    /// 時刻・観測日・空の状況・「現在」を 1 行にまとめた主操作行。
    /// 大きな文字サイズで 1 行に収まらないときは、空の状況を 2 行目へ回す。
    private var primaryControlRow: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Spacing.xs) {
                timeAndDateControls
                Spacer(minLength: Spacing.xs)
                skyStatusLabel
                    .fixedSize()
                nowButton
            }
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: Spacing.xs) {
                    timeAndDateControls
                    Spacer(minLength: Spacing.xs)
                    nowButton
                }
                skyStatusLabel
            }
        }
    }

    private var timeAndDateControls: some View {
        HStack(spacing: Spacing.xs) {
            Text(viewModel.displayTimeString)
                .font(.title2.weight(.semibold).monospacedDigit())
                .foregroundStyle(.white)
                .lineLimit(1)
                .fixedSize()

            observationDateButton
        }
    }

    /// 観測日を示すコンパクトラベル。タップで DatePicker を popover 表示する。
    private var observationDateButton: some View {
        Button {
            isPresentingDatePicker = true
        } label: {
            HStack(spacing: IOSDesignTokens.StarMap.statusIconSpacing) {
                Text(viewModel.observationDate, format: observationDateLabelFormat)
                Image(systemName: "chevron.down")
                    .font(.caption2)
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .frame(minHeight: IOSDesignTokens.StarMap.minimumTapTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(L10n.tr("観測日"))
        .accessibilityValue(Text(viewModel.observationDate, format: observationDateAccessibilityFormat))
        .popover(isPresented: $isPresentingDatePicker) {
            // graphical の DatePicker は固有サイズを持たず、popover 内では極端に細く潰れるため
            // カレンダーが収まる固定枠を与える。
            DatePicker("", selection: observationDateBinding, displayedComponents: [.date])
                .labelsHidden()
                .datePickerStyle(.graphical)
                // 観測日は観測地のタイムゾーン基準の暦日なので、端末のタイムゾーンではなく観測地で表示・選択する。
                .environment(\.timeZone, viewModel.observationTimeZone)
                .frame(
                    width: IOSDesignTokens.StarMap.datePickerPopoverWidth,
                    height: IOSDesignTokens.StarMap.datePickerPopoverHeight
                )
                .padding(Spacing.sm)
                // 枠が固定のため、カレンダーがはみ出さない文字サイズで頭打ちにする。
                .dynamicTypeSize(...IOSDesignTokens.StarMap.datePickerMaximumTypeSize)
                .presentationCompactAdaptation(.popover)
        }
    }

    /// 現在時刻へ戻すカプセルボタン。見た目は 28pt、当たり判定は 44pt を確保する。
    private var nowButton: some View {
        Button {
            nowFeedbackTrigger += 1
            viewModel.resetToNow()
        } label: {
            Text("現在")
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color.accentColor)
                .lineLimit(1)
                .padding(.horizontal, Spacing.xs)
                .frame(minHeight: IOSDesignTokens.StarMap.nowButtonHeight)
                .glassEffect(
                    in: RoundedRectangle(
                        cornerRadius: IOSDesignTokens.StarMap.nowButtonHeight / 2,
                        style: .continuous
                    )
                )
                .frame(minHeight: IOSDesignTokens.StarMap.minimumTapTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .fixedSize()
        .accessibilityLabel(L10n.tr("現在"))
    }

    /// ヒートバーと時刻スライダーを重ねた時間軸行。
    private var timelineRow: some View {
        VStack(alignment: .leading, spacing: IOSDesignTokens.StarMap.timelineSpacing) {
            ObservationHeatBarView(
                observationConditionTimeline: viewModel.observationConditionTimeline,
                sliderFraction: viewModel.timeSliderFraction,
                currentMoonAltitude: viewModel.moonAltitude,
                currentMoonPhase: viewModel.moonPhase,
                currentSunAltitude: viewModel.sunAltitude,
                currentTimeText: viewModel.displayTimeString
            )
            // Slider のつまみ半径ぶん内側に寄せ、スライダーのトラック端と揃える。
            .padding(.horizontal, IOSDesignTokens.StarMap.heatBarTrackInset)

            if !viewModel.isTimeSliderAvailable {
                Text("この日は日没と日の出がないため、時刻を動かせません")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else if viewModel.isShowingSunsetInsteadOfCurrentTime {
                Label(L10n.tr("日中のため日没時刻を表示中"), systemImage: "sunset")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }

            // 丸めは ViewModel が行う。夜が無い日は範囲が空になり Slider が扱えないため、幅を持たせて無効にする。
            Slider(
                value: timeSliderBinding,
                in: viewModel.timeSliderRange,
                onEditingChanged: timeSliderEditingChanged
            )
            .disabled(!viewModel.isTimeSliderAvailable)
            .tint(.accentColor)
            .accessibilityLabel(L10n.tr("時刻"))
            .accessibilityValue(viewModel.displayTimeString)
        }
    }

    /// 観測日ラベルの書式。観測地のタイムゾーンで暦日を表示する。
    private var observationDateLabelFormat: Date.FormatStyle {
        var style = Date.FormatStyle.dateTime.month(.abbreviated).day()
        style.timeZone = viewModel.observationTimeZone
        return style
    }

    private var observationDateAccessibilityFormat: Date.FormatStyle {
        var style = Date.FormatStyle.dateTime.year().month().day()
        style.timeZone = viewModel.observationTimeZone
        return style
    }

    private var observationDateBinding: Binding<Date> {
        Binding(
            get: { viewModel.observationDate },
            set: { viewModel.setObservationDate($0) }
        )
    }

    /// 月高度と流星群を 1 行に詰めたステータスクラスタ。
    private var skyStatusLabel: some View {
        HStack(spacing: Spacing.xs) {
            if viewModel.moonAltitude > 0 {
                statusChip(
                    systemImage: "moon.fill",
                    text: L10n.format("月 %.0f°", viewModel.moonAltitude),
                    tint: .white.opacity(0.8)
                )
            }
            if let meteorStatus {
                statusChip(
                    systemImage: "sparkles",
                    text: meteorStatus.text,
                    tint: meteorStatus.tint
                )
            }
        }
        .lineLimit(1)
        .layoutPriority(-1)
    }

    /// 活動中の流星群を優先し、無ければ次の流星群を返す。
    private var meteorStatus: (text: String, tint: Color)? {
        if let radiant = viewModel.meteorShowerRadiants.first {
            return (
                L10n.format("%@活動中", radiant.shower.localizedName),
                StarMapPalette.meteorAccent
            )
        }
        if let next = viewModel.nextMeteorShower {
            return (
                StarMapViewModel.nextMeteorShowerText(name: next.shower.localizedName, daysUntilPeak: next.daysUntilPeak),
                .secondary
            )
        }
        return nil
    }

    private func statusChip(systemImage: String, text: String, tint: Color) -> some View {
        HStack(spacing: IOSDesignTokens.StarMap.statusIconSpacing) {
            Image(systemName: systemImage)
                .font(.caption2)
            Text(text)
                .font(.caption)
        }
        .foregroundStyle(tint)
        .accessibilityElement(children: .combine)
    }

    private var controlState: iOSStarMapControlState {
        let isCameraBackgroundVisible = cameraSessionState.isCameraBackgroundVisible

        let displayedCameraNotice: CameraNotice? = {
            if let motionNotice { return motionNotice }
            guard viewModel.isGyroMode else { return nil }
            if !cameraController.hasCameraHardware {
                // シミュレータなどカメラの無い環境でも、方位の案内は優先して伝える。
                return magneticNorthNotice ?? .cameraUnavailable
            }
            return cameraNotice ?? magneticNorthNotice
        }()

        let cameraButtonHelpText: String = {
            if isRequestingCameraPermission {
                return L10n.tr("カメラ権限の確認中です")
            }
            if !viewModel.isGyroMode {
                return L10n.tr("カメラ背景はジャイロ操作中のみ利用できます")
            }
            if !cameraController.hasCameraHardware {
                return L10n.tr("この環境ではカメラ背景を利用できません")
            }
            return isCameraBackgroundVisible
                ? L10n.tr("カメラ背景をオフにする")
                : L10n.tr("カメラ背景をオンにする")
        }()

        let cameraButtonHintText: String = {
            if isRequestingCameraPermission {
                return L10n.tr("権限ダイアログの完了後に背景を切り替えます")
            }
            if !viewModel.isGyroMode {
                return L10n.tr("ジャイロ操作をオンにすると利用できます")
            }
            if !cameraController.hasCameraHardware {
                return L10n.tr("カメラを利用できるデバイスで使用してください")
            }
            return L10n.tr("実際の空の映像を背景に重ねて表示します")
        }()

        return iOSStarMapControlState(
            displaySettings: viewModel.displaySettings,
            canEnableGyroMode: motionController.canEnableGyroMode,
            isGyroMode: viewModel.isGyroMode,
            isCameraBackgroundVisible: isCameraBackgroundVisible,
            canToggleCameraBackground: viewModel.isGyroMode && cameraController.hasCameraHardware && !isRequestingCameraPermission,
            cameraButtonHelpText: cameraButtonHelpText,
            cameraButtonHintText: cameraButtonHintText,
            displayedCameraNotice: displayedCameraNotice,
            terrainFetchState: viewModel.terrainFetchState
        )
    }

    private var cameraSessionState: StarMapCameraSessionState {
        StarMapCameraSessionState(
            isGyroMode: viewModel.isGyroMode,
            isBackgroundEnabled: isCameraBackgroundEnabled,
            isAuthorized: cameraController.authorizationStatus == .authorized,
            hasCameraHardware: cameraController.hasCameraHardware,
            isSceneActive: scenePhase == .active
        )
    }

    private var screenOrientation: StarMapScreenOrientation {
        interfaceOrientation.starMapScreenOrientation
    }

    private var cameraAlignedHorizontalFOV: Double? {
        guard cameraSessionState.isCameraBackgroundVisible,
              let cameraFieldOfView = cameraController.cameraFieldOfView else {
            return nil
        }
        return cameraFieldOfView.visibleHorizontalDegrees(
            viewportSize: viewModel.canvasSize,
            screenOrientation: screenOrientation
        )
    }

    /// 位置情報が無く、星図の方位が磁北基準のままになっているときの案内。
    private var magneticNorthNotice: CameraNotice? {
        motionController.isUsingUncorrectedMagneticNorth && !didDismissMagneticNorthNotice
            ? .magneticNorthFallback
            : nil
    }

    private func faceNorth() {
        withAnimation(reduceMotion ? .none : .standard) {
            viewModel.resetToNorth()
        }
    }

    private func toggleGyroMode() {
        // 無効なボタンにすると理由が伝わらないため、押せるままにして案内を出す。
        guard viewModel.isGyroMode || motionController.canEnableGyroMode else {
            motionNotice = .motionUnavailable
            return
        }
        motionNotice = nil
        withAnimation(reduceMotion ? .none : .standard) {
            viewModel.isGyroMode.toggle()
        }
    }

    private func openDisplaySettings() {
        isPresentingDisplaySettings = true
    }

    // MARK: - CoreMotion 制御

    private func handleGyroChange() {
        syncMotionState()
        if viewModel.isGyroMode {
            didDismissMagneticNorthNotice = false
        } else {
            // タッチ操作で扱える仰角の範囲へ戻す（ジャイロでは真下まで向けられる）。
            viewModel.viewAltitude = max(viewModel.viewAltitude, StarMapLayout.minimumTouchAltitude)
            stopMotion()
            disableCameraBackground(clearNotice: true)
        }
        syncCameraSession()
    }

    private func startMotion() {
        motionController.updateScreenOrientation(screenOrientation)
        motionController.start(
            onPoseUpdate: { pose in
                let corrected = pose.azimuth + motionController.compassAzimuthOffset
                viewModel.applyGyroPose(
                    azimuth: (corrected.truncatingRemainder(dividingBy: 360) + 360)
                        .truncatingRemainder(dividingBy: 360),
                    altitude: pose.altitude,
                    roll: pose.roll
                )
            },
            onFailure: {
                viewModel.isGyroMode = false
                motionNotice = .motionUnavailable
            }
        )
    }

    private func stopMotion() {
        motionController.stop()
    }

    private func toggleCameraBackground() {
        guard viewModel.isGyroMode else { return }
        guard !isRequestingCameraPermission else { return }
        guard cameraController.hasCameraHardware else {
            cameraNotice = .cameraUnavailable
            return
        }

        if isCameraBackgroundEnabled {
            disableCameraBackground(clearNotice: true)
            return
        }

        cameraNotice = nil

        switch cameraController.authorizationStatus {
        case .authorized:
            isCameraBackgroundEnabled = true
        case .notDetermined:
            invalidatePendingCameraPermissionRequest()
            isRequestingCameraPermission = true
            let requestID = cameraPermissionRequestID
            Task { @MainActor in
                let granted = await cameraController.requestAccess()
                guard requestID == cameraPermissionRequestID else { return }
                isRequestingCameraPermission = false

                if granted, viewModel.isGyroMode {
                    cameraNotice = nil
                    isCameraBackgroundEnabled = true
                } else if granted {
                    disableCameraBackground(clearNotice: true)
                } else {
                    disableCameraBackground(clearNotice: false)
                    cameraNotice = .cameraPermissionDenied
                }
            }
        case .denied:
            disableCameraBackground(clearNotice: false)
            cameraNotice = .cameraPermissionDenied
        case .restricted:
            disableCameraBackground(clearNotice: false)
            cameraNotice = .cameraRestricted
        @unknown default:
            disableCameraBackground(clearNotice: false)
            cameraNotice = .cameraUnexpectedFailure(L10n.tr("カメラの利用状況を判定できませんでした。"))
        }
    }

    private func disableCameraBackground(clearNotice: Bool) {
        invalidatePendingCameraPermissionRequest()
        isCameraBackgroundEnabled = false
        syncCameraSession()
        if clearNotice {
            cameraNotice = nil
        }
    }

    private func handleScenePhaseChange(_ phase: ScenePhase) {
        if phase == .active {
            updateInterfaceOrientation()
            cameraController.refreshAuthorizationStatus()
        } else {
            viewModel.finalizeTransientInteractionState()
        }
        syncMotionState()
        syncCameraSession()
    }

    private func syncCameraSession() {
        if cameraSessionState.shouldRunSession {
            cameraController.setSessionActive(true)
        } else {
            cameraControllerBox.controllerIfCreated?.setSessionActive(false)
        }
    }

    private func syncMotionState() {
        let shouldRunMotion = viewModel.isGyroMode && scenePhase == .active
        // ジャイロ操作中は端末を空へ向けたまま画面に触れないため、自動ロックで画面が消えないようにする。
        setIdleTimerDisabled(shouldRunMotion)
        if shouldRunMotion {
            startMotion()
        } else if !(isPresentingDisplaySettings && scenePhase == .active) {
            // 表示設定シートのコンパスキャリブレーションは、ジャイロ操作がオフでも自分でモーションを動かす。
            // シート表示中の復帰でそれを止めないよう、その場合だけ停止を見送る。
            stopMotion()
        }
    }

    private func setIdleTimerDisabled(_ isDisabled: Bool) {
        guard UIApplication.shared.isIdleTimerDisabled != isDisabled else { return }
        UIApplication.shared.isIdleTimerDisabled = isDisabled
    }

    private func handleCameraAuthorizationChange(_ status: AVAuthorizationStatus) {
        if status != .notDetermined {
            isRequestingCameraPermission = false
        }
        if status == .authorized {
            cameraNotice = nil
        }
        if status != .authorized && isCameraBackgroundEnabled {
            disableCameraBackground(clearNotice: false)
            switch status {
            case .denied:
                cameraNotice = .cameraPermissionDenied
            case .restricted:
                cameraNotice = .cameraRestricted
            default:
                break
            }
        }
        syncCameraSession()
    }

    private func handleCameraErrorChange(_ message: String?) {
        guard let message else { return }
        disableCameraBackground(clearNotice: false)
        cameraNotice = .cameraUnexpectedFailure(message)
    }

    private func invalidatePendingCameraPermissionRequest() {
        cameraPermissionRequestID &+= 1
        isRequestingCameraPermission = false
    }

    private func updateInterfaceOrientation() {
        let resolvedOrientation: UIInterfaceOrientation

        if UIDevice.current.userInterfaceIdiom == .phone {
            resolvedOrientation = .portrait
        } else {
            resolvedOrientation = UIApplication.shared.connectedScenes
                .compactMap { $0 as? UIWindowScene }
                .first(where: { $0.activationState == .foregroundActive })?
                .effectiveGeometry.interfaceOrientation ?? interfaceOrientation
        }

        interfaceOrientation = resolvedOrientation
        motionController.updateScreenOrientation(resolvedOrientation.starMapScreenOrientation)
    }

    private func openAppSettings() {
        guard let settingsURL = URL(string: UIApplication.openSettingsURLString) else { return }
        openURL(settingsURL)
    }

    private var timeSliderBinding: Binding<Double> {
        Binding(
            get: { viewModel.timeSliderMinutes },
            set: { viewModel.setTimeSliderMinutes($0) }
        )
    }

    private func timeSliderEditingChanged(_ isEditing: Bool) {
        if isEditing {
            viewModel.beginTimeSliderInteraction()
        } else {
            viewModel.endTimeSliderInteraction()
        }
    }
}

// MARK: - プレビュー

#Preview {
    let appController = AppController()
    let vm = StarMapViewModel(appController: appController)
    return iOSStarMapView(viewModel: vm)
        .preferredColorScheme(.dark)
}

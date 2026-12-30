import SwiftUI

// MARK: - コンパスキャリブレーションシート

/// コンパス方位補正の専用シート。
/// - リアルタイム方位角とコンパスローズを表示する。
/// - モーション更新が止まっていれば、表示中だけこの画面が動かす（星空タブのジャイロ操作がオフでも補正できる）。
/// - 補正ボタンは姿勢が届いている間だけ有効（停止中の誤補正を防ぐ）。
@MainActor
struct iOSCompassCalibrationView: View {
    let motionController: StarMapMotionController
    @AppStorage(StarMapDisplaySettings.compassAzimuthOffsetDefaultsKey)
    private var storedOffset: Double = 0

    @State private var justCalibrated = false
    /// 補正するたびに増やし、完了表示と触覚フィードバックを起こす。
    @State private var calibrationCount = 0
    /// この画面がモーション更新を開始したか。開始した場合だけ、閉じるときに止める。
    @State private var startedMotionHere = false
    @State private var didMotionFail = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    private var hasOffset: Bool { storedOffset != 0 }

    private var offsetText: String {
        hasOffset ? DisplayFormat.degrees(storedOffset) : L10n.tr("未設定")
    }

    var body: some View {
        List {
            Section {
                compassRoseSection
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
            }
            Section {
                infoRows
            }
            Section {
                calibrateButton
                resetButton
            }
            Section {
                instructionRow
                    .listRowBackground(Color.clear)
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(L10n.tr("コンパスキャリブレーション"))
        .navigationBarTitleDisplayMode(.inline)
        // 方位角は高頻度で変わるため、この画面の表示中だけ配信してもらう。
        .onAppear {
            motionController.setCalibrationAzimuthPublishing(true)
            startMotionIfNeeded()
        }
        .onDisappear {
            motionController.setCalibrationAzimuthPublishing(false)
            stopMotionIfStartedHere()
        }
        .onChange(of: scenePhase) { _, newPhase in
            handleScenePhaseChange(newPhase)
        }
        .task(id: calibrationCount) {
            // 連続で補正したときは前回の待ちが打ち切られ、最後の補正から数え直す。
            guard calibrationCount > 0 else { return }
            justCalibrated = true
            try? await Task.sleep(for: IOSDesignTokens.Compass.confirmationDuration)
            guard !Task.isCancelled else { return }
            justCalibrated = false
        }
        .sensoryFeedback(.success, trigger: calibrationCount)
    }

    // MARK: - コンパスローズ

    private var compassRoseSection: some View {
        ZStack {
            // 外周リング
            Circle()
                .stroke(
                    Color.secondary.opacity(IOSDesignTokens.Compass.roseTrackOpacity),
                    lineWidth: IOSDesignTokens.Compass.roseStrokeWidth
                )
                .frame(
                    width: IOSDesignTokens.Compass.roseDiameter,
                    height: IOSDesignTokens.Compass.roseDiameter
                )

            // 方位ラベル（N は赤）
            cardinalLabel("N", color: .red, x: 0, y: -1)
            cardinalLabel("S", color: .secondary, x: 0, y: 1)
            cardinalLabel("E", color: .secondary, x: 1, y: 0)
            cardinalLabel("W", color: .secondary, x: -1, y: 0)

            // コンパス針（現在の方位を指す）
            Image(systemName: "location.north.fill")
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(
                    width: IOSDesignTokens.Compass.needleSize,
                    height: IOSDesignTokens.Compass.needleSize
                )
                .foregroundStyle(needleColor)
                .rotationEffect(
                    .degrees(motionController.isMotionActive ? motionController.calibrationAzimuth : 0)
                )

            // 補正完了チェックマーク
            if justCalibrated {
                Image(systemName: "checkmark.circle.fill")
                    .font(.largeTitle)
                    .imageScale(.large)
                    .foregroundStyle(.green)
                    .transition(.scale.combined(with: .opacity))
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, IOSDesignTokens.Compass.roseVerticalPadding)
        .animation(reduceMotion ? nil : .standard, value: justCalibrated)
        // 方位角と磁気精度は下の行が文字で伝えるため、図は読み上げから外す。
        .accessibilityHidden(true)
    }

    /// リングの内側に置く方位の頭文字。x・y は中心からの向き（-1〜1）。
    private func cardinalLabel(_ letter: String, color: Color, x: CGFloat, y: CGFloat) -> some View {
        Text(verbatim: letter)
            .foregroundStyle(color)
            .font(.caption.weight(.bold))
            .offset(
                x: x * IOSDesignTokens.Compass.cardinalLabelOffset,
                y: y * IOSDesignTokens.Compass.cardinalLabelOffset
            )
    }

    /// 磁気精度に応じた針の色。精度が得られない基準系（xTrueNorthZVertical）ではアクセントカラーにする。
    /// 色の意味は「磁気精度」の行が文字でも伝える。
    private var needleColor: Color {
        guard motionController.isMotionActive else { return .secondary }
        guard let accuracy = motionController.headingAccuracy else { return .accentColor }
        return accuracyColor(accuracy)
    }

    // MARK: - 情報行

    @ViewBuilder
    private var infoRows: some View {
        LabeledContent(L10n.tr("現在の方位角")) {
            Text(
                motionController.isMotionActive
                    ? DisplayFormat.degrees(motionController.calibrationAzimuth)
                    : Placeholder.dash
            )
        }
        Stepper(
            value: $storedOffset,
            in: -180.0...180.0,
            step: 0.5
        ) {
            LabeledContent(L10n.tr("補正オフセット")) {
                Text(offsetText)
                    .foregroundStyle(hasOffset ? .primary : .secondary)
                    .monospacedDigit()
            }
        }
        .accessibilityValue(offsetText)
        Slider(value: $storedOffset, in: -180.0...180.0, step: 0.5) {
            Text(L10n.tr("補正オフセット"))
        } minimumValueLabel: {
            Text(verbatim: DisplayFormat.degrees(-180, fractionDigits: 0)).font(.caption2).foregroundStyle(.secondary)
        } maximumValueLabel: {
            Text(verbatim: DisplayFormat.degrees(180, fractionDigits: 0)).font(.caption2).foregroundStyle(.secondary)
        }
        .tint(.accentColor)
        // 既定では割合（%）で読み上げられるため、度数で伝える。
        .accessibilityValue(offsetText)
        if let accuracy = motionController.headingAccuracy {
            LabeledContent(L10n.tr("磁気精度")) {
                Text(accuracyLabel(accuracy))
                    .foregroundStyle(accuracyColor(accuracy))
            }
        }
    }

    // MARK: - アクションボタン

    private var calibrateButton: some View {
        Button {
            performCalibration()
        } label: {
            Label(L10n.tr("現在の向きで補正"), systemImage: "location.north.fill")
        }
        .disabled(!motionController.isMotionActive)
        .accessibilityHint(L10n.tr("デバイスの上端を真北に向けた状態でタップしてください"))
    }

    private var resetButton: some View {
        Button(role: .destructive) {
            resetCalibration()
        } label: {
            Label(L10n.tr("補正をリセット"), systemImage: "arrow.counterclockwise")
        }
        .disabled(!hasOffset)
        .accessibilityHint(L10n.tr("保存済みの補正オフセットを削除します"))
    }

    private var instructionRow: some View {
        Group {
            if didMotionFail {
                Label(
                    L10n.tr("この端末ではモーションセンサーを利用できません"),
                    systemImage: "exclamationmark.triangle"
                )
            } else if !motionController.isMotionActive {
                Label(L10n.tr("センサーを起動中…"), systemImage: "gyroscope")
            } else {
                Text(
                    L10n.tr("デバイスを水平に持つか正面に構え、上端（背面カメラの向き）を真北に向けた状態で「現在の向きで補正」をタップすると、その方向を 0°（北）として補正します。")
                )
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }

    // MARK: - ロジック

    private func performCalibration() {
        let azimuth = motionController.calibrationAzimuth
        var newOffset = -azimuth
        if newOffset < -180 { newOffset += 360 }
        if newOffset > 180 { newOffset -= 360 }
        storedOffset = newOffset
        calibrationCount += 1
        // 完了表示は図の上のチェックマークだけなので、読み上げでも伝える。
        AccessibilityNotification.Announcement(L10n.tr("現在の向きで補正しました")).post()
    }

    private func resetCalibration() {
        storedOffset = 0
        justCalibrated = false
    }

    // MARK: - モーションの開始・停止

    /// 星空タブのジャイロ操作などで既に動いていれば何もしない。止まっていれば、この画面の表示中だけ動かす。
    private func startMotionIfNeeded() {
        guard scenePhase == .active, !motionController.isRunning else { return }
        didMotionFail = false
        startedMotionHere = true
        motionController.start(
            onPoseUpdate: { _ in },
            onFailure: {
                didMotionFail = true
                startedMotionHere = false
            }
        )
    }

    private func stopMotionIfStartedHere() {
        guard startedMotionHere else { return }
        startedMotionHere = false
        motionController.stop()
    }

    private func handleScenePhaseChange(_ phase: ScenePhase) {
        if phase == .active {
            startMotionIfNeeded()
        } else {
            stopMotionIfStartedHere()
        }
    }

    private func accuracyLabel(_ accuracy: Double) -> String {
        if accuracy < IOSDesignTokens.Compass.goodAccuracyThreshold {
            return L10n.format("良好（±%d°）", Int(accuracy))
        }
        if accuracy < IOSDesignTokens.Compass.fairAccuracyThreshold {
            return L10n.format("普通（±%d°）", Int(accuracy))
        }
        return L10n.format("低い（±%d°）", Int(accuracy))
    }

    private func accuracyColor(_ accuracy: Double) -> Color {
        if accuracy < IOSDesignTokens.Compass.goodAccuracyThreshold { return .green }
        if accuracy < IOSDesignTokens.Compass.fairAccuracyThreshold { return .yellow }
        return .orange
    }
}

// MARK: - スタンドアローン版（設定画面から遷移する場合）

/// 設定画面の NavigationLink から表示する際に使用する自立型ラッパー。
/// 独自の `StarMapMotionController` を保持する。モーションの開始・停止は表示中の画面側が行う。
@MainActor
struct iOSCompassCalibrationStandaloneView: View {
    @State private var motionController = StarMapMotionController()

    var body: some View {
        iOSCompassCalibrationView(motionController: motionController)
    }
}

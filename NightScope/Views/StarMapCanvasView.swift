import SwiftUI

// MARK: - StarMapCanvasView

/// 星空マップを描画する共有ビュー (iPhone / Mac 共通)
/// - 心射図法 (viewAltitude/viewAzimuth が画面中心)
struct StarMapCanvasView: View {
    struct CardinalOverlayPlacement: Identifiable, Equatable {
        let azimuthDegrees: Double
        let label: String
        let x: Double

        var id: Double { azimuthDegrees }
    }

    struct HorizonOverlayStyle {
        let groundFillColor: Color
        let groundFillOpacity: Double
        let horizonStrokeColor: Color
        let terrainFillColor: Color
        let terrainFillOpacity: Double
        let terrainStrokeColor: Color

        static let `default` = HorizonOverlayStyle(
            groundFillColor: Color(red: 0.08, green: 0.12, blue: 0.06),
            groundFillOpacity: 0.6,
            horizonStrokeColor: Color(red: 0.3, green: 0.5, blue: 0.3).opacity(0.5),
            terrainFillColor: StarMapPalette.groundFill,
            terrainFillOpacity: 1,
            terrainStrokeColor: Color(red: 0.2, green: 0.35, blue: 0.15).opacity(0.4)
        )
    }

    private struct GnomonicProjectionContext {
        let cx: Double
        let cy: Double
        let scale: Double
        let forward: (x: Double, y: Double, z: Double)
        let right: (x: Double, y: Double, z: Double)
        let up: (x: Double, y: Double, z: Double)

        init(size: CGSize, centerAlt: Double, centerAz: Double, rollDegrees: Double, fov: Double) {
            self.cx = size.width / 2
            self.cy = size.height / 2
            self.scale = GnomonicProjectionMath.projectionScale(size: size, horizontalFOV: fov)
            let basis = GnomonicProjectionMath.cameraBasis(
                centerAlt: centerAlt,
                centerAz: centerAz,
                roll: rollDegrees
            )
            self.forward = basis.forward
            self.right = basis.right
            self.up = basis.up
        }

        func project(altitudeRadians: Double, azimuthRadians: Double) -> CGPoint? {
            GnomonicProjectionMath.projectPoint(
                cx: cx,
                cy: cy,
                scale: scale,
                forward: forward,
                right: right,
                up: up,
                altitudeRadians: altitudeRadians,
                azimuthRadians: azimuthRadians
            )
        }

        func project(horizontal point: (x: Double, y: Double, z: Double)) -> CGPoint? {
            GnomonicProjectionMath.projectPoint(
                cx: cx, cy: cy, scale: scale, forward: forward, right: right, up: up, horizontal: point
            )
        }

        /// 恒星を赤道座標の単位ベクトルから直接投影するための行列（フレームごとに 1 回作る）。
        func equatorialProjector(
            rotation: MilkyWayCalculator.SkyRotation
        ) -> GnomonicProjectionMath.EquatorialProjector {
            GnomonicProjectionMath.EquatorialProjector(
                cx: cx, cy: cy, scale: scale, forward: forward, right: right, up: up, rotation: rotation
            )
        }
    }

    var viewModel: StarMapViewModel
    var showsCardinalOverlay: Bool = true
    var cardinalOverlayBottomInset: CGFloat = StarMapLayout.cardinalLabelBottomInset
    var backgroundColor: Color = StarMapPalette.canvasBackground
    var drawsDynamicSky: Bool = true
    var horizonOverlayStyle: HorizonOverlayStyle = .default
    var fovOverride: Double? = nil
    var rollOverride: Double? = nil
    /// シンチレーションの位相を固定する（描画結果を再現可能にするスナップショット用）。
    var scintillationTimeOverride: Double? = nil

    /// 上端からこの高さまでは星座名を置かない（iOS のヘッダーが重なる領域）。
    var labelTopInset: CGFloat = 0

    // ドラッグ中の一時オフセット (ピクセル単位, 横・縦)
    @GestureState private var gestureDragOffset: CGSize = .zero

    @GestureState private var gestureScale: Double = 1.0

    /// ピンチが始まったら、同時に進んでいるドラッグの移動量を捨てる（ズーム中に空が流れないようにする）。
    @State private var isDragSuppressedByPinch = false

    /// ドラッグを離したあとの慣性で視点を動かすタスク。次の操作が始まったら止める。
    @State private var inertiaTask: Task<Void, Never>?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var isVoiceOverEnabled
    @Environment(\.scenePhase) private var scenePhase
#if os(macOS)
    @Environment(\.controlActiveState) private var controlActiveState
#endif
    /// Canvas 内のラベルも文字サイズ設定に追従させる。大きくしすぎると星図が文字で埋まるため上限を設ける。
    @ScaledMetric(relativeTo: .caption2) private var scaledLabelFontSize: CGFloat = StarMapLayout.labelFontSize

    // キーボードフォーカス
    @FocusState private var isFocused: Bool

    // MARK: Body

    var body: some View {
        let _ = registerCanvasDrawDependencies()
        GeometryReader { geo in
            let size = geo.size
            ZStack {
                canvas(size: size)
                    .gesture(
                        gnomonicDragGesture(size: size),
                        including: viewModel.isGyroMode ? .none : .all
                    )
                    // ドラッグ中でも 2 本目の指でピンチを始められるよう、同時認識にする。
                    .simultaneousGesture(
                        pinchGesture,
                        including: allowsManualFOVAdjustment ? .all : .none
                    )
                    .onTapGesture(coordinateSpace: .local) { location in
                        handleTap(at: location, size: size)
                    }

                // ピンチ中のみ視野角を表示
                if allowsManualFOVAdjustment && gestureScale != 1.0 {
                    pinchFOVOverlay
                }

                if showsCardinalOverlay && !viewModel.isTimeSliderScrubbing {
                    cardinalOverlay(size: size)
                }
            }
            .onAppear {
                viewModel.activatePresentationIfNeeded()
                onCanvasAppear(size)
#if os(macOS)
                // 開いた直後から矢印キーなどが効くよう、クリックを待たずにフォーカスを当てる。
                isFocused = true
#endif
            }
            .onDisappear {
                inertiaTask?.cancel()
            }
            .scrollWheelZoom(isEnabled: allowsManualFOVAdjustment) { deltaY, preciseScrolling in
                inertiaTask?.cancel()
                let updatedFOV = Self.zoomedFOV(
                    currentFOV: viewModel.fov,
                    scrollDeltaY: deltaY,
                    preciseScrolling: preciseScrolling
                )
                if updatedFOV != viewModel.fov {
                    viewModel.fov = updatedFOV
                }
            }
            .onChange(of: size) { _, newSize in
                onCanvasAppear(newSize)
            }
            .onChange(of: isSelectionOffCanvas(size: size)) { _, isOffCanvas in
                if isOffCanvas {
                    viewModel.clearSelection()
                }
            }
            .onChange(of: isGestureIdle) { _, isIdle in
                guard isIdle, isDragSuppressedByPinch else { return }
                // ドラッグの onEnded より先にここへ来ても移動量を確定させないよう、次のターンで解除する。
                Task { @MainActor in
                    if isGestureIdle {
                        isDragSuppressedByPinch = false
                    }
                }
            }
            .task {
                // 開いたままでも空が実時間からずれないよう、現在時刻に追従中は定期的に時刻を進める。
                while !Task.isCancelled {
                    try? await Task.sleep(for: StarMapLayout.currentTimeFollowInterval)
                    guard !Task.isCancelled else { return }
                    viewModel.advanceToCurrentTimeIfFollowing()
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(L10n.tr("星空マップ"))
            .accessibilityValue(accessibilitySummary(size: size))
            .accessibilityAdjustableAction { direction in
                guard !viewModel.isGyroMode else { return }
                switch direction {
                case .increment:
                    _ = handleAzimuthKey(step: StarMapLayout.accessibilityAzimuthStep)
                case .decrement:
                    _ = handleAzimuthKey(step: -StarMapLayout.accessibilityAzimuthStep)
                @unknown default:
                    break
                }
            }
            .accessibilityAction(named: Text(L10n.tr("次の天体を選択"))) {
                selectNextVisibleObject(size: size)
                announceSelection()
            }
            .accessibilityAction(named: Text(L10n.tr("上を向く"))) {
                guard !viewModel.isGyroMode else { return }
                _ = handleAltitudeKey(step: StarMapLayout.accessibilityAltitudeStep)
            }
            .accessibilityAction(named: Text(L10n.tr("下を向く"))) {
                guard !viewModel.isGyroMode else { return }
                _ = handleAltitudeKey(step: -StarMapLayout.accessibilityAltitudeStep)
            }
            .accessibilityAction(named: Text(L10n.tr("拡大"))) {
                _ = handleZoomKey(step: -StarMapLayout.zoomStep)
            }
            .accessibilityAction(named: Text(L10n.tr("縮小"))) {
                _ = handleZoomKey(step: StarMapLayout.zoomStep)
            }
            .accessibilityAction(named: Text(L10n.tr("選択を解除"))) {
                viewModel.clearSelection()
            }
            .focusable()
            .focused($isFocused)
            // 星図全体に付くフォーカスリングは内容を縁取るだけで意味を持たないため出さない。
            .focusEffectDisabled()
            // MARK: Keyboard Navigation (デフォルト phases = [.down, .repeat])
            .onKeyPress(.leftArrow) {
                handleAzimuthKey(step: -StarMapLayout.directionStep)
            }
            .onKeyPress(.rightArrow) {
                handleAzimuthKey(step: StarMapLayout.directionStep)
            }
            .onKeyPress(.upArrow) {
                handleAltitudeKey(step: StarMapLayout.directionStep)
            }
            .onKeyPress(.downArrow) {
                handleAltitudeKey(step: -StarMapLayout.directionStep)
            }
            .onKeyPress(KeyEquivalent("=")) {
                handleZoomKey(step: -StarMapLayout.zoomStep)
            }
            // JIS 配列では "=" と "+" がどちらも Shift を要するため、Shift なしで押せる ";" でも拡大できるようにする。
            .onKeyPress(KeyEquivalent("+")) {
                handleZoomKey(step: -StarMapLayout.zoomStep)
            }
            .onKeyPress(KeyEquivalent(";")) {
                handleZoomKey(step: -StarMapLayout.zoomStep)
            }
            .onKeyPress(KeyEquivalent("-")) {
                handleZoomKey(step: StarMapLayout.zoomStep)
            }
            .onKeyPress(KeyEquivalent("n")) {
                viewModel.resetToNorth()
                return .handled
            }
            .onKeyPress(.escape) {
                guard viewModel.selectionTarget != nil else { return .ignored }
                viewModel.clearSelection()
                return .handled
            }
        }
        .background(backgroundColor)
        // 星図は常に暗い空の上に描くため、重ねるラベル類は外観モードによらずダーク配色にする。
        .environment(\.colorScheme, .dark)
    }

    private var pinchFOVOverlay: some View {
        PinchFOVOverlayView(displayFov: StarMapLayout.clampedFOV(viewModel.fov / max(0.1, gestureScale)))
    }

    private var allowsManualFOVAdjustment: Bool {
        fovOverride == nil
    }

    private func handleTap(at location: CGPoint, size: CGSize) {
        isFocused = true
        inertiaTask?.cancel()
        guard let target = hitTest(at: location, size: size) else {
            viewModel.clearSelection()
            return
        }
        viewModel.select(target)
    }

    /// VoiceOver の操作で選択が変わったとき、選んだ天体を読み上げる。
    private func announceSelection() {
        guard let selected = viewModel.selectedObject else { return }
        AccessibilityNotification.Announcement(selected.accessibilityDescription).post()
    }

    private func handleAzimuthKey(step: Double) -> KeyPress.Result {
        inertiaTask?.cancel()
        viewModel.viewAzimuth = (viewModel.viewAzimuth + step + 360)
            .truncatingRemainder(dividingBy: 360)
        return .handled
    }

    private func handleAltitudeKey(step: Double) -> KeyPress.Result {
        inertiaTask?.cancel()
        viewModel.viewAltitude = max(-10, min(89, viewModel.viewAltitude + step))
        return .handled
    }

    private func handleZoomKey(step: Double) -> KeyPress.Result {
        guard allowsManualFOVAdjustment else { return .ignored }
        viewModel.fov = StarMapLayout.clampedFOV(viewModel.fov + step)
        return .handled
    }

    // MARK: Canvas

    /// Canvas の描画クロージャは body の外で実行され、そこでの読み取りは Observation の追跡対象にならない。
    /// 描画に使う値を body で読んで依存として登録し、値が変わったら Canvas が再描画されるようにする。
    private func registerCanvasDrawDependencies() {
        _ = viewModel.starField
        _ = viewModel.sunAltitude
        _ = viewModel.moonAltitude
        _ = viewModel.moonAzimuth
        _ = viewModel.moonPhase
        _ = viewModel.moonBrightLimbZenithAngle
        _ = viewModel.galacticCenterAltitude
        _ = viewModel.galacticCenterAzimuth
        _ = viewModel.constellationLines
        _ = viewModel.constellationLabels
        _ = viewModel.planetPositions
        _ = viewModel.meteorShowerRadiants
        _ = viewModel.milkyWayBandPoints
        _ = viewModel.terrainProfile
        _ = viewModel.showsConstellationLines
        _ = viewModel.showsConstellationLabels
        _ = viewModel.showsPlanets
        _ = viewModel.showsMeteorShowers
        _ = viewModel.showsMilkyWay
        _ = viewModel.viewAzimuth
        _ = viewModel.viewAltitude
        _ = viewModel.viewRoll
        _ = viewModel.fov
        _ = viewModel.isGyroMode
        // ラベル配置の流用判定（isViewMoving）に使う。スクラブ終了時に配置し直すため登録する。
        _ = viewModel.isTimeSliderScrubbing
        _ = viewModel.selectionTarget
    }

    private var labelFontSize: CGFloat {
        min(scaledLabelFontSize, StarMapLayout.labelFontSize * StarMapLayout.labelFontMaximumScale)
    }

    /// 空の明るさに合わせたラベルの色合い。カメラ映像の上では明るさが分からないため夜用を使う。
    private var labelTone: StarMapLabelTone {
        drawsDynamicSky ? StarMapLabelTone(sunAltitude: viewModel.sunAltitude) : .night
    }

    private var scintillationEnabled: Bool {
        viewModel.isNight && !reduceMotion
    }

    /// 明滅の再描画を止めるか。アプリやウインドウが前面にない間は描き直さない。
    private var isScintillationPaused: Bool {
        guard scintillationEnabled, scenePhase == .active else { return true }
#if os(macOS)
        return controlActiveState == .inactive
#else
        return false
#endif
    }

    /// 薄明の空で見える限界等級。カメラ映像の上では空の明るさが分からないため制限しない。
    private var twilightLimitingMagnitude: Double {
        drawsDynamicSky ? StarMapStarStyle.twilightLimitingMagnitude(sunAltitude: viewModel.sunAltitude) : .infinity
    }

    /// 星図は 2 枚の Canvas に分けて描く。
    /// - 下層: 空・地面・星座線・天の川・暗い星。視点や表示内容が変わったときだけ描き直す。
    /// - 上層: 明るい星（シンチレーションで明滅する）とそれより手前に描くもの。夜間は TimelineView で 4fps 更新する。
    /// 明滅のためだけに 1 万個超の星と天の川を毎回描き直さないようにするための分割で、重なり順は 1 枚で描いていたときと同じ。
    private func canvas(size: CGSize) -> some View {
        ZStack {
            Canvas { ctx, sz in
                let signposter = PerformanceSignposts.signposter
                let signpostState = signposter.beginInterval("StarMapCanvasDraw", id: signposter.makeSignpostID())
                drawStaticSkyLayer(ctx: ctx, size: sz, projection: gnomonicProjection(size: sz))
                signposter.endInterval("StarMapCanvasDraw", signpostState)
            }
            TimelineView(.animation(minimumInterval: 0.25, paused: isScintillationPaused)) { timeline in
                Canvas { ctx, sz in
                    let scintillationTime = scintillationTimeOverride
                        ?? (scintillationEnabled ? timeline.date.timeIntervalSinceReferenceDate : 0)
                    let signposter = PerformanceSignposts.signposter
                    let signpostState = signposter.beginInterval("StarMapTwinkleDraw", id: signposter.makeSignpostID())
                    drawForegroundLayer(ctx: ctx, size: sz, projection: gnomonicProjection(size: sz),
                                        scintillationTime: scintillationTime)
                    signposter.endInterval("StarMapTwinkleDraw", signpostState)
                }
            }
        }
    }

    private func cardinalOverlay(size: CGSize) -> some View {
        CardinalOverlayView(
            placements: cardinalLabelPlacements(size: size),
            overlayY: Self.cardinalOverlayY(
                sizeHeight: size.height,
                bottomInset: Double(cardinalOverlayBottomInset)
            )
        )
    }


    // MARK: - Gnomonic Projection (心射図法)

    /// ピンチ中のライブ視野角（心射図法用）
    private func effectiveGnomonicFOV() -> Double {
        if let fovOverride {
            // カメラ背景モードでは実際のカメラ画角に合わせる必要があるため、手動ズーム用の 30° 下限を適用しない。
            return StarMapLayout.clampedCameraFOV(fovOverride)
        }
        return StarMapLayout.clampedFOV(viewModel.fov / max(0.1, gestureScale))
    }

    private func effectiveGnomonicRoll() -> Double {
        if let rollOverride {
            return rollOverride
        }
        return viewModel.isGyroMode ? viewModel.viewRoll : 0
    }

    /// ドラッグ中のライブ中心方向（心射図法用）。
    /// スクリーン移動量をカメラ空間の角度変化に正確に変換する。
    private func effectiveGnomonicCenter(size: CGSize) -> (alt: Double, az: Double) {
        guard gestureDragOffset != .zero, !isDragSuppressedByPinch else {
            return (viewModel.viewAltitude, viewModel.viewAzimuth)
        }
        let fov = effectiveGnomonicFOV()
        let scale = GnomonicProjectionMath.projectionScale(size: size, horizontalFOV: fov)
        return GnomonicProjectionMath.adjustedCenter(
            altitude: viewModel.viewAltitude,
            azimuth: viewModel.viewAzimuth,
            translation: gestureDragOffset,
            scale: scale
        )
    }


    /// 両方の Canvas で同じ投影を使うため、ジェスチャー中のライブ視点を含めてここで組み立てる。
    private func gnomonicProjection(size: CGSize) -> GnomonicProjectionContext {
        let (centerAlt, centerAz) = effectiveGnomonicCenter(size: size)
        return GnomonicProjectionContext(
            size: size,
            centerAlt: centerAlt,
            centerAz: centerAz,
            rollDegrees: effectiveGnomonicRoll(),
            fov: effectiveGnomonicFOV()
        )
    }

    /// 下層: 空・地面・星座線・天の川・暗い星（明滅しないもの）。
    private func drawStaticSkyLayer(ctx: GraphicsContext, size: CGSize, projection: GnomonicProjectionContext) {
        // 動的空色の塗りつぶし
        if drawsDynamicSky {
            let skyColor = StarMapPalette.skyColor(
                sunAltitude: viewModel.sunAltitude,
                moonAltitude: viewModel.moonAltitude,
                moonPhase: viewModel.moonPhase
            )
            ctx.fill(
                Rectangle().path(in: CGRect(origin: .zero, size: size)),
                with: .color(skyColor)
            )
        }

        // 地平線・地面描画
        let groundPath = drawGnomonicGround(ctx: ctx, size: size, projection: projection)

        // 地平線より下の星・星座線・天の川は地面の上に浮いて見えるため、空の側だけに描く。
        // カメラ映像の上では実景の地平線と一致しないことがあるため切り抜かない。
        var skyCtx = ctx
        if drawsDynamicSky, let groundPath {
            skyCtx.clip(to: groundPath, options: .inverse)
        }

        // 地平線へ向かう淡いにじみ（空の側だけ）
        if drawsDynamicSky {
            drawHorizonGlow(ctx: skyCtx, size: size, projection: projection)
        }

        // 星座線
        if viewModel.showsConstellationLines {
            var constPath = Path()
            for line in viewModel.constellationLines {
                // 片端が視線の後ろ側にある線分は、見えている側だけを残して描く（線分ごと捨てると広角で途切れる）。
                guard let visible = GnomonicProjectionMath.clippedToNearPlane(
                    start: line.start, end: line.end, forward: projection.forward
                ) else { continue }
                if let p1 = projection.project(horizontal: visible.start),
                   let p2 = projection.project(horizontal: visible.end),
                   !Self.isSegmentOutsideCanvas(p1, p2, canvasSize: size, margin: 2) {
                    constPath.move(to: p1)
                    constPath.addLine(to: p2)
                }
            }
            skyCtx.stroke(constPath,
                          with: .color(Self.constellationLineColor),
                          lineWidth: 1)
        }

        // 天の川バンド（星座線の上、恒星の下に描画）
        if viewModel.isNight && viewModel.showsMilkyWay {
            drawGnomonicMilkyWayBand(
                ctx: skyCtx,
                canvasSize: size,
                project: { projection.project(horizontal: $0) }
            )
        }

        // 暗い恒星（明るい星は上層で描く）
        let starField = viewModel.starField
        drawFaintStarsBatched(
            ctx: skyCtx,
            starField: starField,
            isDark: viewModel.isNight,
            moonBrightness: currentMoonBrightness,
            twilightLimitingMagnitude: twilightLimitingMagnitude,
            limitingMagnitude: StarMapStarStyle.limitingMagnitude(fov: effectiveGnomonicFOV()),
            canvasSize: size,
            projector: projection.equatorialProjector(rotation: starField.rotation)
        )
    }

    /// 地平線から空へ向かって薄れるにじみを描く。単色の空に奥行きを与える。
    private func drawHorizonGlow(ctx: GraphicsContext, size: CGSize, projection: GnomonicProjectionContext) {
        let coefficients = horizonCoefficients(projection: projection)
        let normalLength = hypot(coefficients.a, coefficients.b)
        // 天頂・天底を向いているときは地平線が画面の無限遠にあり、向きが定まらない。
        guard normalLength > 1e-6 else { return }
        // 空の側（value > 0）へ向かう単位ベクトルと、画面中心から地平線への符号付き距離。
        let normal = CGVector(dx: coefficients.a / normalLength, dy: coefficients.b / normalLength)
        let center = CGPoint(x: projection.cx, y: projection.cy)
        let distance = coefficients.value(at: center) / normalLength
        let start = CGPoint(x: center.x - normal.dx * distance, y: center.y - normal.dy * distance)
        let reach = projection.scale * tan(StarMapLayout.horizonGlowAltitude * .pi / 180)
        let end = CGPoint(x: start.x + normal.dx * reach, y: start.y + normal.dy * reach)
        let glow = StarMapPalette.horizonGlow(sunAltitude: viewModel.sunAltitude)
        ctx.fill(
            Rectangle().path(in: CGRect(origin: .zero, size: size)),
            with: .linearGradient(
                Gradient(colors: [glow.color.opacity(glow.opacity), glow.color.opacity(0)]),
                startPoint: start,
                endPoint: end
            )
        )
    }

    private func horizonCoefficients(
        projection: GnomonicProjectionContext
    ) -> GnomonicProjectionMath.HorizonLineCoefficients {
        GnomonicProjectionMath.horizonLineCoefficients(
            cx: projection.cx,
            cy: projection.cy,
            scale: projection.scale,
            forwardZ: projection.forward.z,
            rightZ: projection.right.z,
            upZ: projection.up.z
        )
    }

    /// 地面の半平面（画面内に見えている部分）。地平線が画面に入っていなければ nil。
    private func groundPath(size: CGSize, projection: GnomonicProjectionContext) -> Path? {
        let groundPolygon = GnomonicProjectionMath.clippedGroundPolygon(
            in: CGRect(origin: .zero, size: size),
            coefficients: horizonCoefficients(projection: projection)
        )
        guard groundPolygon.count >= 3 else { return nil }
        var path = Path()
        path.move(to: groundPolygon[0])
        for point in groundPolygon.dropFirst() {
            path.addLine(to: point)
        }
        path.closeSubpath()
        return path
    }

    /// 視点が連続的に動いている可能性があるか（ドラッグ・ピンチ・ジャイロ・時刻スライダー操作中）。
    /// 星座ラベルの再配置を間引く判断に使う。動きが止まれば通常どおり配置し直す。
    private var isViewMoving: Bool {
        gestureDragOffset != .zero || gestureScale != 1.0 || inertiaTask != nil
            || viewModel.isGyroMode || viewModel.isTimeSliderScrubbing
    }

    private var currentMoonBrightness: Double {
        StarMapPalette.moonBrightness(
            moonAltitude: viewModel.moonAltitude,
            moonPhase: viewModel.moonPhase
        )
    }

    /// 上層: 明るい恒星（シンチレーション）と、それより手前に描くラベル・月・惑星・地形など。
    private func drawForegroundLayer(ctx: GraphicsContext, size: CGSize,
                                     projection: GnomonicProjectionContext,
                                     scintillationTime: Double) {
        // 明るい恒星
        let moonBright = currentMoonBrightness
        let isDark = viewModel.isNight
        let starField = viewModel.starField
        let geometry = StarMapComputation.catalogGeometry
        let catalog = StarCatalog.stars
        let terrain = viewModel.terrainProfile
        let fontSize = labelFontSize
        let tone = labelTone
        let twilightLimit = twilightLimitingMagnitude
        let selectionTarget = viewModel.selectionTarget
        let selectedStarIndex: Int? = {
            if case .star(let catalogIndex) = selectionTarget { return catalogIndex }
            return nil
        }()
        // 星名・惑星名・放射点名を描いた範囲と月の範囲。星座名はこれらを避けて置く。
        var occupiedRects: [CGRect] = []
        starField.forEachProjectedStar(
            in: starField.brightCatalogIndices,
            projector: projection.equatorialProjector(rotation: starField.rotation)
        ) { index, sinAltitude, pt in
            // 地平線より下の星は地面の上に浮いて見えるため描かない（カメラ映像の上では従来どおり）。
            if drawsDynamicSky, sinAltitude <= 0 { return }
            let star = catalog[index]
            let altitude = asin(min(1, sinAltitude)) * 180 / .pi
            // 地平線や地形に隠れた星の名前だけが地面の上に浮かないようにする。
            let hasLabel = star.magnitude < StarMapStarStyle.labelMagnitudeLimit && !star.name.isEmpty
                && star.magnitude <= twilightLimit
                && isAboveObstruction(altitude: altitude, catalogIndex: index, starField: starField, terrain: terrain)
            let extent = StarMapStarStyle.drawExtent(magnitude: star.magnitude)
                + (hasLabel ? StarMapStarStyle.labelCullingMargin : 0)
            guard StarMapStarStyle.isPotentiallyVisible(pt, extent: extent, canvasSize: size) else { return }
            drawStar(ctx: ctx, at: pt, magnitude: star.magnitude,
                     isDark: isDark, precomputedColor: geometry.colors[index],
                     altitude: altitude,
                     moonBrightness: moonBright,
                     twilightLimitingMagnitude: twilightLimit,
                     scintillationTime: scintillationTime,
                     starRA: star.ra)
            // 選択中の星は選択リングがラベルに重なるため描かない。名前は情報カードに出ている。
            if hasLabel, selectedStarIndex != index,
               let bounds = drawSideLabel(
                   ctx: ctx, text: star.localizedName, at: pt,
                   objectRadius: StarMapStarStyle.radius(magnitude: star.magnitude),
                   fontSize: fontSize - StarMapLayout.secondaryLabelFontSizeReduction,
                   color: tone.starLabelColor, canvasSize: size
               ) {
                occupiedRects.append(bounds)
            }
        }

        // 月・惑星・放射点の位置を先に求め、名前の範囲を星座名の配置から除く。
        func projected(altitude: Double, azimuth: Double) -> CGPoint? {
            guard altitude > StarMapLayout.minimumDrawnObjectAltitude else { return nil }
            return projection.project(altitudeRadians: altitude * .pi / 180, azimuthRadians: azimuth * .pi / 180)
        }
        let moonPoint = projected(altitude: viewModel.moonAltitude, azimuth: viewModel.moonAzimuth)
        if let moonPoint {
            let radius = StarMapLayout.moonRadius
            occupiedRects.append(CGRect(x: moonPoint.x - radius, y: moonPoint.y - radius,
                                        width: radius * 2, height: radius * 2))
        }
        let planets: [(planet: PlanetPosition, point: CGPoint)] = viewModel.showsPlanets
            ? viewModel.planetPositions.compactMap { planet in
                projected(altitude: planet.altitude, azimuth: planet.azimuth).map { (planet, $0) }
            }
            : []
        let radiants: [(shower: MeteorShower, point: CGPoint)] = viewModel.showsMeteorShowers
            ? viewModel.meteorShowerRadiants.compactMap { radiant in
                projected(altitude: radiant.altitude, azimuth: radiant.azimuth).map { (radiant.shower, $0) }
            }
            : []
        let bounds = CGRect(origin: .zero, size: size)
        for entry in planets where bounds.contains(entry.point) {
            let labelSize = ConstellationLabelLayoutEngine.estimateLabelSize(
                text: entry.planet.localizedName, fontSize: Double(fontSize)
            )
            if let placement = Self.sideLabelPlacement(
                for: entry.point,
                objectRadius: Self.planetRadius(magnitude: entry.planet.magnitude),
                labelSize: labelSize,
                canvasSize: size
            ) {
                occupiedRects.append(placement.bounds)
            }
        }
        for entry in radiants where bounds.contains(entry.point) {
            let labelSize = ConstellationLabelLayoutEngine.estimateLabelSize(
                text: entry.shower.localizedName,
                fontSize: Double(fontSize - StarMapLayout.secondaryLabelFontSizeReduction)
            )
            if let placement = Self.sideLabelPlacement(
                for: entry.point,
                objectRadius: StarMapLayout.meteorRadiantExtent,
                labelSize: labelSize,
                canvasSize: size
            ) {
                occupiedRects.append(placement.bounds)
            }
        }

        // 星座名ラベル
        if viewModel.showsConstellationLabels {
            var constellationLabelCandidates: [ConstellationLabelCandidate] = []
            for label in viewModel.constellationLabels
            where StarMapViewModel.isAboveObstruction(altitude: label.alt, azimuth: label.az, terrain: terrain) {
                let alt = label.alt * .pi / 180
                let az  = label.az  * .pi / 180
                if let pt = projection.project(altitudeRadians: alt, azimuthRadians: az) {
                    constellationLabelCandidates.append(
                        ConstellationLabelCandidate(name: label.name, anchor: pt, priority: label.alt)
                    )
                }
            }

            for placement in viewModel.labelPlacements(
                candidates: constellationLabelCandidates,
                canvasSize: size,
                reservedBottomInset: showsCardinalOverlay ? Double(cardinalOverlayBottomInset) + 20 : 0,
                reservedTopInset: Double(labelTopInset),
                fontSize: Double(fontSize),
                occupiedRects: occupiedRects,
                isViewMoving: isViewMoving
            ) {
                ctx.draw(
                    Text(placement.name)
                        .font(.system(size: fontSize))
                        .foregroundColor(tone.constellationLabelColor),
                    at: placement.origin,
                    anchor: .topLeading
                )
            }
        }

        // 月
        if let moonPoint {
            // 輝面は太陽の方向（Meeus 48 章の位置角）を空の向きに合わせて描く
            let brightLimbScreenAngle = viewModel.moonBrightLimbZenithAngle.flatMap { zenithAngle in
                Self.moonBrightLimbScreenAngle(
                    zenithAngleDegrees: zenithAngle,
                    altitudeDegrees: viewModel.moonAltitude,
                    azimuthDegrees: viewModel.moonAzimuth
                ) { altitudeRadians, azimuthRadians in
                    projection.project(altitudeRadians: altitudeRadians, azimuthRadians: azimuthRadians)
                }
            }
            drawMoon(ctx: ctx, at: moonPoint, phase: viewModel.moonPhase, brightLimbScreenAngle: brightLimbScreenAngle)
        }

        // 銀河系中心
        if let point = projected(altitude: viewModel.galacticCenterAltitude,
                                 azimuth: viewModel.galacticCenterAzimuth) {
            drawGalacticCenter(ctx: ctx, at: point)
        }

        // 惑星（選択中は選択リングが名前に重なるため、名前を描かない）
        for entry in planets {
            drawPlanet(ctx: ctx, at: entry.point, planet: entry.planet, fontSize: fontSize, tone: tone,
                       canvasSize: size,
                       showsLabel: selectionTarget != .planet(name: entry.planet.name))
        }

        // 流星群放射点
        for entry in radiants {
            drawMeteorShowerRadiant(ctx: ctx, at: entry.point, shower: entry.shower, fontSize: fontSize,
                                    canvasSize: size,
                                    showsLabel: selectionTarget != .meteorShowerRadiant(showerID: entry.shower.id))
        }

        // 地形シルエット（最前面: 天体を自然に隠す）
        if let terrain {
            drawGnomonicTerrainSilhouette(
                ctx: ctx,
                project: { alt, az in
                    projection.project(altitudeRadians: alt, azimuthRadians: az)
                },
                centerAz: effectiveGnomonicCenter(size: size).az,
                fov: effectiveGnomonicFOV(),
                size: size,
                terrain: terrain,
                groundPath: groundPath(size: size, projection: projection)
            )
        }

        if let selected = viewModel.selectedObject,
           let point = projection.project(
               altitudeRadians: selected.altitude * .pi / 180,
               azimuthRadians: selected.azimuth * .pi / 180
           ) {
            drawSelectionRing(ctx: ctx, at: point)
        }

        drawCrosshair(ctx: ctx, cx: projection.cx, cy: projection.cy, tone: tone)
    }

    /// 恒星が地平線（0°）と地形の遮蔽仰角より上にあるか。方位角は地形があるときだけ求める。
    private func isAboveObstruction(
        altitude: Double,
        catalogIndex: Int,
        starField: StarMapComputation.StarField,
        terrain: TerrainProfile?
    ) -> Bool {
        guard altitude > 0 else { return false }
        guard let terrain, let position = starField.starPosition(catalogIndex: catalogIndex) else { return true }
        return StarMapViewModel.isAboveObstruction(altitude: altitude, azimuth: position.azimuth, terrain: terrain)
    }

    /// 線分の両端がキャンバス（`margin` だけ外側へ広げた矩形）の同じ辺の外側にあり、線分全体が見えないか。
    /// 画面をまたぐ線分を落とさないよう、片側に寄っている場合だけ true を返す。
    nonisolated static func isSegmentOutsideCanvas(_ p1: CGPoint, _ p2: CGPoint,
                                                   canvasSize: CGSize, margin: Double) -> Bool {
        (p1.x < -margin && p2.x < -margin)
            || (p1.x > canvasSize.width + margin && p2.x > canvasSize.width + margin)
            || (p1.y < -margin && p2.y < -margin)
            || (p1.y > canvasSize.height + margin && p2.y > canvasSize.height + margin)
    }

    // MARK: - Gnomonic Ground / Horizon / Cardinals

    /// 地面と地平線を描き、地面の範囲を返す（空の側だけに描く切り抜きに使う）。
    @discardableResult
    private func drawGnomonicGround(ctx: GraphicsContext,
                                    size: CGSize,
                                    projection: GnomonicProjectionContext) -> Path? {
        let rect = CGRect(origin: .zero, size: size)
        let groundPath = groundPath(size: size, projection: projection)

        if let groundPath {
            ctx.fill(
                groundPath,
                with: .color(
                    horizonOverlayStyle.groundFillColor.opacity(horizonOverlayStyle.groundFillOpacity)
                )
            )
        }

        if let horizonSegment = GnomonicProjectionMath.horizonLineSegment(
            in: rect, coefficients: horizonCoefficients(projection: projection)
        ) {
            var horizonPath = Path()
            horizonPath.move(to: horizonSegment.0)
            horizonPath.addLine(to: horizonSegment.1)
            ctx.stroke(horizonPath,
                       with: .color(horizonOverlayStyle.horizonStrokeColor),
                       lineWidth: 1)
        }
        return groundPath
    }

    private func cardinalLabelPlacements(size: CGSize) -> [CardinalOverlayPlacement] {
        let center = effectiveGnomonicCenter(size: size)
        return Self.cardinalLabelPlacements(
            size: size,
            centerAlt: center.alt,
            centerAz: center.az,
            roll: effectiveGnomonicRoll(),
            fov: effectiveGnomonicFOV()
        )
    }

    /// 画面下部オーバーレイに表示する方位ラベルの配置候補を返します。
    nonisolated static func cardinalLabelPlacements(
        size: CGSize,
        centerAlt: Double,
        centerAz: Double,
        roll: Double,
        fov: Double
    ) -> [CardinalOverlayPlacement] {
        let cardinals: [(Double, String)] = [
            (0, StarMapPresentation.azimuthName(for: 0)),
            (45, StarMapPresentation.azimuthName(for: 45)),
            (90, StarMapPresentation.azimuthName(for: 90)),
            (135, StarMapPresentation.azimuthName(for: 135)),
            (180, StarMapPresentation.azimuthName(for: 180)),
            (225, StarMapPresentation.azimuthName(for: 225)),
            (270, StarMapPresentation.azimuthName(for: 270)),
            (315, StarMapPresentation.azimuthName(for: 315))
        ]

        let minX = Double(StarMapLayout.cardinalLabelSidePadding)
        let maxX = size.width - Double(StarMapLayout.cardinalLabelSidePadding)
        var placements: [(index: Int, placement: CardinalOverlayPlacement)] = []
        // 画面外のラベルは左右それぞれ画面に最も近いものだけを端へ寄せる（複数を同じ位置へ重ねない）。
        var leftEdgeCandidate: (index: Int, azimuthDegrees: Double, label: String, x: Double)?
        var rightEdgeCandidate: (index: Int, azimuthDegrees: Double, label: String, x: Double)?

        for (index, cardinal) in cardinals.enumerated() {
            let (azimuthDegrees, label) = cardinal
            guard let x = projectedCardinalLabelX(
                azimuthDegrees: azimuthDegrees,
                size: size,
                centerAlt: centerAlt,
                centerAz: centerAz,
                roll: roll,
                fov: fov
            ) else {
                continue
            }

            if x < minX {
                if leftEdgeCandidate == nil || x > (leftEdgeCandidate?.x ?? -.infinity) {
                    leftEdgeCandidate = (index, azimuthDegrees, label, x)
                }
            } else if x > maxX {
                if rightEdgeCandidate == nil || x < (rightEdgeCandidate?.x ?? .infinity) {
                    rightEdgeCandidate = (index, azimuthDegrees, label, x)
                }
            } else {
                placements.append((
                    index,
                    CardinalOverlayPlacement(azimuthDegrees: azimuthDegrees, label: label, x: x)
                ))
            }
        }

        for candidate in [leftEdgeCandidate, rightEdgeCandidate].compactMap({ $0 }) {
            let clampedX = clampedCardinalLabelX(candidate.x, sizeWidth: size.width)
            // 端へ寄せた結果、画面内のラベルと重なる場合は表示しない。
            guard placements.allSatisfy({
                abs($0.placement.x - clampedX) >= StarMapLayout.cardinalLabelMinimumSpacing
            }) else {
                continue
            }
            placements.append((
                candidate.index,
                CardinalOverlayPlacement(
                    azimuthDegrees: candidate.azimuthDegrees,
                    label: candidate.label,
                    x: clampedX
                )
            ))
        }

        return placements
            .sorted { $0.index < $1.index }
            .map(\.placement)
    }

    /// 方位ラベルが画面端で切れないように X 座標を制限します。
    nonisolated static func clampedCardinalLabelX(_ x: Double, sizeWidth: Double) -> Double {
        let minX = Double(StarMapLayout.cardinalLabelSidePadding)
        let maxX = sizeWidth - Double(StarMapLayout.cardinalLabelSidePadding)
        return min(max(x, minX), maxX)
    }

    /// 方位ラベルの固定オーバーレイ Y 座標を返します。
    nonisolated static func cardinalOverlayY(
        sizeHeight: Double,
        bottomInset: Double = Double(StarMapLayout.cardinalLabelBottomInset)
    ) -> Double {
        sizeHeight - bottomInset
    }

    nonisolated private static func projectedCardinalLabelX(
        azimuthDegrees: Double,
        size: CGSize,
        centerAlt: Double,
        centerAz: Double,
        roll: Double,
        fov: Double
    ) -> Double? {
        guard let point = GnomonicProjectionMath.projectPoint(
            size: size,
            centerAlt: centerAlt,
            centerAz: centerAz,
            roll: roll,
            fov: fov,
            altitudeDegrees: -1.5,
            azimuthDegrees: azimuthDegrees
        ) else {
            return nil
        }
        return Double(point.x)
    }

    // MARK: - Hit Testing (タップ/クリック判定 — 心射図法)

    /// タップ/クリック座標にある天体を返す。月・惑星・放射点・銀河系中心を恒星より優先し、
    /// それらが無ければ近くの恒星（名前付きの星すべてと、肉眼で目立つ無名の星）を返す。
    /// 閾値 (pt) 以内に何も無ければ nil。
    /// 描画と同じ投影（ロール込み）を使うため、ジャイロ操作中も画面上の見た目どおりに当たる。
    private func hitTest(
        at tapPoint: CGPoint,
        size: CGSize,
        threshold: CGFloat = StarMapLayout.selectionHitRadius
    ) -> StarMapSelectionTarget? {
        let projection = gnomonicProjection(size: size)

        var nearest: (target: StarMapSelectionTarget, distance: CGFloat)?
        for object in viewModel.selectableNonStellarObjects {
            guard let point = projection.project(
                altitudeRadians: object.altitude * .pi / 180,
                azimuthRadians: object.azimuth * .pi / 180
            ) else { continue }
            let distance = hypot(point.x - tapPoint.x, point.y - tapPoint.y)
            if distance <= threshold, distance < (nearest?.distance ?? .infinity) {
                nearest = (object.target, distance)
            }
        }
        if let nearest {
            return nearest.target
        }

        // 地平線より下、または地形シルエットに隠れている星は描画上見えないため選択対象から外す。
        // 薄明で描かれていない暗い星も対象にしない。
        let terrain = viewModel.terrainProfile
        let visibleLimit = min(twilightLimitingMagnitude, StarMapStarStyle.limitingMagnitude(fov: effectiveGnomonicFOV()))
        let selectableStars = viewModel.starField.selectableStarPositions().filter {
            $0.star.magnitude <= visibleLimit
                && Self.isSelectableForHitTest(altitude: $0.altitude, azimuth: $0.azimuth, terrain: terrain)
        }
        let index = StarMapSpatialIndex(
            stars: selectableStars,
            projection: { projection.project(altitudeRadians: $0, azimuthRadians: $1) },
            canvasSize: size,
            maxMagnitude: .infinity,
            minAltitude: 0
        )
        guard let star = index.nearest(to: tapPoint, threshold: threshold) else { return nil }
        return .star(catalogIndex: star.catalogIndex)
    }

    /// 選択中の天体の画面上の位置。投影できない（視線の後ろ側にある）場合は nil。
    private func selectionPoint(size: CGSize) -> CGPoint? {
        guard let selected = viewModel.selectedObject else { return nil }
        return gnomonicProjection(size: size).project(
            altitudeRadians: selected.altitude * .pi / 180,
            azimuthRadians: selected.azimuth * .pi / 180
        )
    }

    /// 選択中の天体が描画領域の外へ出たか。視点を動かして見えなくなったら選択を外すために使う。
    private func isSelectionOffCanvas(size: CGSize) -> Bool {
        guard viewModel.selectionTarget != nil, size.width > 0, size.height > 0 else { return false }
        guard let point = selectionPoint(size: size) else { return true }
        return !CGRect(origin: .zero, size: size).contains(point)
    }

    // MARK: - Accessibility

    /// 画面内に見えている主な天体（月・惑星・放射点・明るい名前付きの星）。恒星は明るい順。
    private func visibleMajorObjects(size: CGSize) -> [StarMapSelectedObject] {
        let projection = gnomonicProjection(size: size)
        let bounds = CGRect(origin: .zero, size: size)
        func isOnCanvas(_ object: StarMapSelectedObject) -> Bool {
            projection.project(
                altitudeRadians: object.altitude * .pi / 180,
                azimuthRadians: object.azimuth * .pi / 180
            ).map(bounds.contains) ?? false
        }
        let terrain = viewModel.terrainProfile
        let stars = viewModel.starField.starPositions(maxMagnitude: StarMapStarStyle.labelMagnitudeLimit)
            .filter {
                !$0.star.name.isEmpty
                    && Self.isSelectableForHitTest(altitude: $0.altitude, azimuth: $0.azimuth, terrain: terrain)
            }
            .sorted { $0.star.magnitude < $1.star.magnitude }
            .compactMap { viewModel.object(for: .star(catalogIndex: $0.catalogIndex)) }
        return (viewModel.selectableNonStellarObjects + stars)
            .filter(isOnCanvas)
            .prefix(StarMapLayout.accessibilityObjectLimit)
            .map { $0 }
    }

    /// VoiceOver 用の要約。視線の向きと視野、選択中の天体、見えている主な天体を伝える。
    /// 天体の列挙は投影を伴うため、VoiceOver が有効なときだけ行う。
    private func accessibilitySummary(size: CGSize) -> String {
        let center = effectiveGnomonicCenter(size: size)
        let separator = L10n.tr("list.separator")
        var sentences = [
            [
                StarMapPresentation.azimuthName(for: center.az),
                L10n.tr("仰角") + " " + DisplayFormat.degrees(center.alt, fractionDigits: 0),
                L10n.format("視野 %.0f°", effectiveGnomonicFOV())
            ].joined(separator: separator)
        ]
        if let selected = viewModel.selectedObject {
            sentences.append(L10n.format("選択中: %@", selected.accessibilityDescription))
        }
        if isVoiceOverEnabled {
            let names = visibleMajorObjects(size: size).map(\.name)
            if !names.isEmpty {
                sentences.append(L10n.format("見えている天体: %@", names.joined(separator: separator)))
            }
        }
        return sentences.joined(separator: L10n.tr("reason.separator"))
    }

    /// 画面内の主な天体を順に選択する（VoiceOver のカスタムアクション用）。
    private func selectNextVisibleObject(size: CGSize) {
        let objects = visibleMajorObjects(size: size)
        guard !objects.isEmpty else {
            viewModel.clearSelection()
            return
        }
        let currentIndex = objects.firstIndex { $0.target == viewModel.selectionTarget }
        let nextIndex = currentIndex.map { ($0 + 1) % objects.count } ?? 0
        viewModel.select(objects[nextIndex].target)
    }

    /// クリック選択の対象になるかを返す。地平線（0°）または地形の遮蔽仰角以下の天体は対象外。
    nonisolated static func isSelectableForHitTest(
        altitude: Double,
        azimuth: Double,
        terrain: TerrainProfile?
    ) -> Bool {
        // 地形シルエットの描画と同じく、負の遮蔽仰角は地平線 (0°) として扱う。
        let obstructionAltitude = max(0, terrain?.horizonAngle(forAzimuth: azimuth) ?? 0)
        return altitude > obstructionAltitude
    }

    // MARK: - Drag Gesture (心射図法 カメラ空間ドラッグ)

    private func gnomonicDragGesture(size: CGSize) -> some Gesture {
        DragGesture()
            .updating($gestureDragOffset) { value, state, _ in
                state = value.translation
            }
            .onChanged { [self] _ in
                // 新しいドラッグが始まったら、前の慣性を止める。
                if inertiaTask != nil {
                    inertiaTask?.cancel()
                    inertiaTask = nil
                }
            }
            .onEnded { [self] value in
                guard !isDragSuppressedByPinch else {
                    isDragSuppressedByPinch = false
                    return
                }
                let fov = effectiveGnomonicFOV()
                let scale = GnomonicProjectionMath.projectionScale(size: size, horizontalFOV: fov)
                let adjustedCenter = GnomonicProjectionMath.adjustedCenter(
                    altitude: viewModel.viewAltitude,
                    azimuth: viewModel.viewAzimuth,
                    translation: value.translation,
                    scale: scale
                )
                viewModel.viewAltitude = adjustedCenter.alt
                viewModel.viewAzimuth = adjustedCenter.az
                startDragInertia(
                    remaining: CGSize(
                        width: value.predictedEndTranslation.width - value.translation.width,
                        height: value.predictedEndTranslation.height - value.translation.height
                    ),
                    scale: scale
                )
            }
    }

    /// 慣性で進める移動量（pt）を返す。短すぎる余りは無視し、長すぎる余りは上限で頭打ちにする。
    nonisolated static func dragInertiaTranslation(remaining: CGSize) -> CGSize? {
        let distance = hypot(remaining.width, remaining.height)
        guard distance >= StarMapLayout.dragInertiaMinimumDistance else { return nil }
        let limited = min(distance, StarMapLayout.dragInertiaMaximumDistance)
        return CGSize(width: remaining.width / distance * limited, height: remaining.height / distance * limited)
    }

    /// 慣性の進み具合（0...1 の時間に対する 0...1 の移動割合）。始めは速く、終わりに向けて減速する。
    nonisolated static func dragInertiaProgress(_ fraction: Double) -> Double {
        let t = min(1, max(0, fraction))
        return 1 - pow(1 - t, 3)
    }

    /// 指を離したあとも、はじいた向きへ少し流してから止める。「視差効果を減らす」では行わない。
    private func startDragInertia(remaining: CGSize, scale: Double) {
        inertiaTask?.cancel()
        inertiaTask = nil
        guard !reduceMotion, !viewModel.isGyroMode,
              let total = Self.dragInertiaTranslation(remaining: remaining) else { return }
        inertiaTask = Task { @MainActor in
            let clock = ContinuousClock()
            let start = clock.now
            var applied = 0.0
            while !Task.isCancelled {
                let elapsed = clock.now - start
                let seconds = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
                let progress = Self.dragInertiaProgress(seconds / StarMapLayout.dragInertiaDuration)
                let step = progress - applied
                applied = progress
                let center = GnomonicProjectionMath.adjustedCenter(
                    altitude: viewModel.viewAltitude,
                    azimuth: viewModel.viewAzimuth,
                    translation: CGSize(width: total.width * step, height: total.height * step),
                    scale: scale
                )
                viewModel.viewAltitude = center.alt
                viewModel.viewAzimuth = center.az
                if progress >= 1 {
                    // 止まったことを伝え、星座名の配置を確定させる。
                    inertiaTask = nil
                    break
                }
                try? await Task.sleep(for: .milliseconds(16))
            }
        }
    }

    // MARK: - Pinch Gesture (視野角ズーム)

    /// ピンチで水平視野角を調整する。広げると狭くなる (望遠鏡的ズームイン)。
    private var pinchGesture: some Gesture {
        MagnifyGesture()
            .updating($gestureScale) { value, state, _ in
                state = value.magnification
            }
            .onChanged { [self] _ in
                inertiaTask?.cancel()
                if !isDragSuppressedByPinch {
                    isDragSuppressedByPinch = true
                }
            }
            .onEnded { [self] value in
                // ドラッグが続いていれば、その終了時（または両方が止まった時）に解除する。
                if gestureDragOffset == .zero {
                    isDragSuppressedByPinch = false
                }
                guard allowsManualFOVAdjustment else { return }
                viewModel.fov = StarMapLayout.clampedFOV(viewModel.fov / max(0.1, value.magnification))
            }
    }

    private var isGestureIdle: Bool {
        gestureDragOffset == .zero && gestureScale == 1.0
    }

    private func onCanvasAppear(_ size: CGSize) {
        guard size.width > 0, size.height > 0 else { return }
        viewModel.updateCanvasSize(size)
        viewModel.applyInitialPoseIfNeeded()
    }
}

extension StarMapCanvasView {
    /// スクロール量からズーム後の視野角を計算します。
    nonisolated static func zoomedFOV(currentFOV: Double, scrollDeltaY: Double, preciseScrolling: Bool) -> Double {
        let sensitivity = preciseScrolling ? 1.2 : 4.0
        return StarMapLayout.clampedFOV(currentFOV - scrollDeltaY * sensitivity)
    }
}

// MARK: - Preview

#Preview {
    let appController = AppController()
    let vm = StarMapViewModel(appController: appController)
    return StarMapCanvasView(viewModel: vm)
        .frame(width: 400, height: 500)
}

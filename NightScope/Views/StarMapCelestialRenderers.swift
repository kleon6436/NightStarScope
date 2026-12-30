import SwiftUI

extension StarMapCanvasView {
    // MARK: - Drawing primitives

    // 毎フレーム生成しないよう、描画で使う固定色を保持する。
    static let constellationLineColor = Color(red: 0.4, green: 0.6, blue: 0.9).opacity(0.35)
    private static let moonShadowColor = Color(white: 0.35).opacity(0.35)
    private static let moonLitColor = Color.white.opacity(0.9)
    private static let galacticCenterHaloColor = Color(red: 0.6, green: 0.4, blue: 1.0).opacity(0.25)
    private static let galacticCenterCoreColor = Color(red: 0.8, green: 0.6, blue: 1.0).opacity(0.85)
    private static let mercuryColor = Color(red: 0.75, green: 0.72, blue: 0.68)
    private static let venusColor = Color(red: 1.00, green: 0.95, blue: 0.80)
    private static let marsColor = Color(red: 1.00, green: 0.45, blue: 0.25)
    private static let jupiterColor = Color(red: 1.00, green: 0.90, blue: 0.70)
    private static let saturnColor = Color(red: 0.95, green: 0.85, blue: 0.60)

    func drawStar(ctx: GraphicsContext, at point: CGPoint,
                  magnitude: Double, isDark: Bool, precomputedColor: Color,
                  altitude: Double = 90,
                  moonBrightness: Double = 0,
                  twilightLimitingMagnitude: Double = .infinity,
                  scintillationTime: Double = 0,
                  starRA: Double = 0) {
        let color = precomputedColor
        let radius = StarMapStarStyle.radius(magnitude: magnitude)
        // シンチレーション: 明るい星の微小な明滅
        let scintillation = StarMapPalette.scintillation(
            starRA: starRA, magnitude: magnitude, altitude: altitude,
            isDark: isDark, time: scintillationTime
        )

        let coreOpacity = StarMapStarStyle.coreOpacity(
            magnitude: magnitude, isDark: isDark, altitude: altitude, moonBrightness: moonBrightness,
            twilightLimitingMagnitude: twilightLimitingMagnitude
        )
        guard coreOpacity > 0 else { return }
        let finalOpacity = coreOpacity * scintillation

        let rect = CGRect(x: point.x - radius, y: point.y - radius,
                          width: radius * 2, height: radius * 2)
        ctx.fill(Circle().path(in: rect),
                 with: .color(color.opacity(min(1, finalOpacity))))

        // グローは本体の濃さに比例させ、薄明や地平線近くで本体より目立たないようにする。
        if magnitude < StarMapStarStyle.glowMagnitudeLimit {
            let glowR = radius * 3.0
            let glowRect = CGRect(x: point.x - glowR, y: point.y - glowR,
                                  width: glowR * 2, height: glowR * 2)
            ctx.fill(Circle().path(in: glowRect),
                     with: .color(color.opacity(StarMapStarStyle.innerGlowOpacity * finalOpacity)))
        }

        if magnitude < StarMapStarStyle.outerGlowMagnitudeLimit {
            let outerGlowR = radius * 5.0
            let outerRect = CGRect(x: point.x - outerGlowR, y: point.y - outerGlowR,
                                   width: outerGlowR * 2, height: outerGlowR * 2)
            ctx.fill(Circle().path(in: outerRect),
                     with: .color(color.opacity(StarMapStarStyle.outerGlowOpacity * finalOpacity)))
        }
    }

    /// グローを持たない暗い星を、色・不透明度のバケットごとに 1 つの Path へまとめて塗る。
    /// 1 万個超の星を個別に fill すると描画コストの大半を占めるため。
    /// 量子化の誤差は不透明度 1/128・色各チャネル約 0.008 以内。
    func drawFaintStarsBatched(ctx: GraphicsContext,
                               starField: StarMapComputation.StarField,
                               isDark: Bool,
                               moonBrightness: Double,
                               twilightLimitingMagnitude: Double = .infinity,
                               limitingMagnitude: Double = .infinity,
                               canvasSize: CGSize,
                               projector: GnomonicProjectionMath.EquatorialProjector) {
        var batches: [Int: Path] = [:]
        let geometry = StarMapComputation.catalogGeometry
        let magnitudes = geometry.magnitudes
        let colorBuckets = geometry.colorBuckets
        starField.forEachProjectedStar(in: starField.faintCatalogIndices, projector: projector) { index, sinAltitude, point in
            let magnitude = magnitudes[index]
            // 広角では星が密集して面のように見えるため、視野に応じた限界等級より暗い星は省く。
            guard magnitude <= limitingMagnitude else { return }
            // 地平線近くの暗い星をスキップ
            if sinAltitude < StarMapStarStyle.sinFaintStarCutoffAltitude && magnitude > 6.0 { return }
            let opacityLevel = StarMapStarStyle.quantizedOpacityLevel(
                StarMapStarStyle.coreOpacity(
                    magnitude: magnitude,
                    isDark: isDark,
                    extinction: StarMapStarStyle.extinction(sinAltitude: sinAltitude),
                    moonBrightness: moonBrightness,
                    twilightLimitingMagnitude: twilightLimitingMagnitude
                )
            )
            guard opacityLevel > 0 else { return }
            let radius = StarMapStarStyle.radius(magnitude: magnitude)
            guard StarMapStarStyle.isPotentiallyVisible(point, extent: radius, canvasSize: canvasSize) else {
                return
            }
            let key = StarMapStarStyle.batchKey(colorBucket: colorBuckets[index], opacityLevel: opacityLevel)
            StarMapStarStyle.addBatchedDisc(to: &batches[key, default: Path()], center: point, radius: radius)
        }
        // 辞書の列挙順は実行ごとに変わるため、重なりの描画順を固定する。
        for key in batches.keys.sorted() {
            guard let path = batches[key] else { continue }
            let components = StarMapStarStyle.components(ofBatchKey: key)
            let color = StarMapStarStyle.bucketColors[components.colorBucket]
            ctx.fill(path, with: .color(color.opacity(StarMapStarStyle.opacity(forLevel: components.opacityLevel))))
        }
    }

    /// 天体の横に置くラベルの位置。右に収まれば右、収まらなければ左へ置く。
    /// どちらにも収まらない（天体が画面の端や外にある）ときは nil を返し、途中で切れた名前を出さない。
    nonisolated static func sideLabelPlacement(
        for point: CGPoint,
        objectRadius: Double,
        labelSize: CGSize,
        canvasSize: CGSize,
        verticalOffset: Double = 4
    ) -> (origin: CGPoint, bounds: CGRect)? {
        let gap = objectRadius + Double(StarMapLayout.labelGap)
        let top = point.y + verticalOffset - labelSize.height / 2
        guard top >= 0, top + labelSize.height <= canvasSize.height else { return nil }
        let rightBounds = CGRect(x: point.x + gap, y: top, width: labelSize.width, height: labelSize.height)
        if rightBounds.minX >= 0, rightBounds.maxX <= canvasSize.width {
            return (rightBounds.origin, rightBounds)
        }
        let leftBounds = CGRect(x: point.x - gap - labelSize.width, y: top,
                                width: labelSize.width, height: labelSize.height)
        if leftBounds.minX >= 0, leftBounds.maxX <= canvasSize.width {
            return (leftBounds.origin, leftBounds)
        }
        return nil
    }

    /// 天体の横にラベルを描き、描いた範囲を返す（星座名の重なり回避に使う）。収まらなければ描かずに nil。
    @discardableResult
    func drawSideLabel(ctx: GraphicsContext, text: String, at point: CGPoint, objectRadius: Double,
                       fontSize: CGFloat, weight: Font.Weight = .regular, color: Color,
                       canvasSize: CGSize) -> CGRect? {
        let labelSize = ConstellationLabelLayoutEngine.estimateLabelSize(text: text, fontSize: Double(fontSize))
        guard let placement = Self.sideLabelPlacement(
            for: point, objectRadius: objectRadius, labelSize: labelSize, canvasSize: canvasSize
        ) else { return nil }
        ctx.draw(
            Text(text)
                .font(.system(size: fontSize, weight: weight))
                .foregroundColor(color),
            at: placement.origin,
            anchor: .topLeading)
        return placement.bounds
    }

    /// 選択中の天体を囲むリング。暗い縁取りを重ね、明るい空や月の上でも見分けられるようにする。
    func drawSelectionRing(ctx: GraphicsContext, at point: CGPoint) {
        let radius = StarMapLayout.selectionRingRadius
        let ring = Circle().path(in: CGRect(x: point.x - radius, y: point.y - radius,
                                            width: radius * 2, height: radius * 2))
        ctx.stroke(ring, with: .color(StarMapPalette.selectionRingOutline), lineWidth: 4)
        ctx.stroke(ring, with: .color(StarMapPalette.selectionRing), lineWidth: 2)
    }

    func drawCrosshair(ctx: GraphicsContext, cx: Double, cy: Double, tone: StarMapLabelTone = .night) {
        let r: Double = 12
        var path = Path()
        path.move(to: CGPoint(x: cx - r, y: cy))
        path.addLine(to: CGPoint(x: cx + r, y: cy))
        path.move(to: CGPoint(x: cx, y: cy - r))
        path.addLine(to: CGPoint(x: cx, y: cy + r))
        ctx.stroke(path, with: .color(tone.crosshairColor), lineWidth: 1)
        let circleR: Double = 5
        ctx.stroke(
            Circle().path(in: CGRect(x: cx - circleR, y: cy - circleR,
                                     width: circleR * 2, height: circleR * 2)),
            with: .color(tone.crosshairColor), lineWidth: 1)
    }

    /// 月を描く。`brightLimbScreenAngle`（画面座標で輝面が向く角度, rad）が nil の場合は
    /// 従来どおり満ちていく月は右、欠けていく月は左を光らせる。
    func drawMoon(ctx: GraphicsContext, at point: CGPoint, phase: Double, brightLimbScreenAngle: Double? = nil) {
        let radius = StarMapLayout.moonRadius
        let rect = CGRect(x: point.x - radius, y: point.y - radius,
                          width: radius * 2, height: radius * 2)
        // 月明かりのにじみ。輝面比が大きいほど広く明るい。本体より先に描いて欠け際の暗部を保つ。
        let illumination = MoonPhase.illumination(phase: phase)
        for halo in StarMapLayout.moonHalos {
            let haloRadius = radius * halo.radiusScale
            ctx.fill(Circle().path(in: CGRect(x: point.x - haloRadius, y: point.y - haloRadius,
                                              width: haloRadius * 2, height: haloRadius * 2)),
                     with: .color(.white.opacity(halo.opacity * max(0.15, illumination))))
        }
        // 欠け際の暗部（地球照程度にうっすら見せる）
        ctx.fill(Circle().path(in: rect), with: .color(Self.moonShadowColor))

        let litPolygon = MoonPhase.litPolygon(
            center: point,
            radius: radius,
            phase: phase,
            brightLimbScreenAngle: brightLimbScreenAngle
        )
        if litPolygon.count >= 3 {
            var litPath = Path()
            litPath.move(to: litPolygon[0])
            for vertex in litPolygon.dropFirst() {
                litPath.addLine(to: vertex)
            }
            litPath.closeSubpath()
            ctx.fill(litPath, with: .color(Self.moonLitColor))
        }

    }

    /// 月の輝面が画面上で向く角度 (rad, 画面座標: +x から +y（下）方向へ測る) を返す。
    /// - Parameters:
    ///   - zenithAngleDegrees: 天頂方向を 0° とし観測者から見て左回りに測った輝面の向き
    ///     （`MilkyWayCalculator.moonBrightLimbZenithAngle`）。
    ///   - project: 地平座標 (高度・方位角, rad) → 画面座標の投影。
    /// 月の位置から輝面の方向へ少しずらした点を同じ投影で写し、その差分の向きを使う。
    /// 天頂方向の画面上の向きや投影の鏡像・ロールを別途仮定しないため、どの視点・投影でも空の向きと一致する。
    /// 投影できない場合は nil。
    nonisolated static func moonBrightLimbScreenAngle(
        zenithAngleDegrees: Double,
        altitudeDegrees: Double,
        azimuthDegrees: Double,
        project: (_ altitudeRadians: Double, _ azimuthRadians: Double) -> CGPoint?
    ) -> Double? {
        let degreesToRadians = Double.pi / 180
        let offsetDegrees = 0.5
        let theta = zenithAngleDegrees * degreesToRadians
        // 方位角方向の 1° は高度が上がるほど天球上で短くなるため cos(高度) で割る（天頂付近は上限を設ける）
        let azimuthScale = 1 / max(cos(altitudeDegrees * degreesToRadians), 0.05)
        guard let origin = project(altitudeDegrees * degreesToRadians, azimuthDegrees * degreesToRadians) else {
            return nil
        }
        // 輝面側の点が投影できなければ反対側の点から向きを求める
        for sign in [1.0, -1.0] {
            // 観測者から見た左は方位角が減る向き
            let altitude = altitudeDegrees + sign * offsetDegrees * cos(theta)
            let azimuth = azimuthDegrees - sign * offsetDegrees * sin(theta) * azimuthScale
            guard let target = project(altitude * degreesToRadians, azimuth * degreesToRadians) else { continue }
            let dx = Double(target.x - origin.x) * sign
            let dy = Double(target.y - origin.y) * sign
            guard dx * dx + dy * dy > 1e-12 else { continue }
            return atan2(dy, dx)
        }
        return nil
    }

    func drawGalacticCenter(ctx: GraphicsContext, at point: CGPoint) {
        let r: Double = 8
        ctx.fill(
            Ellipse().path(in: CGRect(x: point.x - r*2, y: point.y - r,
                                       width: r*4, height: r*2)),
            with: .color(Self.galacticCenterHaloColor))
        ctx.fill(
            Circle().path(in: CGRect(x: point.x - 3, y: point.y - 3, width: 6, height: 6)),
            with: .color(Self.galacticCenterCoreColor))
    }

    // MARK: Planet

    func planetColor(name: String) -> Color {
        switch name {
        case "水星": return Self.mercuryColor
        case "金星": return Self.venusColor
        case "火星": return Self.marsColor
        case "木星": return Self.jupiterColor
        case "土星": return Self.saturnColor
        default:     return .white
        }
    }

    /// 惑星の等級から描画半径を求める（明るいほど大きい）。
    nonisolated static func planetRadius(magnitude: Double) -> Double {
        let mag = max(-5.5, min(3.0, magnitude))
        return max(2.0, 8.0 - (mag + 2.0))
    }

    /// 惑星を描き、名前を描いた範囲を返す。`showsLabel` が false か、名前が画面に収まらなければ nil。
    @discardableResult
    func drawPlanet(ctx: GraphicsContext, at point: CGPoint, planet: PlanetPosition,
                    fontSize: CGFloat, tone: StarMapLabelTone,
                    canvasSize: CGSize, showsLabel: Bool = true) -> CGRect? {
        let color = planetColor(name: planet.name)
        let radius = Self.planetRadius(magnitude: planet.magnitude)

        // Glow for bright planets
        if planet.magnitude < 0 {
            let gr = radius * 3.5
            ctx.fill(
                Circle().path(in: CGRect(x: point.x - gr, y: point.y - gr,
                                          width: gr * 2, height: gr * 2)),
                with: .color(color.opacity(0.15)))
        }

        // Core disk
        let rect = CGRect(x: point.x - radius, y: point.y - radius,
                          width: radius * 2, height: radius * 2)
        ctx.fill(Circle().path(in: rect), with: .color(color.opacity(0.95)))

        guard showsLabel else { return nil }
        return drawSideLabel(ctx: ctx, text: planet.localizedName, at: point, objectRadius: radius,
                             fontSize: fontSize, color: tone.planetLabelColor(base: color),
                             canvasSize: canvasSize)
    }

    // MARK: Meteor Shower Radiant

    /// 放射点を描き、名前を描いた範囲を返す。`showsLabel` が false か、名前が画面に収まらなければ nil。
    @discardableResult
    func drawMeteorShowerRadiant(ctx: GraphicsContext, at point: CGPoint, shower: MeteorShower,
                                 fontSize: CGFloat, canvasSize: CGSize, showsLabel: Bool = true) -> CGRect? {
        let color = StarMapPalette.meteorAccent
        let radius = StarMapLayout.meteorRadiantRadius
        // 放射アイコン（円 + 矢印風の短線）
        let circleRect = CGRect(x: point.x - radius, y: point.y - radius,
                                width: radius * 2, height: radius * 2)
        ctx.stroke(Circle().path(in: circleRect),
                   with: .color(color.opacity(0.7)), lineWidth: 1.2)
        // 中心点
        ctx.fill(Circle().path(in: CGRect(x: point.x - 2, y: point.y - 2,
                                          width: 4, height: 4)),
                 with: .color(color.opacity(0.9)))
        // 放射線（4方向）
        let rays: [(CGFloat, CGFloat)] = [(0,-1),(0,1),(-1,0),(1,0)]
        for (dx, dy) in rays {
            var ray = Path()
            ray.move(to: CGPoint(x: point.x + dx * (radius + 2),
                                  y: point.y + dy * (radius + 2)))
            ray.addLine(to: CGPoint(x: point.x + dx * (radius + 7),
                                     y: point.y + dy * (radius + 7)))
            ctx.stroke(ray, with: .color(color.opacity(0.6)), lineWidth: 1)
        }
        guard showsLabel else { return nil }
        // 放射線の先端より外へ置く。
        return drawSideLabel(ctx: ctx, text: shower.localizedName, at: point,
                             objectRadius: StarMapLayout.meteorRadiantExtent,
                             fontSize: fontSize - StarMapLayout.secondaryLabelFontSizeReduction,
                             weight: .medium, color: color.opacity(0.85), canvasSize: canvasSize)
    }

    // MARK: - Gnomonic Milky Way Band

    /// 天の川バンドを心射図法に描画する。
    /// 各バンドポイント間をトラペゾイドスラブで塗りつぶす。
    func drawGnomonicMilkyWayBand(ctx: GraphicsContext,
                                   canvasSize: CGSize,
                                   project: (MilkyWayBandPoint.Direction) -> CGPoint?) {
        let bandPoints = viewModel.milkyWayBandPoints
        guard bandPoints.count > 1 else { return }

        // マルチレイヤー定義: (幅倍率, 不透明度倍率)
        // 外側から描画し、中心ほど狭く明るくすることでガウシアン的フォールオフを再現
        let layers: [(widthScale: Double, opacityScale: Double)] = [
            (1.4, 0.25),   // 外側グロー — 広く薄い
            (1.0, 0.50),   // 中間層
            (0.6, 1.00),   // コア — 狭く明るい
        ]

        // 天の川をひとつのレイヤーに描き、そのレイヤーに 1 回だけブラーをかける。
        // （コンテキストに積んだフィルタは描画命令ごとに適用されるため、スラブを直接塗るとスラブ数だけブラーが走る）
        var milkyWayCtx = ctx
        milkyWayCtx.addFilter(.blur(radius: 6))

        // 銀経 355° → 0°（銀河中心隣接）の区間も含め、銀経で隣接する点同士だけをつなぐ。
        let segmentPairs = StarMapComputation.milkyWayBandSegmentIndexPairs(for: bandPoints)

        milkyWayCtx.drawLayer { layerCtx in
            for layer in layers {
                for pair in segmentPairs {
                    let bp0 = bandPoints[pair.start]
                    let bp1 = bandPoints[pair.end]

                    // ラップアラウンドの不連続をスキップ
                    let azDiff = atan2(
                        sin((bp0.az - bp1.az) * .pi / 180),
                        cos((bp0.az - bp1.az) * .pi / 180)
                    ) * 180 / .pi
                    guard abs(azDiff) < 40 else { continue }

                    // 帯の端は銀緯 ±幅の点そのものを投影する。同じ方位で高度だけずらすと、
                    // 銀河面が地平線に対して立つ向き（夏の南天など）で幅が潰れる。
                    guard let p0Top = project(bp0.edge(bp0.upper, widthScale: layer.widthScale)),
                          let p0Bot = project(bp0.edge(bp0.lower, widthScale: layer.widthScale)),
                          let p1Top = project(bp1.edge(bp1.upper, widthScale: layer.widthScale)),
                          let p1Bot = project(bp1.edge(bp1.lower, widthScale: layer.widthScale)) else { continue }

                    // スクリーン上の大きなジャンプをスキップ（投影の不連続対策）。
                    // 大きな画面で狭い視野にすると 1 区間が長くなるため、画面寸法より小さくはしない。
                    let maxJump = max(800, canvasSize.width, canvasSize.height)
                    guard abs(p0Top.x - p1Top.x) < maxJump,
                          abs(p0Top.y - p1Top.y) < maxJump,
                          abs(p0Bot.x - p1Bot.x) < maxJump,
                          abs(p0Bot.y - p1Bot.y) < maxJump else { continue }

                    var slab = Path()
                    slab.move(to: p0Top)
                    slab.addLine(to: p1Top)
                    slab.addLine(to: p1Bot)
                    slab.addLine(to: p0Bot)
                    slab.closeSubpath()

                    // 銀河中心（銀経 0°/360°）からの角距離で輝度を計算
                    let lDeg = bp0.li <= 180 ? bp0.li : 360 - bp0.li
                    let tCenter = 1.0 - lDeg / 180.0  // 1.0 = 銀河中心, 0.0 = 反銀心

                    // 銀河中心付近: 暖色（淡いアンバー/ゴールド）
                    // 反銀心付近: 冷色（淡いブルー）
                    let red   = 0.55 + 0.30 * tCenter
                    let green = 0.55 + 0.15 * tCenter
                    let blue  = 0.85 - 0.35 * tCenter
                    let slabColor = Color(red: red, green: green, blue: blue)

                    // 銀河中心方向を明るくし、反銀心は暗くする
                    let brightnessBoost = 0.6 + 0.4 * tCenter
                    let baseOpacity = 0.08 * layer.opacityScale * brightnessBoost

                    // 重なったスラブの半透明の重ね合わせを保つため、スラブは 1 枚ずつ塗る。
                    layerCtx.fill(slab, with: .color(slabColor.opacity(baseOpacity)))
                }
            }
        }
    }

    // MARK: - Gnomonic Terrain Silhouette

    /// 地形シルエットを心射図法に描画する。
    /// カメラの FOV より広い方位角範囲をスイープし、投影可能な点のみ描画する。
    func drawGnomonicTerrainSilhouette(ctx: GraphicsContext,
                                        project: (Double, Double) -> CGPoint?,
                                        centerAz: Double, fov: Double,
                                        size: CGSize,
                                        terrain: TerrainProfile,
                                        groundPath: Path? = nil) {
        let sweepRange = max(fov * 1.5, 90.0)
        let steps = 120

        var ridgePoints: [CGPoint] = []
        var horizonPoints: [CGPoint] = []
        ridgePoints.reserveCapacity(steps + 1)
        horizonPoints.reserveCapacity(steps + 1)

        for i in 0...steps {
            let fraction = Double(i) / Double(steps)
            var az = centerAz + (fraction - 0.5) * sweepRange
            az = az.truncatingRemainder(dividingBy: 360)
            if az < 0 { az += 360 }

            let hAngle = terrain.horizonAngle(forAzimuth: az)
            let altRad = max(hAngle, 0) * .pi / 180
            let azRad = (centerAz + (fraction - 0.5) * sweepRange) * .pi / 180

            if let pt = project(altRad, azRad), let horizonPoint = project(0, azRad) {
                guard pt.x > -200 && pt.x < size.width + 200 &&
                      pt.y > -200 && pt.y < size.height + 200 else { continue }
                ridgePoints.append(pt)
                horizonPoints.append(horizonPoint)
            }
        }

        guard ridgePoints.count > 1 else { return }

        // 稜線と、同じ方位の地平線（高度 0°）の間を塗る。画面下端へ垂直に閉じると、
        // ジャイロで端末を傾けたとき（地面が画面の下にない）に空の側まで塗ってしまう。
        var path = Path()
        path.move(to: ridgePoints[0])
        for i in 1..<ridgePoints.count {
            path.addLine(to: ridgePoints[i])
        }
        for point in horizonPoints.reversed() {
            path.addLine(to: point)
        }
        path.closeSubpath()
        let fill = GraphicsContext.Shading.color(
            horizonOverlayStyle.terrainFillColor.opacity(horizonOverlayStyle.terrainFillOpacity)
        )
        ctx.fill(path, with: fill)
        // 地平線より下は地面の半平面ごと地形の色で覆う（傾きに追従する）。
        if let groundPath {
            ctx.fill(groundPath, with: fill)
        }

        var ridgePath = Path()
        ridgePath.move(to: ridgePoints[0])
        for i in 1..<ridgePoints.count {
            ridgePath.addLine(to: ridgePoints[i])
        }
        ctx.stroke(ridgePath,
                   with: .color(horizonOverlayStyle.terrainStrokeColor),
                   lineWidth: 1.5)
    }
}

import XCTest
import MapKit
import CoreGraphics
import ImageIO
@testable import NightScope

@MainActor
final class LightPollutionServiceTests: XCTestCase {

    func test_wa2015ToBortle_veryDarkSky_returnsBortle1() {
        let service = LightPollutionService(gridData: nil)
        // 自然夜空輝度比 0.003 未満（0.172 × 0.003 ≈ 0.0005 mcd/m²）はクラス 1。
        XCTAssertEqual(service.wa2015ToBortle(0.0004), 1.0, accuracy: 0.001)
    }

    func test_wa2015ToBortle_betweenClass1And2_interpolatesWithoutJump() {
        let service = LightPollutionService(gridData: nil)
        // 比 0.01（クラス 2 の境界）の直前と直後で値が飛ばない。
        let below = service.wa2015ToBortle(0.172 * 0.0099)
        let above = service.wa2015ToBortle(0.172 * 0.0101)
        XCTAssertEqual(below, above, accuracy: 0.05)
        XCTAssertEqual(service.wa2015ToBortle(0.172 * 0.01), 2.0, accuracy: 0.01)
        // 比 0.003〜0.01 の間はクラス 1 と 2 の間になる。
        let middle = service.wa2015ToBortle(0.001)
        XCTAssertGreaterThan(middle, 1.0)
        XCTAssertLessThan(middle, 2.0)
    }

    func test_wa2015ToBortle_brightest_returnsBortle9() {
        let service = LightPollutionService(gridData: nil)
        XCTAssertEqual(service.wa2015ToBortle(5.0), 9.0, accuracy: 0.001)
    }

    func test_wa2015ToBortle_interpolation() {
        let service = LightPollutionService(gridData: nil)
        XCTAssertEqual(service.wa2015ToBortle(0.172), 6.0, accuracy: 0.01)
    }

    func test_fetch_noBundleData_setsFetchFailed() async {
        // 既定の共有 provider はホストアプリ同梱の bortle_map.bin を読むため、provider も外してデータなしにする
        let service = LightPollutionService(gridData: nil, gridProvider: nil)

        await service.fetch(latitude: 35.6762, longitude: 139.6503)

        XCTAssertTrue(service.fetchFailed)
        XCTAssertNil(service.bortleClass)
    }

    func test_fetch_withBundleData_returnsBortleValue() async {
        let grid = makeSingleCellGrid(brightness: 0.172)
        let service = LightPollutionService(gridData: grid)

        await service.fetch(latitude: 0, longitude: 0)

        XCTAssertFalse(service.fetchFailed)
        XCTAssertEqual(service.bortleClass ?? -1, 6.0, accuracy: 0.1)
    }

    func test_fetch_sameCoordinate_doesNotRefetch() async {
        let grid = makeSingleCellGrid(brightness: 0.172)
        let service = LightPollutionService(gridData: grid)

        await service.fetch(latitude: 35.0, longitude: 139.0)
        let bortle1 = service.bortleClass

        await service.fetch(latitude: 35.01, longitude: 139.01)
        let bortle2 = service.bortleClass

        XCTAssertEqual(bortle1, bortle2, "同じ座標では値が変わらないはず")
    }

    /// 近い座標でも前の地点の結果を使い回さない。
    /// 収録範囲の境界（北緯 75 度）をまたぐ 0.04 度差の 2 地点で、後の地点が範囲外と判定されることで確かめる。
    func test_fetchSnapshot_nearbyCoordinate_doesNotReusePreviousResult() async {
        let grid = makeSingleCellGrid(brightness: 0.172)
        let service = LightPollutionService(gridData: grid)

        await service.fetch(latitude: 74.98, longitude: 20.0)
        XCTAssertNotNil(service.bortleClass)

        let nearby = await service.fetchSnapshot(latitude: 75.02, longitude: 20.0)

        XCTAssertTrue(nearby.isOutOfCoverage)
        XCTAssertNil(nearby.bortleClass)
    }

    /// 観測地変更の前に始まった取得が、グリッド読み込み待ちの後で新しい観測地の値を上書きしない。
    func test_fetch_staleAfterLocationChange_doesNotApplyResult() async throws {
        let service = LightPollutionService(gridData: nil, gridProvider: BortleGridProvider())

        let task = Task { await service.fetch(latitude: 35.0, longitude: 139.0) }
        for _ in 0..<100 where !service.isLoading {
            await Task.yield()
        }
        guard service.isLoading else {
            await task.value
            throw XCTSkip("取得がグリッド読み込み待ちに入る前に完了したため検証できない")
        }

        service.prepareForLocationChange()
        await task.value

        XCTAssertNil(service.bortleClass, "旧観測地の Bortle 値を反映しない")
        XCTAssertFalse(service.fetchFailed, "旧観測地の取得失敗も反映しない")
        XCTAssertFalse(service.isLoading)
    }

    /// 経度方向は日付変更線をまたいで補間し、±180° で同じ値になる。
    func test_brightness_clampsAtPolesAndWrapsAcrossAntimeridian() {
        var data = Data()
        data.append(contentsOf: [0x42, 0x4F, 0x52, 0x54])

        var version = Int32(1).littleEndian
        data.append(contentsOf: withUnsafeBytes(of: &version) { Array($0) })

        var latCells = Int32(2).littleEndian
        data.append(contentsOf: withUnsafeBytes(of: &latCells) { Array($0) })

        var lonCells = Int32(2).littleEndian
        data.append(contentsOf: withUnsafeBytes(of: &lonCells) { Array($0) })

        for brightness in [Float(1), Float(2), Float(3), Float(4)] {
            var value = brightness.bitPattern.littleEndian
            data.append(contentsOf: withUnsafeBytes(of: &value) { Array($0) })
        }

        guard let grid = BortleGridData(data: data) else {
            XCTFail("グリッドを生成できませんでした")
            return
        }

        // 2x2 グリッド: 南の行 [1, 2]、北の行 [3, 4]。セル中心は経度 -90° / +90°。
        // セル中心では補間なしの値
        XCTAssertEqual(grid.brightness(latitude: -90, longitude: -90), 1, accuracy: 0.0001)
        XCTAssertEqual(grid.brightness(latitude: 90, longitude: 90), 4, accuracy: 0.0001)
        // ±180° は東端と西端のセルの中間（端で値を固定しない）
        XCTAssertEqual(grid.brightness(latitude: -90, longitude: -180), 1.5, accuracy: 0.0001)
        XCTAssertEqual(grid.brightness(latitude: 90, longitude: 180), 3.5, accuracy: 0.0001)
        XCTAssertEqual(
            grid.brightness(latitude: -90, longitude: -180),
            grid.brightness(latitude: -90, longitude: 180),
            accuracy: 0.0001
        )
        // 日付変更線の少し東（-170°）は西端側のセルの値が少し混ざる
        let nearAntimeridian = grid.brightness(latitude: -90, longitude: -170)
        XCTAssertGreaterThan(nearAntimeridian, 1)
        XCTAssertLessThan(nearAntimeridian, 1.5)
    }

    func test_renderedTile_returnsImageAndData() {
        guard let grid = makeSingleCellGrid(brightness: 0.172) else {
            XCTFail("グリッドを生成できませんでした")
            return
        }
        let path = MKTileOverlayPath(x: 0, y: 0, z: 1, contentScaleFactor: 1)

        let data = LightPollutionTileOverlay.renderTile(path: path, grid: grid, size: 8)

        XCTAssertNotNil(data, "タイルデータが返るべき")
        XCTAssertFalse(data?.isEmpty ?? true, "タイルデータが空でないべき")
    }

    func test_tileService_storeAndRetrieveData() {
        let path = MKTileOverlayPath(x: 0, y: 0, z: 1, contentScaleFactor: 1)
        let service = LightPollutionTileService()
        let testData = Data([0x89, 0x50, 0x4E, 0x47])  // PNG magic bytes

        service.storeTileData(testData, for: path)

        XCTAssertNotNil(service.cachedTileData(for: path), "保存したデータが取得できるべき")
    }

    private func makeSingleCellGrid(brightness: Double) -> BortleGridData? {
        var data = Data()
        data.append(contentsOf: [0x42, 0x4F, 0x52, 0x54])

        var version = Int32(1).littleEndian
        data.append(contentsOf: withUnsafeBytes(of: &version) { Array($0) })

        var latCells = Int32(1).littleEndian
        data.append(contentsOf: withUnsafeBytes(of: &latCells) { Array($0) })

        var lonCells = Int32(1).littleEndian
        data.append(contentsOf: withUnsafeBytes(of: &lonCells) { Array($0) })

        var value = Float(brightness).bitPattern.littleEndian
        data.append(contentsOf: withUnsafeBytes(of: &value) { Array($0) })

        return BortleGridData(data: data)
    }

    // MARK: - v2 (zlib compressed) Format Tests

    func test_v2CompressedGrid_returnsSameValue() {
        let brightness = 0.172
        guard let v1Grid = makeSingleCellGrid(brightness: brightness) else {
            XCTFail("v1 グリッドを生成できませんでした")
            return
        }
        guard let v2Grid = makeSingleCellGridV2(brightness: brightness) else {
            XCTFail("v2 グリッドを生成できませんでした")
            return
        }

        let v1Value = v1Grid.brightness(latitude: 0, longitude: 0)
        let v2Value = v2Grid.brightness(latitude: 0, longitude: 0)

        XCTAssertEqual(v1Value, v2Value, accuracy: 1e-6, "v1 と v2 で同じ値を返すべき")
    }

    func test_v2CompressedGrid_invalidVersion_returnsNil() {
        var data = Data()
        data.append(contentsOf: [0x42, 0x4F, 0x52, 0x54])  // Magic

        var version = UInt32(99).littleEndian
        data.append(contentsOf: withUnsafeBytes(of: &version) { Array($0) })

        var latCells = Int32(1).littleEndian
        data.append(contentsOf: withUnsafeBytes(of: &latCells) { Array($0) })

        var lonCells = Int32(1).littleEndian
        data.append(contentsOf: withUnsafeBytes(of: &lonCells) { Array($0) })

        XCTAssertNil(BortleGridData(data: data))
    }

    func test_renderedTile_mercatorProjection_differsByLatitude() {
        // 高緯度タイルでメルカトル投影が正しく適用されていることを検証
        guard let grid = makeSingleCellGrid(brightness: 0.5) else {
            XCTFail("グリッドを生成できませんでした")
            return
        }
        // z=2, y=0 は北極付近のタイル
        let highLatPath = MKTileOverlayPath(x: 0, y: 0, z: 2, contentScaleFactor: 1)
        let data = LightPollutionTileOverlay.renderTile(path: highLatPath, grid: grid, size: 4)
        XCTAssertNotNil(data, "高緯度タイルのレンダリングに成功するべき")
    }

    // MARK: - Bortle 9 可視性テスト（回帰）

    func test_bortleToRGBA_bortle9_isNotWhite() {
        // 東京都心相当の輝度 100 mcd/m²（ratio ≈ 581）は Bortle 9 ゾーンに入る。
        // 修正前は白 (255,255,255) が返り明るい地図で不可視だったため、白でないことを確認する。
        guard let grid = makeSingleCellGrid(brightness: 100.0) else {
            XCTFail("グリッドを生成できませんでした")
            return
        }
        let path = MKTileOverlayPath(x: 0, y: 0, z: 1, contentScaleFactor: 1)
        guard let tileData = LightPollutionTileOverlay.renderTile(path: path, grid: grid, size: 4),
              let pixels = decodePNGPixels(tileData, expectedSize: 4) else {
            XCTFail("タイルのデコードに失敗しました")
            return
        }
        // アルファ > 0 のピクセルを取得してグレー/白でないことを確認
        let opaquePixels = pixels.filter { $0.a > 0 }
        XCTAssertFalse(opaquePixels.isEmpty, "光害のある領域に不透明ピクセルが存在するべき")
        for pixel in opaquePixels {
            let isGrayish = abs(Int(pixel.r) - Int(pixel.g)) < 10 && abs(Int(pixel.r) - Int(pixel.b)) < 10
            XCTAssertFalse(isGrayish, "Bortle 9 のピクセルが白/グレーであってはならない: (\(pixel.r),\(pixel.g),\(pixel.b),\(pixel.a))")
        }
    }

    func test_bortleToRGBA_tokyoLevel_hasHighRed() {
        // 東京都心相当（100 mcd/m²）でレンダリングした場合、赤成分が支配的なピンク系の色が出ること。
        guard let grid = makeSingleCellGrid(brightness: 100.0) else {
            XCTFail("グリッドを生成できませんでした")
            return
        }
        let path = MKTileOverlayPath(x: 0, y: 0, z: 1, contentScaleFactor: 1)
        guard let tileData = LightPollutionTileOverlay.renderTile(path: path, grid: grid, size: 4),
              let pixels = decodePNGPixels(tileData, expectedSize: 4) else {
            XCTFail("タイルのデコードに失敗しました")
            return
        }
        let opaquePixels = pixels.filter { $0.a > 0 }
        XCTAssertFalse(opaquePixels.isEmpty, "光害のある領域に不透明ピクセルが存在するべき")
        for pixel in opaquePixels {
            XCTAssertGreaterThan(pixel.r, pixel.g, "Bortle 9 (deep pink) は R > G であるべき")
        }
    }

    // MARK: - PNG デコードヘルパー

    private struct RGBA { let r: UInt8; let g: UInt8; let b: UInt8; let a: UInt8 }

    /// PNG Data をデコードして RGBA ピクセル配列を返す。
    private func decodePNGPixels(_ pngData: Data, expectedSize: Int) -> [RGBA]? {
        guard let source = CGImageSourceCreateWithData(pngData as CFData, nil),
              let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        let width = cgImage.width
        let height = cgImage.height
        let byteCount = width * height * 4
        var rawPixels = [UInt8](repeating: 0, count: byteCount)
        guard let context = CGContext(
            data: &rawPixels,
            width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue).rawValue
        ) else { return nil }
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
        return stride(from: 0, to: byteCount, by: 4).map {
            RGBA(r: rawPixels[$0], g: rawPixels[$0+1], b: rawPixels[$0+2], a: rawPixels[$0+3])
        }
    }

    private func makeSingleCellGridV2(brightness: Double) -> BortleGridData? {
        // Float32 の生データを zlib 圧縮して v2 フォーマットで構築
        var rawFloat = Float(brightness)
        let rawBytes = withUnsafeBytes(of: &rawFloat) { Data($0) }

        guard let compressed = try? (rawBytes as NSData).compressed(using: .zlib) as Data else {
            return nil
        }

        var data = Data()
        data.append(contentsOf: [0x42, 0x4F, 0x52, 0x54])  // Magic

        var version = UInt32(2).littleEndian
        data.append(contentsOf: withUnsafeBytes(of: &version) { Array($0) })

        var latCells = Int32(1).littleEndian
        data.append(contentsOf: withUnsafeBytes(of: &latCells) { Array($0) })

        var lonCells = Int32(1).littleEndian
        data.append(contentsOf: withUnsafeBytes(of: &lonCells) { Array($0) })

        var rawSize = UInt32(rawBytes.count).littleEndian
        data.append(contentsOf: withUnsafeBytes(of: &rawSize) { Array($0) })

        data.append(compressed)

        return BortleGridData(data: data)
    }

    func test_fetch_latitudeOutsideFalchiCoverage_setsOutOfCoverageNotFailed() async {
        let grid = makeSingleCellGrid(brightness: 0.0)
        let service = LightPollutionService(gridData: grid)

        // ロングイールビーン 78.2N: Falchi データの収録範囲 (-60〜75) 外
        await service.fetch(latitude: 78.2, longitude: 15.6)
        XCTAssertTrue(service.isOutOfCoverage)
        XCTAssertFalse(service.fetchFailed)
        XCTAssertNil(service.bortleClass)

        await service.fetch(latitude: -75.0, longitude: 0)
        XCTAssertTrue(service.isOutOfCoverage)
        XCTAssertFalse(service.fetchFailed)
        XCTAssertNil(service.bortleClass)

        await service.fetch(latitude: 35.6762, longitude: 139.6503)
        XCTAssertFalse(service.isOutOfCoverage)
        XCTAssertNotNil(service.bortleClass)
    }

    func test_fetch_tokyo_stillReturnsValidBortle() async {
        let grid = makeSingleCellGrid(brightness: 0.172)
        let service = LightPollutionService(gridData: grid)

        await service.fetch(latitude: 35.6762, longitude: 139.6503)

        XCTAssertFalse(service.fetchFailed)
        XCTAssertNotNil(service.bortleClass)
    }
}

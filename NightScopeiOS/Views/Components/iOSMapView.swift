import SwiftUI
import MapKit
import UIKit

/// MKMapView を SwiftUI から扱う iOS 専用ラッパー。
struct iOSMapView: UIViewRepresentable {
    let pinCoordinate: CLLocationCoordinate2D?
    var onTap: (CLLocationCoordinate2D) -> Void
    let syncState: MapKitSyncState
    let onRegionChange: (CLLocationCoordinate2D, MKCoordinateSpan) -> Void
    let showLightPollution: Bool
    let centerTrigger: Int

    private var overlayAlpha: CGFloat {
        MapKitViewSharedLogic.overlayAlpha(showLightPollution: showLightPollution)
    }

    func makeUIView(context: Context) -> MKMapView {
        let mapView = MKMapView()
        mapView.delegate = context.coordinator
        mapView.cameraZoomRange = MKMapView.CameraZoomRange(
            minCenterCoordinateDistance: MapKitViewSharedLogic.minCenterCoordinateDistance
        )
        // 光害オーバーレイは表示するときにだけ載せる（`MapKitViewSharedLogic.applyMapUpdate`）。
        // 切り替えた直後にタイルを描けるよう、元データの読み込みだけ先に始めておく。
        LightPollutionTileService.shared.startGridWarmup()
        context.coordinator.observeBortleGridLoad(on: mapView)
        MapKitViewSharedLogic.setInitialRegionIfNeeded(on: mapView, pinCoordinate: pinCoordinate)

        // MapKit のダブルタップズームで単一タップが発火してピンが動かないよう、
        // 何もしないダブルタップ認識器を置き、その失敗を待ってから単一タップを認識する。
        let doubleTap = UITapGestureRecognizer(target: nil, action: nil)
        doubleTap.numberOfTapsRequired = 2
        doubleTap.cancelsTouchesInView = false
        doubleTap.delaysTouchesEnded = false
        doubleTap.delegate = context.coordinator
        mapView.addGestureRecognizer(doubleTap)
        context.coordinator.doubleTapRecognizer = doubleTap

        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleTap(_:)))
        tap.delegate = context.coordinator
        tap.require(toFail: doubleTap)
        mapView.addGestureRecognizer(tap)
        return mapView
    }

    func updateUIView(_ uiView: MKMapView, context: Context) {
        context.coordinator.parent = self
        // iOS 側では同じ MKMapView を再利用し、差分だけを coordinator 経由で反映する。
        MapKitViewSharedLogic.applyMapUpdate(
            on: uiView,
            state: context.coordinator.state,
            configuration: .init(
                pinCoordinate: pinCoordinate,
                syncState: syncState,
                centerTrigger: centerTrigger,
                overlayAlpha: overlayAlpha,
                viewingDirection: nil
            )
        )
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, MKMapViewDelegate, UIGestureRecognizerDelegate {
        var parent: iOSMapView
        let state: MapKitCoordinatorState
        private var gridLoadObserver: NSObjectProtocol?
        private weak var observedMapView: MKMapView?
        /// 単一タップが失敗を待つダブルタップ認識器（MapKit のズームと同時に認識させる）。
        weak var doubleTapRecognizer: UITapGestureRecognizer?

        init(_ parent: iOSMapView) {
            self.parent = parent
            self.state = MapKitCoordinatorState(
                syncTrigger: parent.syncState.trigger,
                centerTrigger: parent.centerTrigger
            )
        }

        func observeBortleGridLoad(on mapView: MKMapView) {
            guard gridLoadObserver == nil else { return }
            observedMapView = mapView
            gridLoadObserver = NotificationCenter.default.addObserver(
                forName: BortleGridProvider.gridDidLoadNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                // queue: .main 指定によりメインスレッド実行保証済み。
                MainActor.assumeIsolated {
                    guard let self, let mapView = self.observedMapView else { return }
                    MapKitViewSharedLogic.reloadLightPollutionOverlay(on: mapView)
                }
            }
        }

        isolated deinit {
            if let gridLoadObserver {
                NotificationCenter.default.removeObserver(gridLoadObserver)
            }
        }

        @objc func handleTap(_ gr: UITapGestureRecognizer) {
            guard gr.state == .ended else { return }
            guard let mapView = gr.view as? MKMapView else { return }
            let point = gr.location(in: mapView)
            let coord = mapView.convert(point, toCoordinateFrom: mapView)
            parent.onTap(coord)
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            true
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            // ダミーのダブルタップが MapKit 自身のダブルタップズームを妨げないようにする。
            guard let doubleTapRecognizer else { return false }
            return gestureRecognizer === doubleTapRecognizer || otherGestureRecognizer === doubleTapRecognizer
        }

        func mapView(_ mapView: MKMapView, regionDidChangeAnimated animated: Bool) {
            state.handleRegionDidChange(mapView: mapView, onRegionChange: parent.onRegionChange)
        }

        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            state.renderer(for: overlay, overlayAlpha: parent.overlayAlpha)
        }
    }
}

import SwiftUI
import MapKit

// MARK: - MapContainerView

/// 地図ビューを包む共通コンテナ（枠線・ラベル付き）。
private struct MapContainerView<Content: View>: View {
    let mapMinHeight: CGFloat
    let mapMaxHeight: CGFloat
    @ViewBuilder let content: () -> Content

    private var instructionText: String { L10n.tr("地図をクリックして場所を選択") }

    var body: some View {
        VStack(alignment: .leading, spacing: Layout.mapInstructionSpacing) {
            mapSurface
            instructionLabel
        }
    }

    private var mapSurface: some View {
        content()
            .frame(minHeight: mapMinHeight, maxHeight: mapMaxHeight)
            .clipShape(RoundedRectangle(cornerRadius: Layout.mapCornerRadius))
            .overlay(
                RoundedRectangle(cornerRadius: Layout.mapCornerRadius)
                    .stroke(.separator, lineWidth: Layout.mapSeparatorLineWidth)
            )
    }

    private var instructionLabel: some View {
        Text(instructionText)
            .font(.caption)
            .foregroundStyle(.secondary)
    }
}

// MARK: - NSViewRepresentable wrapper for MKMapView

/// MKMapView を SwiftUI へ橋渡しする representable。
struct MapKitViewRepresentable: NSViewRepresentable {
    let pinCoordinate: CLLocationCoordinate2D?
    var onTap: (CLLocationCoordinate2D) -> Void
    let syncState: MapKitSyncState
    let onRegionChange: (CLLocationCoordinate2D, MKCoordinateSpan) -> Void
    let showLightPollution: Bool
    /// 現在地取得成功時にインクリメントされるトリガー（変化時のみマップをセンタリング）
    let centerTrigger: Int
    /// 視野方向オーバーレイ（nil の場合は非表示）
    var viewingDirection: ViewingDirection?

    private var overlayAlpha: CGFloat {
        MapKitViewSharedLogic.overlayAlpha(showLightPollution: showLightPollution)
    }

    func makeNSView(context: Context) -> MKMapView {
        let mapView = MKMapView()
        mapView.delegate = context.coordinator
        mapView.cameraZoomRange = MKMapView.CameraZoomRange(minCenterCoordinateDistance: MapKitViewSharedLogic.minCenterCoordinateDistance)
        // 光害オーバーレイを常駐させタブ切り替え時のタイル再描画を防ぐ（alpha で表示/非表示を切り替える）
        mapView.addOverlay(LightPollutionTileOverlay(urlTemplate: nil), level: .aboveRoads)
        context.coordinator.observeBortleGridLoad(on: mapView)
        MapKitViewSharedLogic.setInitialRegionIfNeeded(on: mapView, pinCoordinate: pinCoordinate)
        // ダブルクリック（地図のズーム）の 1 回目で観測地が動かないよう、
        // 単クリックはダブルクリックが成立しなかったときだけ認識させる（delegate の shouldRequireFailureOf）。
        let doubleClick = NSClickGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleDoubleClick(_:)))
        doubleClick.numberOfClicksRequired = 2
        doubleClick.delegate = context.coordinator
        mapView.addGestureRecognizer(doubleClick)
        let click = NSClickGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleTap(_:)))
        click.delegate = context.coordinator
        mapView.addGestureRecognizer(click)
        context.coordinator.singleClickRecognizer = click
        context.coordinator.doubleClickRecognizer = doubleClick
        return mapView
    }

    func updateNSView(_ nsView: MKMapView, context: Context) {
        context.coordinator.parent = self
        MapKitViewSharedLogic.applyMapUpdate(
            on: nsView,
            state: context.coordinator.state,
            configuration: .init(
                pinCoordinate: pinCoordinate,
                syncState: syncState,
                centerTrigger: centerTrigger,
                overlayAlpha: overlayAlpha,
                viewingDirection: viewingDirection
            )
        )
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    class Coordinator: NSObject, MKMapViewDelegate, NSGestureRecognizerDelegate {
        var parent: MapKitViewRepresentable
        let state: MapKitCoordinatorState
        weak var singleClickRecognizer: NSClickGestureRecognizer?
        weak var doubleClickRecognizer: NSClickGestureRecognizer?
        private var gridLoadObserver: NSObjectProtocol?
        private weak var observedMapView: MKMapView?

        init(_ parent: MapKitViewRepresentable) {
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
                Task { @MainActor [weak self] in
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

        /// ダブルクリックは地図自身のズームに任せる。単クリックを失敗させるためだけに認識する。
        @objc func handleDoubleClick(_ gr: NSClickGestureRecognizer) {}

        func gestureRecognizer(
            _ gestureRecognizer: NSGestureRecognizer,
            shouldRequireFailureOf otherGestureRecognizer: NSGestureRecognizer
        ) -> Bool {
            gestureRecognizer === singleClickRecognizer && otherGestureRecognizer === doubleClickRecognizer
        }

        func gestureRecognizer(
            _ gestureRecognizer: NSGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: NSGestureRecognizer
        ) -> Bool {
            // ダブルクリック検出用の認識器が地図自身のズーム操作を妨げないようにする
            gestureRecognizer === doubleClickRecognizer || otherGestureRecognizer === doubleClickRecognizer
        }

        @objc func handleTap(_ gr: NSClickGestureRecognizer) {
            guard let mapView = gr.view as? MKMapView else { return }
            let point = gr.location(in: mapView)
            let coord = mapView.convert(point, toCoordinateFrom: mapView)
            parent.onTap(coord)
        }

        func mapView(_ mapView: MKMapView, regionDidChangeAnimated animated: Bool) {
            state.handleRegionDidChange(mapView: mapView, onRegionChange: parent.onRegionChange)
        }

        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            state.renderer(for: overlay, overlayAlpha: parent.overlayAlpha)
        }
    }
}

// MARK: - MapLocationPicker view

/// 地点選択のための地図 UI と補助ボタンをまとめたビュー。
struct MapLocationPicker: View, Equatable {
    let selectedCoordinate: CLLocationCoordinate2D
    let onSelect: (CLLocationCoordinate2D) -> Void
    let syncState: MapKitSyncState
    let onRegionChange: (CLLocationCoordinate2D, MKCoordinateSpan) -> Void
    let showLightPollution: Bool
    var onCurrentLocation: (() -> Void)? = nil
    var isLocating: Bool = false
    var centerTrigger: Int = 0
    var viewingDirection: ViewingDirection? = nil
    var mapMinHeight: CGFloat = Layout.mapMinHeight
    var mapMaxHeight: CGFloat = Layout.mapMaxHeight

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.selectedCoordinate.isSameCoordinate(as: rhs.selectedCoordinate) &&
        lhs.syncState == rhs.syncState &&
        lhs.showLightPollution == rhs.showLightPollution &&
        lhs.isLocating == rhs.isLocating &&
        lhs.centerTrigger == rhs.centerTrigger &&
        lhs.viewingDirection == rhs.viewingDirection &&
        lhs.mapMinHeight == rhs.mapMinHeight &&
        lhs.mapMaxHeight == rhs.mapMaxHeight
    }

    var body: some View {
        MapContainerView(mapMinHeight: mapMinHeight, mapMaxHeight: mapMaxHeight) {
            mapViewContent
        }
    }

    private var mapViewContent: some View {
        MapKitViewRepresentable(
            pinCoordinate: selectedCoordinate,
            onTap: onSelect,
            syncState: syncState,
            onRegionChange: onRegionChange,
            showLightPollution: showLightPollution,
            centerTrigger: centerTrigger,
            viewingDirection: viewingDirection
        )
        .overlay(alignment: .bottomTrailing) {
            currentLocationOverlay
        }
    }

    @ViewBuilder
    private var currentLocationOverlay: some View {
        if let onCurrentLocation {
            Button(action: onCurrentLocation) {
                currentLocationButtonLabel
            }
            .buttonStyle(.glass)
            .padding(Spacing.xs)
            .disabled(isLocating)
            .help(L10n.tr("現在地を取得"))
            .accessibilityLabel(L10n.tr("現在地を取得"))
            .accessibilityHint(L10n.tr("地図を現在地へ移動します"))
        }
    }

    @ViewBuilder
    private var currentLocationButtonLabel: some View {
        Group {
            if isLocating {
                ProgressView().controlSize(.small)
            } else {
                Image(systemName: AppIcons.Navigation.currentLocation)
                    .font(.system(size: Layout.mapIconSize))
            }
        }
        .frame(width: Layout.mapButtonSize, height: Layout.mapButtonSize)
    }
}

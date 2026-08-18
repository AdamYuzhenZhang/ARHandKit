import ARHandKit
import ARKit
import ImageIO
import RealityKit
import SwiftUI

/// A minimal AR camera host for the demo application.
///
/// The app owns `ARSession`; ARHandKit only supplies its configuration helper
/// and consumes frames. This avoids hiding AR session lifecycle choices from
/// apps that embed the package.
struct ARCameraView: UIViewRepresentable {
    @ObservedObject var model: DemoModel
    let trackingBackend: ARHandTrackingBackend
    let spatialHands: [SpatialHandPose]
    let showsSpatialSkeleton: Bool
    let showsHandOcclusion: Bool

    func makeCoordinator() -> Coordinator {
        Coordinator(
            processor: model.processor,
            mediaPipeTracker: model.mediaPipeTracker,
            model: model,
            trackingBackend: trackingBackend
        )
    }

    func makeUIView(context: Context) -> ARView {
        let view = ARView(
            frame: .zero,
            cameraMode: .ar,
            automaticallyConfigureSession: false
        )
        updateHandOcclusion(in: view)
        view.session.delegate = context.coordinator
        context.coordinator.installSpatialRenderer(in: view)
        context.coordinator.updateOrientation(from: view)
        context.coordinator.startSession(
            in: view,
            configuration: model.arConfiguration(for: trackingBackend)
        )

        return view
    }

    func updateUIView(_ uiView: ARView, context: Context) {
        updateHandOcclusion(in: uiView)
        context.coordinator.updateOrientation(from: uiView)
        context.coordinator.updateBackend(
            trackingBackend,
            in: uiView,
            configuration: model.arConfiguration(for: trackingBackend)
        )
        context.coordinator.renderSpatialHands(
            spatialHands,
            isVisible: showsSpatialSkeleton
        )
    }

    static func dismantleUIView(_ uiView: ARView, coordinator: Coordinator) {
        coordinator.stop()
        uiView.session.pause()
        uiView.session.delegate = nil
    }

    /// Keeps person segmentation available for depth sampling while allowing
    /// the demo to independently disable RealityKit's visual people occlusion.
    private func updateHandOcclusion(in view: ARView) {
        if showsHandOcclusion, trackingBackend == .vision {
            view.renderOptions.remove(.disablePersonOcclusion)
        } else {
            view.renderOptions.insert(.disablePersonOcclusion)
        }
    }
}

extension ARCameraView {
    final class Coordinator: NSObject, ARSessionDelegate, @unchecked Sendable {
        private let processor: ARHandVisionProvider
        private let mediaPipeTracker: ARHandMediaPipeProvider?
        private let orientation = LockedImageOrientation()
        private let backend: LockedTrackingBackend
        private let spatialRenderer = SpatialHandRenderer()
        private weak var model: DemoModel?

        init(
            processor: ARHandVisionProvider,
            mediaPipeTracker: ARHandMediaPipeProvider?,
            model: DemoModel,
            trackingBackend: ARHandTrackingBackend
        ) {
            self.processor = processor
            self.mediaPipeTracker = mediaPipeTracker
            self.model = model
            backend = LockedTrackingBackend(trackingBackend)
        }

        @MainActor
        func startSession(
            in view: ARView,
            configuration: ARHandVisionConfiguration
        ) {
            mediaPipeTracker?.setEnabled(backend.value == .mediaPipe)
            runSession(in: view, configuration: configuration)
        }

        @MainActor
        func updateBackend(
            _ newBackend: ARHandTrackingBackend,
            in view: ARView,
            configuration: ARHandVisionConfiguration
        ) {
            guard backend.setIfChanged(newBackend) else { return }
            mediaPipeTracker?.setEnabled(newBackend == .mediaPipe)
            runSession(in: view, configuration: configuration)
        }

        func stop() {
            mediaPipeTracker?.setEnabled(false)
        }

        @MainActor
        func installSpatialRenderer(in view: ARView) {
            spatialRenderer.install(in: view)
        }

        @MainActor
        func renderSpatialHands(
            _ hands: [SpatialHandPose],
            isVisible: Bool
        ) {
            spatialRenderer.render(hands, isVisible: isVisible)
        }

        @MainActor
        func updateOrientation(from view: ARView) {
            let interfaceOrientation =
                view.window?.windowScene?.interfaceOrientation ?? .portrait
            orientation.value = ARHandImageOrientation.backCamera(
                for: interfaceOrientation
            )
        }

        func session(_ session: ARSession, didUpdate frame: ARFrame) {
            switch backend.value {
            case .vision:
                processor.submit(frame, orientation: orientation.value)
            case .mediaPipe:
                mediaPipeTracker?.submit(
                    frame,
                    orientation: orientation.value
                )
            }
        }

        func session(_ session: ARSession, didFailWithError error: Error) {
            let message = error.localizedDescription
            Task { @MainActor [weak model] in
                model?.sessionFailed(message: message)
            }
        }

        func sessionWasInterrupted(_ session: ARSession) {
            Task { @MainActor [weak model] in
                model?.sessionInterrupted()
            }
        }

        func sessionInterruptionEnded(_ session: ARSession) {
            Task { @MainActor [weak model] in
                model?.sessionResumed()
            }
        }

        @MainActor
        private func runSession(
            in view: ARView,
            configuration: ARHandVisionConfiguration
        ) {
            do {
                // Both backends need the same ARKit depth and person-mask
                // semantics. Only the landmark detector changes.
                let sessionConfiguration = try configuration
                    .makeARWorldTrackingConfiguration()
                view.session.run(sessionConfiguration)
                model?.sessionStarted()
            } catch let error as ARHandKitError {
                model?.sessionUnsupported(message: error.localizedDescription)
            } catch {
                model?.sessionFailed(message: error.localizedDescription)
            }
        }
    }
}

/// ARKit may deliver session callbacks away from the main thread, while device
/// orientation changes arrive through UIKit on the main thread.
private final class LockedImageOrientation: @unchecked Sendable {
    private let lock = NSLock()
    private var storedValue: CGImagePropertyOrientation = .right

    var value: CGImagePropertyOrientation {
        get {
            lock.withLock { storedValue }
        }
        set {
            lock.withLock { storedValue = newValue }
        }
    }
}

private final class LockedTrackingBackend: @unchecked Sendable {
    private let lock = NSLock()
    private var storedValue: ARHandTrackingBackend

    init(_ value: ARHandTrackingBackend) {
        storedValue = value
    }

    var value: ARHandTrackingBackend {
        lock.withLock { storedValue }
    }

    func setIfChanged(_ value: ARHandTrackingBackend) -> Bool {
        lock.withLock {
            guard storedValue != value else { return false }
            storedValue = value
            return true
        }
    }
}

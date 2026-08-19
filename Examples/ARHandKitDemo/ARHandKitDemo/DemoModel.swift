import ARHandKit
import Combine
import Foundation

/// Owns the package objects and adapts their updates for the demo UI.
///
/// ARHandKit itself does not depend on SwiftUI or RealityKit. Keeping this
/// model in the example demonstrates how an app can own its session and UI
/// while reusing the package's processing pipeline.
@MainActor
final class DemoModel: ObservableObject {
    let configuration: ARHandVisionConfiguration
    let mediaPipeConfiguration: ARHandMediaPipeConfiguration
    let processor: ARHandVisionProvider
    let support: ARHandKitSupport
    let mediaPipeTracker: ARHandMediaPipeProvider?

    @Published private(set) var sessionState: DemoSessionState = .preparing
    @Published private(set) var latestUpdate: ARHandVisionUpdate?
    @Published private(set) var latestMediaPipeFrame: MediaPipeHandFrame?
    @Published private(set) var latestTrackingResult: ARHandTrackingResult?
    @Published private(set) var mediaPipeState: MediaPipeDemoState
    @Published var trackingBackend: ARHandTrackingBackend = .vision {
        didSet {
            mediaPipeTracker?.setEnabled(trackingBackend == .mediaPipe)
            if trackingBackend == .mediaPipe, mediaPipeTracker != nil {
                mediaPipeState = .ready
                latestTrackingResult = latestMediaPipeFrame?.trackingResult()
            } else if trackingBackend == .vision {
                latestTrackingResult = latestUpdate?.trackingResult
            }
        }
    }
    private var updatesTask: Task<Void, Never>?

    init(
        configuration: ARHandVisionConfiguration = .init(
            maximumHandCount: 2,
            depthSource: .personSegmentationWithDepth
        ),
        mediaPipeConfiguration: ARHandMediaPipeConfiguration? = nil
    ) {
        self.configuration = configuration
        let resolvedMediaPipeConfiguration = mediaPipeConfiguration ?? .init(
            maximumHandCount: configuration.maximumHandCount,
            depthSource: configuration.depthSource,
            humanStencil: configuration.humanStencil
        )
        self.mediaPipeConfiguration = resolvedMediaPipeConfiguration
        processor = ARHandVisionProvider(configuration: configuration)
        support = .current

        if let modelURL = Self.mediaPipeModelURL() {
            do {
                let tracker = try ARHandMediaPipeProvider(
                    modelPath: modelURL.path,
                    configuration: resolvedMediaPipeConfiguration
                )
                mediaPipeTracker = tracker
                mediaPipeState = .ready
            } catch {
                mediaPipeTracker = nil
                mediaPipeState = .failed(message: error.localizedDescription)
            }
        } else {
            mediaPipeTracker = nil
            mediaPipeState = .unavailable(
                message: "MediaPipe is optional. Download hand_landmarker.task "
                    + "and add it to the app target; see the demo README."
            )
        }

        mediaPipeTracker?.delegate = self

        updatesTask = Task { [weak self, updates = processor.visionUpdates] in
            for await update in updates {
                guard !Task.isCancelled else { return }
                self?.latestUpdate = update
                if self?.trackingBackend == .vision {
                    self?.latestTrackingResult = update.trackingResult
                }
            }
        }
    }

    func sessionStarted() {
        sessionState = .running
    }

    func arConfiguration(
        for backend: ARHandTrackingBackend
    ) -> ARHandVisionConfiguration {
        switch backend {
        case .vision:
            configuration
        case .mediaPipe:
            mediaPipeConfiguration.visionConfiguration
        }
    }

    func sessionInterrupted() {
        sessionState = .interrupted
    }

    func sessionResumed() {
        sessionState = .running
    }

    func sessionFailed(message: String) {
        sessionState = .failed(message: message)
    }

    func sessionUnsupported(message: String) {
        sessionState = .unsupported(message: message)
    }

    private static func mediaPipeModelURL() -> URL? {
        Bundle.main.url(
            forResource: "hand_landmarker",
            withExtension: "task",
            subdirectory: "Models"
        ) ?? Bundle.main.url(
            forResource: "hand_landmarker",
            withExtension: "task"
        )
    }

    deinit {
        updatesTask?.cancel()
        processor.finish()
        mediaPipeTracker?.finish()
    }
}

extension DemoModel: ARHandMediaPipeProviderDelegate {
    nonisolated func mediaPipeProvider(
        _ provider: ARHandMediaPipeProvider,
        didProduce frame: MediaPipeHandFrame
    ) {
        Task { @MainActor [weak self] in
            guard self?.trackingBackend == .mediaPipe else { return }
            self?.latestMediaPipeFrame = frame
            self?.latestTrackingResult = frame.trackingResult()
            self?.mediaPipeState = .tracking
        }
    }

    nonisolated func mediaPipeProvider(
        _ provider: ARHandMediaPipeProvider,
        didFailWith message: String
    ) {
        Task { @MainActor [weak self] in
            guard self?.trackingBackend == .mediaPipe else { return }
            self?.mediaPipeState = .failed(message: message)
        }
    }
}

enum MediaPipeDemoState: Equatable {
    case ready
    case tracking
    case unavailable(message: String)
    case failed(message: String)

    var title: String {
        switch self {
        case .ready:
            "Ready"
        case .tracking:
            "Tracking"
        case .unavailable:
            "Unavailable"
        case .failed:
            "Failed"
        }
    }

    var message: String? {
        switch self {
        case .unavailable(let message), .failed(let message):
            message
        case .ready, .tracking:
            nil
        }
    }
}

enum DemoSessionState: Equatable {
    case preparing
    case running
    case interrupted
    case unsupported(message: String)
    case failed(message: String)

    var title: String {
        switch self {
        case .preparing:
            "Preparing"
        case .running:
            "Running"
        case .interrupted:
            "Interrupted"
        case .unsupported:
            "Unsupported"
        case .failed:
            "Failed"
        }
    }

    var message: String? {
        switch self {
        case .unsupported(let message), .failed(let message):
            message
        case .preparing, .running, .interrupted:
            nil
        }
    }
}

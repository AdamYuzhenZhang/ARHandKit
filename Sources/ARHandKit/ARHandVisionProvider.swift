import ARKit
import CoreVideo
import Foundation
import ImageIO

/// Processes host-owned ARKit frames and publishes renderer-independent hand
/// tracking updates.
///
/// Only one Vision request runs at a time. Frames submitted while that request
/// is running are intentionally dropped to prevent latency from accumulating.
public final class ARHandVisionProvider: ARHandTrackingProvider, Sendable {
    /// A single-consumer stream containing the newest stage results.
    public let visionUpdates: AsyncStream<ARHandVisionUpdate>

    /// The same native results converted to the universal provider format.
    public let trackingUpdates: AsyncStream<ARHandTrackingResult>
    public let mode: ARHandTrackingMode = .visionHumanStencil

    private let state: ARHandVisionProviderState
    private let configuration: ARHandVisionConfiguration

    public init(configuration: ARHandVisionConfiguration = .init()) {
        self.configuration = configuration

        let stream = AsyncStream<ARHandVisionUpdate>.makeStream(
            bufferingPolicy: .bufferingNewest(1)
        )
        let trackingStream = AsyncStream<ARHandTrackingResult>.makeStream(
            bufferingPolicy: .bufferingNewest(1)
        )
        visionUpdates = stream.stream
        trackingUpdates = trackingStream.stream
        state = ARHandVisionProviderState(
            configuration: configuration,
            continuation: stream.continuation,
            trackingContinuation: trackingStream.continuation
        )
    }

    /// Submits an AR frame for asynchronous Vision processing.
    ///
    /// The method copies frame metadata and the selected depth data
    /// immediately. The host may continue rendering and does not need to
    /// retain the `ARFrame`.
    public func submit(
        _ frame: ARFrame,
        orientation: CGImagePropertyOrientation
    ) {
        let input = ARHandFrameInput(
            frame: frame,
            orientation: orientation,
            depthSource: configuration.depthSource
        )

        Task {
            await state.submit(input)
        }
    }

    /// Finishes the update stream. Call this when the owning session is done.
    public func finish() {
        Task {
            await state.finish()
        }
    }
}

private actor ARHandVisionProviderState {
    private let detector: VisionHandPoseDetector
    private let continuation: AsyncStream<ARHandVisionUpdate>.Continuation
    private let trackingContinuation:
        AsyncStream<ARHandTrackingResult>.Continuation
    private let humanStencilConfiguration: ARHandHumanStencilConfiguration

    private var isProcessing = false
    private var droppedFrameCount = 0
    private var isFinished = false

    init(
        configuration: ARHandVisionConfiguration,
        continuation: AsyncStream<ARHandVisionUpdate>.Continuation,
        trackingContinuation: AsyncStream<ARHandTrackingResult>.Continuation
    ) {
        detector = VisionHandPoseDetector(
            maximumHandCount: configuration.maximumHandCount
        )
        humanStencilConfiguration = configuration.humanStencil
        self.continuation = continuation
        self.trackingContinuation = trackingContinuation
    }

    func submit(_ input: ARHandFrameInput) {
        guard !isFinished else { return }

        guard !isProcessing else {
            droppedFrameCount += 1
            return
        }

        isProcessing = true

        Task {
            let result = await detector.detect(
                in: input.capturedImage,
                orientation: input.orientation
            )
            complete(input: input, result: result)
        }
    }

    func finish() {
        guard !isFinished else { return }
        isFinished = true
        continuation.finish()
        trackingContinuation.finish()
    }

    private func complete(
        input: ARHandFrameInput,
        result: VisionHandPoseResult
    ) {
        let detectionState: ARHandDetectionState

        if let errorMessage = result.errorMessage {
            detectionState = .failed(message: errorMessage)
        } else if result.hands.isEmpty {
            detectionState = .noHandDetected
        } else {
            detectionState = .detected(handCount: result.hands.count)
        }

        let projectedHands: [ARHandPose3D]
        if let depthFrame = input.depthFrame,
           depthFrame.isReadyForPersonDepthSampling {
            projectedHands = ARHandHumanStencilProjector.project(
                hands: result.hands,
                frame: input.metadata,
                depthFrame: depthFrame,
                configuration: humanStencilConfiguration
            )
        } else {
            projectedHands = []
        }
        let update = ARHandVisionUpdate(
            frame: input.metadata,
            depthFrame: input.depthFrame,
            detectionState: detectionState,
            hands: result.hands,
            projectedHands: projectedHands,
            visionProcessingDuration: result.processingDuration,
            droppedFrameCount: droppedFrameCount
        )

        droppedFrameCount = 0
        isProcessing = false
        continuation.yield(update)
        trackingContinuation.yield(update.trackingResult)
    }
}

/// `CVPixelBuffer` is reference counted and the captured image is immutable
/// while ARHandKit reads it. This wrapper makes that ownership decision
/// explicit at the concurrency boundary.
private final class ARHandFrameInput: @unchecked Sendable {
    let capturedImage: CVPixelBuffer
    let orientation: CGImagePropertyOrientation
    let snapshot: ARHandFrameSnapshot

    var depthFrame: ARHandDepthFrame? { snapshot.depthFrame }
    var metadata: ARHandFrameMetadata { snapshot.metadata }

    init(
        frame: ARFrame,
        orientation: CGImagePropertyOrientation,
        depthSource: ARHandDepthSource
    ) {
        capturedImage = frame.capturedImage
        self.orientation = orientation
        snapshot = ARHandFrameSnapshot(
            frame: frame,
            orientation: orientation,
            depthSource: depthSource
        )
    }
}

import ARHandKit
import ARKit
import CoreImage
import CoreVideo
import Foundation
import ImageIO
@preconcurrency import MediaPipeTasksVision
import UIKit
import simd

extension ARHandTrackingBackend {
    var title: String {
        switch self {
        case .vision:
            "Vision + ARKit"
        case .mediaPipe:
            "MediaPipe"
        }
    }
}

/// SDK-independent values copied out of MediaPipe's Objective-C result.
struct MediaPipeHandFrame: Sendable {
    let timestampInMilliseconds: Int
    let imageSize: ARHandPixelSize
    let imageOrientation: CGImagePropertyOrientation
    let inferenceDuration: TimeInterval
    let hands: [MediaPipeHandObservation]
    let synchronization: MediaPipeFrameSynchronization
    /// Samples correspond by hand and then by MediaPipe's landmark index.
    let humanStencilSamples: [[ARHandHumanStencilSample?]]
    let alignedHands: [MediaPipeAlignedHand?]

    /// Converts the MediaPipe-specific diagnostics into ARHandKit's universal
    /// hand format. Raw values remain available to this demo for overlays.
    func trackingResult() -> ARHandTrackingResult {
        let universalHands = hands.enumerated().map { handIndex, hand in
            let alignedHand = alignedHands.indices.contains(handIndex)
                ? alignedHands[handIndex]
                : nil
            let samples = humanStencilSamples.indices.contains(handIndex)
                ? humanStencilSamples[handIndex]
                : []
            var joints: [ARHandJointName: ARHandJoint] = [:]
            joints.reserveCapacity(MediaPipeLandmarkTopology.jointNames.count)

            for (index, name) in MediaPipeLandmarkTopology.jointNames.enumerated() {
                let image = hand.imageLandmarks.indices.contains(index)
                    ? hand.imageLandmarks[index]
                    : nil
                let local = hand.worldLandmarks.indices.contains(index)
                    ? hand.worldLandmarks[index]
                    : nil
                guard image != nil || local != nil else { continue }

                let spatial = alignedHand?.joints[name]
                let sample = samples.indices.contains(index)
                    ? samples[index]
                    : nil
                joints[name] = ARHandJoint(
                    name: name,
                    imagePosition: image.map {
                        SIMD2($0.position.x, $0.position.y)
                    },
                    cameraPosition: spatial?.cameraPosition,
                    worldPosition: spatial?.worldPosition,
                    localModelPosition: local?.position,
                    visibility: image?.visibility ?? local?.visibility,
                    presence: image?.presence ?? local?.presence,
                    depth: sample.map {
                        ARHandJointDepth(
                            depthInMeters: $0.depthInMeters,
                            confidence: $0.depthConfidence,
                            reliability: $0.reliability,
                            sampleCount: $0.depthSampleCount,
                            spreadInMeters: $0.depthSpreadInMeters
                        )
                    },
                    positionSource: spatial == nil
                        ? nil
                        : .mediaPipeReprojection
                )
            }

            return ARHand(
                chirality: ARHandChirality(mediaPipeLabel: hand.handedness),
                chiralityConfidence: hand.handednessConfidence,
                joints: joints
            )
        }
        let source = synchronization.sourceFrame
        return ARHandTrackingResult(
            mode: .mediaPipeReprojection,
            frame: source.metadata,
            depthFrame: source.depthFrame,
            detectionState: universalHands.isEmpty
                ? .noHandDetected
                : .detected(handCount: universalHands.count),
            hands: universalHands,
            processingDuration: inferenceDuration,
            droppedFrameCount: synchronization.delayedFrameCount
        )
    }
}

private extension ARHandChirality {
    init(mediaPipeLabel: String) {
        switch mediaPipeLabel.lowercased() {
        case "left":
            self = .left
        case "right":
            self = .right
        default:
            self = .unknown
        }
    }
}

struct MediaPipeFrameSynchronization: Sendable {
    let sourceFrameSequence: Int
    let deliveryFrameSequence: Int
    let delayedFrameCount: Int
    let delayedTime: TimeInterval
    let matchedExactTimestamp: Bool
    let sourceFrame: ARHandFrameSnapshot
}

struct MediaPipeHandObservation: Sendable {
    let handedness: String
    let handednessConfidence: Float
    let imageLandmarks: [MediaPipeImageLandmark]
    let worldLandmarks: [MediaPipeWorldLandmark]
}

struct MediaPipeImageLandmark: Sendable {
    /// MediaPipe coordinates: normalized x/y with an upper-left image origin,
    /// plus model-predicted relative depth.
    let position: SIMD3<Float>
    let visibility: Float?
    let presence: Float?
}

struct MediaPipeWorldLandmark: Sendable {
    /// Model-predicted meters relative to the hand's geometric center. These
    /// are not ARKit or ARHandKit world coordinates.
    let position: SIMD3<Float>
    let visibility: Float?
    let presence: Float?
}

/// MediaPipe's complete hand-local geometry placed into the matched AR frame.
struct MediaPipeAlignedHand: Sendable {
    let handedness: String
    let fit: ARHandReprojectionAlignmentResult
    let cameraFromLocalTransform: simd_float4x4
    let worldFromLocalTransform: simd_float4x4
    let joints: [ARHandJointName: MediaPipeAlignedJoint]
}

struct MediaPipeAlignedJoint: Sendable {
    let name: ARHandJointName
    let landmarkIndex: Int
    let localPosition: SIMD3<Float>
    let cameraPosition: SIMD3<Float>
    let worldPosition: SIMD3<Float>
    let stencilSample: ARHandHumanStencilSample?

    func depthAgreement(
        toleranceInMeters: Float = MediaPipeDepthAgreement.defaultTolerance
    ) -> MediaPipeDepthAgreement? {
        guard let stencilSample else { return nil }
        let predictedDepth = -cameraPosition.z
        guard predictedDepth.isFinite, predictedDepth > 0 else { return nil }
        return MediaPipeDepthAgreement(
            predictedDepthInMeters: predictedDepth,
            measuredDepthInMeters: stencilSample.depthInMeters,
            toleranceInMeters: toleranceInMeters
        )
    }
}

enum MediaPipeDepthRelation: Sendable, Equatable {
    case similar
    case deeper
    case closer
}

struct MediaPipeDepthAgreement: Sendable {
    static let defaultTolerance: Float = 0.015

    let predictedDepthInMeters: Float
    let measuredDepthInMeters: Float
    /// Positive means the fitted joint is deeper than the stencil surface.
    let signedDifferenceInMeters: Float
    let relation: MediaPipeDepthRelation

    init(
        predictedDepthInMeters: Float,
        measuredDepthInMeters: Float,
        toleranceInMeters: Float
    ) {
        self.predictedDepthInMeters = predictedDepthInMeters
        self.measuredDepthInMeters = measuredDepthInMeters
        signedDifferenceInMeters = predictedDepthInMeters
            - measuredDepthInMeters

        if abs(signedDifferenceInMeters) <= toleranceInMeters {
            relation = .similar
        } else if signedDifferenceInMeters > 0 {
            relation = .deeper
        } else {
            relation = .closer
        }
    }
}

protocol ARHandMediaPipeProviderDelegate: AnyObject {
    func mediaPipeProvider(
        _ provider: ARHandMediaPipeProvider,
        didProduce frame: MediaPipeHandFrame
    )

    func mediaPipeProvider(
        _ provider: ARHandMediaPipeProvider,
        didFailWith message: String
    )
}

/// Reference provider around MediaPipe's pretrained Hand Landmarker.
///
/// It preserves MediaPipe's image and hand-local landmarks, then associates
/// them with depth samples from the exact AR frame used as model input. The
/// provider emits ARHandKit's universal result while the demo-only delegate
/// retains detailed frames for visualization. It lives in the app target so
/// the core Swift Package does not acquire a CocoaPods dependency.
final class ARHandMediaPipeProvider:
    NSObject, ARHandTrackingProvider, @unchecked Sendable
{
    weak var delegate: ARHandMediaPipeProviderDelegate?
    let trackingUpdates: AsyncStream<ARHandTrackingResult>

    let mode: ARHandTrackingMode = .mediaPipeReprojection

    private struct PendingFrame {
        let timestampInMilliseconds: Int
        let imageSize: ARHandPixelSize
        let imageOrientation: CGImagePropertyOrientation
        let submissionUptimeNanoseconds: UInt64
        let source: CachedSourceFrame
    }

    private struct CachedSourceFrame {
        let timestampInMilliseconds: Int
        let sequence: Int
        let snapshot: ARHandFrameSnapshot
    }

    private struct CompletedFrame {
        let pending: PendingFrame
        let deliveryFrameSequence: Int
        let delayedTime: TimeInterval
        let matchedExactTimestamp: Bool
    }

    // MediaPipe needs its live-stream delegate while the task is created.
    // An implicitly unwrapped property lets NSObject finish initialization
    // before `self` is installed as that delegate.
    private var handLandmarker: HandLandmarker!
    private let imageConverter = BGRAPixelBufferConverter()
    private let depthSource: ARHandDepthSource
    private let humanStencilConfiguration: ARHandHumanStencilConfiguration
    private let trackingContinuation:
        AsyncStream<ARHandTrackingResult>.Continuation
    private let stateLock = NSLock()
    private var isEnabled = false
    private var isInFlight = false
    private var pendingFrame: PendingFrame?
    private var latestFrameSequence = 0
    private var latestFrameTimestamp: TimeInterval = 0
    private var cachedSourceFrames: [Int: CachedSourceFrame] = [:]
    private var cachedTimestampOrder: [Int] = []
    private let sourceFrameCacheCapacity: Int

    init(
        modelPath: String,
        configuration: ARHandMediaPipeConfiguration = .init()
    ) throws {
        let stream = AsyncStream<ARHandTrackingResult>.makeStream(
            bufferingPolicy: .bufferingNewest(1)
        )
        trackingUpdates = stream.stream
        trackingContinuation = stream.continuation
        depthSource = configuration.depthSource
        humanStencilConfiguration = configuration.humanStencil
        sourceFrameCacheCapacity = configuration.sourceFrameCacheCapacity

        let options = HandLandmarkerOptions()
        options.baseOptions.modelAssetPath = modelPath
        options.runningMode = .liveStream
        options.numHands = configuration.maximumHandCount
        options.minHandDetectionConfidence =
            configuration.minimumDetectionConfidence
        options.minHandPresenceConfidence =
            configuration.minimumPresenceConfidence
        options.minTrackingConfidence =
            configuration.minimumTrackingConfidence

        super.init()
        options.handLandmarkerLiveStreamDelegate = self
        handLandmarker = try HandLandmarker(options: options)
    }

    func setEnabled(_ enabled: Bool) {
        stateLock.withLock {
            isEnabled = enabled
        }
    }

    func submit(
        _ frame: ARFrame,
        orientation: CGImagePropertyOrientation
    ) {
        let timestampInMilliseconds = Int((frame.timestamp * 1_000).rounded())
        let sourceSequence = stateLock.withLock {
            latestFrameSequence += 1
            latestFrameTimestamp = frame.timestamp
            guard isEnabled, !isInFlight else { return nil as Int? }
            isInFlight = true
            return latestFrameSequence
        }
        guard let sourceSequence else { return }

        let snapshot = ARHandFrameSnapshot(
            frame: frame,
            orientation: orientation,
            depthSource: depthSource
        )
        let source = CachedSourceFrame(
            timestampInMilliseconds: timestampInMilliseconds,
            sequence: sourceSequence,
            snapshot: snapshot
        )
        let pending = PendingFrame(
            timestampInMilliseconds: timestampInMilliseconds,
            imageSize: snapshot.metadata.cameraImageSize,
            imageOrientation: orientation,
            submissionUptimeNanoseconds: DispatchTime.now().uptimeNanoseconds,
            source: source
        )

        stateLock.withLock {
            pendingFrame = pending
            cache(source)
        }

        do {
            guard let bgraBuffer = imageConverter.makeBGRA(
                from: frame.capturedImage
            ) else {
                throw MediaPipeHandProviderError.imageConversionFailed
            }

            let image = try MPImage(
                pixelBuffer: bgraBuffer,
                orientation: orientation.uiImageOrientation
            )
            try handLandmarker.detectAsync(
                image: image,
                timestampInMilliseconds: timestampInMilliseconds
            )
        } catch {
            clearPendingFrame()
            delegate?.mediaPipeProvider(
                self,
                didFailWith: error.localizedDescription
            )
        }
    }

    func finish() {
        setEnabled(false)
        trackingContinuation.finish()
    }

    private func clearPendingFrame() {
        stateLock.withLock {
            pendingFrame = nil
            isInFlight = false
        }
    }

    private func takeCompletedFrame(
        callbackTimestampInMilliseconds: Int
    ) -> CompletedFrame? {
        stateLock.withLock {
            guard let pending = pendingFrame else { return nil }
            pendingFrame = nil
            isInFlight = false

            let exactSource = cachedSourceFrames[
                callbackTimestampInMilliseconds
            ]
            let matchedExactTimestamp = exactSource != nil
            let source = exactSource ?? pending.source
            let resolvedPending = PendingFrame(
                timestampInMilliseconds: pending.timestampInMilliseconds,
                imageSize: pending.imageSize,
                imageOrientation: pending.imageOrientation,
                submissionUptimeNanoseconds:
                    pending.submissionUptimeNanoseconds,
                source: source
            )

            return CompletedFrame(
                pending: resolvedPending,
                deliveryFrameSequence: latestFrameSequence,
                delayedTime: max(
                    latestFrameTimestamp - source.snapshot.metadata.timestamp,
                    0
                ),
                matchedExactTimestamp: matchedExactTimestamp
            )
        }
    }

    private func cache(_ source: CachedSourceFrame) {
        cachedSourceFrames[source.timestampInMilliseconds] = source
        cachedTimestampOrder.removeAll {
            $0 == source.timestampInMilliseconds
        }
        cachedTimestampOrder.append(source.timestampInMilliseconds)

        while cachedTimestampOrder.count > sourceFrameCacheCapacity {
            let expiredTimestamp = cachedTimestampOrder.removeFirst()
            cachedSourceFrames.removeValue(forKey: expiredTimestamp)
        }
    }
}

extension ARHandMediaPipeProvider: HandLandmarkerLiveStreamDelegate {
    func handLandmarker(
        _ handLandmarker: HandLandmarker,
        didFinishDetection result: HandLandmarkerResult?,
        timestampInMilliseconds: Int,
        error: Error?
    ) {
        guard let completed = takeCompletedFrame(
            callbackTimestampInMilliseconds: timestampInMilliseconds
        ) else {
            return
        }
        let pending = completed.pending

        if let error {
            trackingContinuation.yield(
                ARHandTrackingResult(
                    mode: mode,
                    frame: pending.source.snapshot.metadata,
                    depthFrame: pending.source.snapshot.depthFrame,
                    detectionState: .failed(
                        message: error.localizedDescription
                    ),
                    hands: [],
                    processingDuration: 0,
                    droppedFrameCount: completed.deliveryFrameSequence
                        - pending.source.sequence
                )
            )
            delegate?.mediaPipeProvider(
                self,
                didFailWith: error.localizedDescription
            )
            return
        }

        let elapsedNanoseconds = DispatchTime.now().uptimeNanoseconds
            - pending.submissionUptimeNanoseconds
        let hands = result.map(Self.copyHands) ?? []
        let humanStencilSamples = Self.sampleHumanStencil(
            for: hands,
            in: pending.source.snapshot,
            configuration: humanStencilConfiguration
        )
        let initialAlignments = Self.makeDepthSimilaritySeeds(
            hands,
            stencilSamples: humanStencilSamples
        )
        let alignedHands = Self.alignHandsWithReprojection(
            hands,
            stencilSamples: humanStencilSamples,
            snapshot: pending.source.snapshot,
            initialAlignments: initialAlignments
        )
        let frame = MediaPipeHandFrame(
            timestampInMilliseconds: timestampInMilliseconds,
            imageSize: pending.imageSize,
            imageOrientation: pending.imageOrientation,
            inferenceDuration: TimeInterval(elapsedNanoseconds) / 1_000_000_000,
            hands: hands,
            synchronization: MediaPipeFrameSynchronization(
                sourceFrameSequence: pending.source.sequence,
                deliveryFrameSequence: completed.deliveryFrameSequence,
                delayedFrameCount: max(
                    completed.deliveryFrameSequence - pending.source.sequence,
                    0
                ),
                delayedTime: completed.delayedTime,
                matchedExactTimestamp: completed.matchedExactTimestamp,
                sourceFrame: pending.source.snapshot
            ),
            humanStencilSamples: humanStencilSamples,
            alignedHands: alignedHands
        )
        trackingContinuation.yield(frame.trackingResult())
        delegate?.mediaPipeProvider(self, didProduce: frame)
    }

    private nonisolated static func copyHands(
        from result: HandLandmarkerResult
    ) -> [MediaPipeHandObservation] {
        let count = min(result.landmarks.count, result.worldLandmarks.count)

        return (0..<count).map { index in
            let category = result.handedness.indices.contains(index)
                ? result.handedness[index].first
                : nil

            return MediaPipeHandObservation(
                handedness: category?.categoryName ?? "Unknown",
                handednessConfidence: category?.score ?? 0,
                imageLandmarks: result.landmarks[index].map {
                    MediaPipeImageLandmark(
                        position: SIMD3($0.x, $0.y, $0.z),
                        visibility: $0.visibility?.floatValue,
                        presence: $0.presence?.floatValue
                    )
                },
                worldLandmarks: result.worldLandmarks[index].map {
                    MediaPipeWorldLandmark(
                        position: SIMD3($0.x, $0.y, $0.z),
                        visibility: $0.visibility?.floatValue,
                        presence: $0.presence?.floatValue
                    )
                }
            )
        }
    }

    private nonisolated static func sampleHumanStencil(
        for hands: [MediaPipeHandObservation],
        in snapshot: ARHandFrameSnapshot,
        configuration: ARHandHumanStencilConfiguration
    ) -> [[ARHandHumanStencilSample?]] {
        hands.map { hand in
            hand.imageLandmarks.map { landmark in
                // MediaPipe's result is in the native camera image convention.
                // Display orientation is applied only by the SwiftUI overlay.
                ARHandHumanStencilDepthSampler.sample(
                    at: SIMD2(landmark.position.x, landmark.position.y),
                    in: snapshot,
                    configuration: configuration
                )
            }
        }
    }

    /// Creates a robust metric seed for reprojection. The direct depth fit is
    /// deliberately not exposed as a tracking result because scene depth
    /// measures skin surfaces rather than anatomical joint centers.
    private nonisolated static func makeDepthSimilaritySeeds(
        _ hands: [MediaPipeHandObservation],
        stencilSamples: [[ARHandHumanStencilSample?]]
    ) -> [ARHandSimilarityAlignmentResult?] {
        hands.enumerated().map { handIndex, hand in
            guard stencilSamples.indices.contains(handIndex) else { return nil }
            let samples = stencilSamples[handIndex]
            let count = min(
                hand.worldLandmarks.count,
                MediaPipeLandmarkTopology.jointNames.count
            )
            var correspondences: [ARHandPointCorrespondence] = []
            correspondences.reserveCapacity(count)

            for index in 0..<count {
                guard samples.indices.contains(index),
                      let sample = samples[index] else {
                    continue
                }
                let landmark = hand.worldLandmarks[index]
                let name = MediaPipeLandmarkTopology.jointNames[index]
                correspondences.append(
                    ARHandPointCorrespondence(
                        sourcePosition: landmark.position,
                        targetPosition: sample.cameraPosition,
                        weight: MediaPipeLandmarkTopology.depthAlignmentWeight(
                            for: name,
                            landmark: landmark,
                            sample: sample
                        )
                    )
                )
            }

            return ARHandSimilarityAligner.align(correspondences)
        }
    }

    private nonisolated static func alignHandsWithReprojection(
        _ hands: [MediaPipeHandObservation],
        stencilSamples: [[ARHandHumanStencilSample?]],
        snapshot: ARHandFrameSnapshot,
        initialAlignments: [ARHandSimilarityAlignmentResult?]
    ) -> [MediaPipeAlignedHand?] {
        hands.enumerated().map { handIndex, hand in
            guard stencilSamples.indices.contains(handIndex),
                  initialAlignments.indices.contains(handIndex),
                  let initialAlignment = initialAlignments[handIndex] else {
                return nil
            }
            let samples = stencilSamples[handIndex]
            let count = min(
                hand.imageLandmarks.count,
                hand.worldLandmarks.count,
                MediaPipeLandmarkTopology.jointNames.count
            )
            var correspondences: [ARHandReprojectionCorrespondence] = []
            correspondences.reserveCapacity(count)

            for index in 0..<count {
                let image = hand.imageLandmarks[index]
                let world = hand.worldLandmarks[index]
                let name = MediaPipeLandmarkTopology.jointNames[index]
                let imageSize = snapshot.metadata.cameraImageSize
                let cameraImagePoint = SIMD2(
                    image.position.x * Float(max(imageSize.width - 1, 0)),
                    image.position.y * Float(max(imageSize.height - 1, 0))
                )
                let sample = samples.indices.contains(index)
                    ? samples[index]
                    : nil
                correspondences.append(
                    ARHandReprojectionCorrespondence(
                        sourcePosition: world.position,
                        cameraImagePoint: cameraImagePoint,
                        imageWeight: MediaPipeLandmarkTopology
                            .reprojectionWeight(
                                for: name,
                                landmark: world
                            ),
                        measuredDepthInMeters: sample?.depthInMeters,
                        depthWeight: sample.map {
                            MediaPipeLandmarkTopology.depthAlignmentWeight(
                                for: name,
                                landmark: world,
                                sample: $0
                            )
                        } ?? 0
                    )
                )
            }

            guard let alignment = ARHandReprojectionAligner.align(
                correspondences,
                intrinsics: snapshot.metadata.cameraIntrinsics,
                initialCameraFromSource: initialAlignment.transform
            ) else {
                return nil
            }
            return makeAlignedHand(
                hand,
                fit: alignment,
                samples: samples,
                snapshot: snapshot
            )
        }
    }

    private nonisolated static func makeAlignedHand(
        _ hand: MediaPipeHandObservation,
        fit: ARHandReprojectionAlignmentResult,
        samples: [ARHandHumanStencilSample?],
        snapshot: ARHandFrameSnapshot
    ) -> MediaPipeAlignedHand {
        let transform = fit.transform
        let cameraFromLocal = transform.matrix
        let worldFromLocal = snapshot.metadata.cameraTransform * cameraFromLocal
        let count = min(
            hand.worldLandmarks.count,
            MediaPipeLandmarkTopology.jointNames.count
        )
        var joints: [ARHandJointName: MediaPipeAlignedJoint] = [:]
        joints.reserveCapacity(count)

        for index in 0..<count {
            let name = MediaPipeLandmarkTopology.jointNames[index]
            let local = hand.worldLandmarks[index].position
            let camera = transform.transformPoint(local)
            let world4 = snapshot.metadata.cameraTransform * SIMD4(camera, 1)
            joints[name] = MediaPipeAlignedJoint(
                name: name,
                landmarkIndex: index,
                localPosition: local,
                cameraPosition: camera,
                worldPosition: SIMD3(world4.x, world4.y, world4.z),
                stencilSample: samples.indices.contains(index)
                    ? samples[index]
                    : nil
            )
        }

        return MediaPipeAlignedHand(
            handedness: hand.handedness,
            fit: fit,
            cameraFromLocalTransform: cameraFromLocal,
            worldFromLocalTransform: worldFromLocal,
            joints: joints
        )
    }
}

private enum MediaPipeLandmarkTopology {
    /// MediaPipe and Vision use the same semantic 21-joint ordering.
    nonisolated static let jointNames: [ARHandJointName] = [
        .wrist,
        .thumbCMC, .thumbMP, .thumbIP, .thumbTip,
        .indexMCP, .indexPIP, .indexDIP, .indexTip,
        .middleMCP, .middlePIP, .middleDIP, .middleTip,
        .ringMCP, .ringPIP, .ringDIP, .ringTip,
        .littleMCP, .littlePIP, .littleDIP, .littleTip,
    ]

    nonisolated static func depthAlignmentWeight(
        for name: ARHandJointName,
        landmark: MediaPipeWorldLandmark,
        sample: ARHandHumanStencilSample
    ) -> Float {
        topologyWeight(for: name)
            * modelWeight(for: landmark)
            * max(sample.reliability, 0.1)
            * depthSpreadWeight(for: sample)
    }

    nonisolated static func reprojectionWeight(
        for name: ARHandJointName,
        landmark: MediaPipeWorldLandmark
    ) -> Float {
        // Image landmarks and local geometry come from the same model, so
        // fingertips remain useful even when their LiDAR depth is weak.
        let geometryWeight = 0.7 + (0.3 * topologyWeight(for: name))
        return geometryWeight * modelWeight(for: landmark)
    }

    private nonisolated static func topologyWeight(
        for name: ARHandJointName
    ) -> Float {
        switch name {
        case .wrist, .indexMCP, .middleMCP, .ringMCP, .littleMCP:
            1
        case .thumbCMC, .thumbMP,
             .indexPIP, .middlePIP, .ringPIP, .littlePIP:
            0.85
        case .thumbIP,
             .indexDIP, .middleDIP, .ringDIP, .littleDIP:
            0.7
        case .thumbTip, .indexTip, .middleTip, .ringTip, .littleTip:
            0.55
        }
    }

    private nonisolated static func modelWeight(
        for landmark: MediaPipeWorldLandmark
    ) -> Float {
        let modelEvidence = [landmark.visibility, landmark.presence]
            .compactMap { $0 }
            .map { min(max($0, 0.1), 1) }
        return modelEvidence.isEmpty
            ? 1
            : modelEvidence.reduce(0, +) / Float(modelEvidence.count)
    }

    private nonisolated static func depthSpreadWeight(
        for sample: ARHandHumanStencilSample
    ) -> Float {
        let spreadRatio = sample.depthSpreadInMeters / 0.015
        return max(1 / (1 + (spreadRatio * spreadRatio)), 0.15)
    }
}

private enum MediaPipeHandProviderError: LocalizedError {
    case imageConversionFailed

    var errorDescription: String? {
        "Could not convert the ARKit camera frame to MediaPipe's BGRA input."
    }
}

/// ARKit normally supplies bi-planar YCbCr camera buffers, while MediaPipe's
/// iOS live-stream API currently requires 32-bit BGRA pixel buffers.
private final class BGRAPixelBufferConverter: @unchecked Sendable {
    private let context = CIContext(options: [.cacheIntermediates: false])
    private let colorSpace = CGColorSpaceCreateDeviceRGB()
    private var pool: CVPixelBufferPool?
    private var poolSize = ARHandPixelSize(width: 0, height: 0)

    func makeBGRA(from source: CVPixelBuffer) -> CVPixelBuffer? {
        if CVPixelBufferGetPixelFormatType(source)
            == kCVPixelFormatType_32BGRA {
            return source
        }

        let size = ARHandPixelSize(
            width: CVPixelBufferGetWidth(source),
            height: CVPixelBufferGetHeight(source)
        )
        guard preparePool(for: size), let pool else { return nil }

        var destination: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBuffer(
            kCFAllocatorDefault,
            pool,
            &destination
        ) == kCVReturnSuccess, let destination else {
            return nil
        }

        context.render(
            CIImage(cvPixelBuffer: source),
            to: destination,
            bounds: CGRect(
                x: 0,
                y: 0,
                width: CGFloat(size.width),
                height: CGFloat(size.height)
            ),
            colorSpace: colorSpace
        )
        return destination
    }

    private func preparePool(for size: ARHandPixelSize) -> Bool {
        if pool != nil, poolSize == size {
            return true
        }

        let attributes: [CFString: Any] = [
            kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey: size.width,
            kCVPixelBufferHeightKey: size.height,
            kCVPixelBufferIOSurfacePropertiesKey: [:],
        ]
        var newPool: CVPixelBufferPool?
        let result = CVPixelBufferPoolCreate(
            kCFAllocatorDefault,
            nil,
            attributes as CFDictionary,
            &newPool
        )
        guard result == kCVReturnSuccess, let newPool else {
            pool = nil
            return false
        }

        pool = newPool
        poolSize = size
        return true
    }
}

private extension CGImagePropertyOrientation {
    var uiImageOrientation: UIImage.Orientation {
        switch self {
        case .up:
            .up
        case .upMirrored:
            .upMirrored
        case .down:
            .down
        case .downMirrored:
            .downMirrored
        case .left:
            .left
        case .leftMirrored:
            .leftMirrored
        case .right:
            .right
        case .rightMirrored:
            .rightMirrored
        }
    }
}

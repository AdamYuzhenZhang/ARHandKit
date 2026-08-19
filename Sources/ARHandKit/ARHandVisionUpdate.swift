import Foundation
import ImageIO
import simd

/// Integer dimensions for a camera or depth pixel buffer.
public struct ARHandPixelSize: Sendable, Equatable {
    public let width: Int
    public let height: Int

    public init(width: Int, height: Int) {
        self.width = width
        self.height = height
    }
}

/// A renderer-independent representation of ARKit camera tracking quality.
public enum ARHandCameraTrackingState: Sendable, Equatable {
    case normal
    case limited(ARHandCameraTrackingLimitation)
    case unavailable
}

/// Why ARKit currently reports limited camera tracking.
public enum ARHandCameraTrackingLimitation: String, Sendable, Equatable {
    case initializing
    case excessiveMotion
    case insufficientFeatures
    case relocalizing
    case unknown
}

/// Metadata describing the depth data associated with an AR frame.
public struct ARHandDepthMetadata: Sendable, Equatable {
    public let source: ARHandDepthSource
    public let depthMapSize: ARHandPixelSize
    public let confidenceMapSize: ARHandPixelSize?
    public let personSegmentationMaskSize: ARHandPixelSize?

    public init(
        source: ARHandDepthSource,
        depthMapSize: ARHandPixelSize,
        confidenceMapSize: ARHandPixelSize?,
        personSegmentationMaskSize: ARHandPixelSize? = nil
    ) {
        self.source = source
        self.depthMapSize = depthMapSize
        self.confidenceMapSize = confidenceMapSize
        self.personSegmentationMaskSize = personSegmentationMaskSize
    }
}

/// Camera and calibration values captured before Vision processing begins.
public struct ARHandFrameMetadata: Sendable {
    public let timestamp: TimeInterval
    public let cameraImageSize: ARHandPixelSize
    public let imageOrientation: CGImagePropertyOrientation
    public let cameraTransform: simd_float4x4
    public let cameraIntrinsics: simd_float3x3
    public let cameraTrackingState: ARHandCameraTrackingState
    public let depth: ARHandDepthMetadata?

    public init(
        timestamp: TimeInterval,
        cameraImageSize: ARHandPixelSize,
        imageOrientation: CGImagePropertyOrientation,
        cameraTransform: simd_float4x4,
        cameraIntrinsics: simd_float3x3,
        cameraTrackingState: ARHandCameraTrackingState,
        depth: ARHandDepthMetadata?
    ) {
        self.timestamp = timestamp
        self.cameraImageSize = cameraImageSize
        self.imageOrientation = imageOrientation
        self.cameraTransform = cameraTransform
        self.cameraIntrinsics = cameraIntrinsics
        self.cameraTrackingState = cameraTrackingState
        self.depth = depth
    }
}

/// The result of running Vision for a submitted AR frame.
public enum ARHandDetectionState: Sendable, Equatable {
    case detected(handCount: Int)
    case noHandDetected
    case failed(message: String)
}

/// One AR frame containing raw inputs and single-frame 3D results.
public struct ARHandVisionUpdate: Sendable {
    public let frame: ARHandFrameMetadata
    /// A package-owned copy of the selected depth and optional confidence maps.
    public let depthFrame: ARHandDepthFrame?
    public let detectionState: ARHandDetectionState
    public let hands: [ARHandPoseObservation]
    /// Source-appropriate person-depth projections for this frame. This is
    /// empty while the selected depth or its required separate mask is absent.
    public let projectedHands: [ARHandPose3D]

    /// Time spent performing the Vision request, in seconds.
    public let visionProcessingDuration: TimeInterval

    /// Frames intentionally skipped while the preceding Vision request ran.
    public let droppedFrameCount: Int

    public init(
        frame: ARHandFrameMetadata,
        depthFrame: ARHandDepthFrame?,
        detectionState: ARHandDetectionState,
        hands: [ARHandPoseObservation],
        projectedHands: [ARHandPose3D],
        visionProcessingDuration: TimeInterval,
        droppedFrameCount: Int
    ) {
        self.frame = frame
        self.depthFrame = depthFrame
        self.detectionState = detectionState
        self.hands = hands
        self.projectedHands = projectedHands
        self.visionProcessingDuration = visionProcessingDuration
        self.droppedFrameCount = droppedFrameCount
    }
}

extension ARHandVisionUpdate {
    /// Converts the native Vision-specific stages into ARHandKit's universal
    /// provider-neutral hand format.
    public var trackingResult: ARHandTrackingResult {
        let universalHands = hands.enumerated().map { index, hand in
            let spatialHand = projectedHands.indices.contains(index)
                ? projectedHands[index]
                : nil
            var universalJoints: [ARHandJointName: ARHandJoint] = [:]
            universalJoints.reserveCapacity(hand.joints.count)

            for (name, imageJoint) in hand.joints {
                let spatialJoint = spatialHand?.joints[name]
                let imagePosition = ARHandProjectionMath.cameraNormalizedPoint(
                    for: imageJoint.normalizedLocation,
                    orientation: frame.imageOrientation
                )
                let depth = spatialJoint.map {
                    ARHandJointDepth(
                        depthInMeters: $0.depthInMeters,
                        confidence: $0.depthConfidence,
                        reliability: $0.reliability,
                        sampleCount: $0.depthSampleCount,
                        spreadInMeters: $0.depthSpreadInMeters
                    )
                }
                universalJoints[name] = ARHandJoint(
                    name: name,
                    imagePosition: imagePosition,
                    cameraPosition: spatialJoint?.cameraPosition,
                    worldPosition: spatialJoint?.worldPosition,
                    detectorConfidence: imageJoint.confidence,
                    depth: depth,
                    positionSource: spatialJoint == nil
                        ? nil
                        : .humanStencilDepth
                )
            }

            return ARHand(
                chirality: hand.chirality,
                joints: universalJoints
            )
        }

        return ARHandTrackingResult(
            mode: .visionHumanStencil,
            frame: frame,
            depthFrame: depthFrame,
            detectionState: detectionState,
            hands: universalHands,
            processingDuration: visionProcessingDuration,
            droppedFrameCount: droppedFrameCount
        )
    }
}

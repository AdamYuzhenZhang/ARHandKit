import ARKit
import Foundation
import ImageIO
import simd

/// The landmark detector that produced a universal tracking result.
public enum ARHandTrackingBackend: String, Sendable, CaseIterable, Identifiable {
    case vision
    case mediaPipe

    public var id: Self { self }
}

/// The detector and spatial-localization strategy used for one result.
public enum ARHandTrackingMode: String, Sendable, CaseIterable {
    /// Apple's Vision landmarks projected independently with the selected
    /// ARKit person-depth source.
    case visionHumanStencil

    /// MediaPipe's coherent hand-local geometry aligned by calibrated 2D
    /// reprojection, with synchronized person depth used to recover metric
    /// scale.
    case mediaPipeReprojection

    public var backend: ARHandTrackingBackend {
        switch self {
        case .visionHumanStencil:
            .vision
        case .mediaPipeReprojection:
            .mediaPipe
        }
    }
}

/// How the camera/world position of a universal joint was obtained.
public enum ARHandJointPositionSource: String, Sendable, Equatable {
    /// A 2D landmark independently unprojected onto the selected person depth.
    case humanStencilDepth

    /// A MediaPipe model joint transformed by calibrated 2D reprojection and
    /// a shared metric scale.
    case mediaPipeReprojection

}

/// Depth evidence associated with a joint's camera-image position.
public struct ARHandJointDepth: Sendable, Equatable {
    public let depthInMeters: Float
    public let confidence: ARHandDepthConfidence?
    /// Diagnostic support estimate in `0...1`, not a calibrated probability.
    public let reliability: Float
    public let sampleCount: Int
    public let spreadInMeters: Float

    public init(
        depthInMeters: Float,
        confidence: ARHandDepthConfidence?,
        reliability: Float,
        sampleCount: Int,
        spreadInMeters: Float
    ) {
        self.depthInMeters = depthInMeters
        self.confidence = confidence
        self.reliability = min(max(reliability, 0), 1)
        self.sampleCount = max(sampleCount, 0)
        self.spreadInMeters = max(spreadInMeters, 0)
    }
}

/// One provider-neutral hand landmark.
///
/// `imagePosition` uses the native AR camera image with an upper-left origin
/// and normalized `0...1` coordinates. Camera space follows ARKit: +X right,
/// +Y up, and visible points along -Z. World space is the current AR session's
/// coordinate system. Spatial fields remain `nil` when localization failed;
/// the 2D detection is still retained.
public struct ARHandJoint: Sendable, Equatable {
    public let name: ARHandJointName
    public let imagePosition: SIMD2<Float>?
    public let cameraPosition: SIMD3<Float>?
    public let worldPosition: SIMD3<Float>?

    /// Provider-owned hand-local geometry, when available. MediaPipe reports
    /// this in meters around the hand's geometric center; it is not AR space.
    public let localModelPosition: SIMD3<Float>?

    /// Per-landmark detector confidence when the provider exposes one.
    public let detectorConfidence: Float?
    public let visibility: Float?
    public let presence: Float?
    public let depth: ARHandJointDepth?
    public let positionSource: ARHandJointPositionSource?

    public init(
        name: ARHandJointName,
        imagePosition: SIMD2<Float>? = nil,
        cameraPosition: SIMD3<Float>? = nil,
        worldPosition: SIMD3<Float>? = nil,
        localModelPosition: SIMD3<Float>? = nil,
        detectorConfidence: Float? = nil,
        visibility: Float? = nil,
        presence: Float? = nil,
        depth: ARHandJointDepth? = nil,
        positionSource: ARHandJointPositionSource? = nil
    ) {
        self.name = name
        self.imagePosition = imagePosition
        self.cameraPosition = cameraPosition
        self.worldPosition = worldPosition
        self.localModelPosition = localModelPosition
        self.detectorConfidence = detectorConfidence.map {
            min(max($0, 0), 1)
        }
        self.visibility = visibility.map { min(max($0, 0), 1) }
        self.presence = presence.map { min(max($0, 0), 1) }
        self.depth = depth
        self.positionSource = positionSource
    }
}

/// One detected hand in the universal ARHandKit format.
///
/// No persistent ID is supplied because neither current backend provides
/// stable cross-frame identity. Array order must not be treated as identity.
public struct ARHand: Sendable, Equatable {
    public let chirality: ARHandChirality
    public let chiralityConfidence: Float?
    public let joints: [ARHandJointName: ARHandJoint]

    public init(
        chirality: ARHandChirality,
        chiralityConfidence: Float? = nil,
        joints: [ARHandJointName: ARHandJoint]
    ) {
        self.chirality = chirality
        self.chiralityConfidence = chiralityConfidence.map {
            min(max($0, 0), 1)
        }
        self.joints = joints
    }

    public subscript(_ name: ARHandJointName) -> ARHandJoint? {
        joints[name]
    }

    /// Joints that were successfully localized in the AR session.
    public var spatialJoints: [ARHandJointName: ARHandJoint] {
        joints.filter { $0.value.worldPosition != nil }
    }
}

/// A provider-neutral result for one matched AR camera frame.
public struct ARHandTrackingResult: Sendable {
    public let mode: ARHandTrackingMode
    public let frame: ARHandFrameMetadata
    public let depthFrame: ARHandDepthFrame?
    public let detectionState: ARHandDetectionState
    public let hands: [ARHand]
    public let processingDuration: TimeInterval
    public let droppedFrameCount: Int

    public init(
        mode: ARHandTrackingMode,
        frame: ARHandFrameMetadata,
        depthFrame: ARHandDepthFrame?,
        detectionState: ARHandDetectionState,
        hands: [ARHand],
        processingDuration: TimeInterval,
        droppedFrameCount: Int
    ) {
        self.mode = mode
        self.frame = frame
        self.depthFrame = depthFrame
        self.detectionState = detectionState
        self.hands = hands
        self.processingDuration = max(processingDuration, 0)
        self.droppedFrameCount = max(droppedFrameCount, 0)
    }
}

/// Common lifecycle for native and optional third-party tracking providers.
///
/// ARHandKit ships the Vision implementation. Optional integrations such as
/// MediaPipe can conform without making the core package depend on their SDK.
public protocol ARHandTrackingProvider: AnyObject, Sendable {
    var mode: ARHandTrackingMode { get }
    var trackingUpdates: AsyncStream<ARHandTrackingResult> { get }

    func submit(
        _ frame: ARFrame,
        orientation: CGImagePropertyOrientation
    )

    func finish()
}

import Foundation
import simd

/// A landmark in Apple's 21-point Vision hand model.
public enum ARHandJointName: String, CaseIterable, Sendable, Hashable {
    case wrist

    case thumbCMC
    case thumbMP
    case thumbIP
    case thumbTip

    case indexMCP
    case indexPIP
    case indexDIP
    case indexTip

    case middleMCP
    case middlePIP
    case middleDIP
    case middleTip

    case ringMCP
    case ringPIP
    case ringDIP
    case ringTip

    case littleMCP
    case littlePIP
    case littleDIP
    case littleTip
}

/// Vision's estimated handedness for an observed hand.
public enum ARHandChirality: String, Sendable, Equatable {
    case left
    case right
    case unknown
}

/// One Vision landmark in normalized image coordinates.
public struct ARHandJoint2D: Sendable, Equatable {
    public let name: ARHandJointName

    /// Vision-normalized image coordinates. The origin is at the lower-left
    /// of the oriented image and both components are normally in `0...1`.
    public let normalizedLocation: SIMD2<Float>

    /// Vision's confidence in this landmark, normally in `0...1`.
    public let confidence: Float

    public init(
        name: ARHandJointName,
        normalizedLocation: SIMD2<Float>,
        confidence: Float
    ) {
        self.name = name
        self.normalizedLocation = normalizedLocation
        self.confidence = confidence
    }
}

/// A hand-pose observation copied from Vision into ARHandKit-owned values.
public struct ARHandPoseObservation: Sendable, Equatable {
    public let chirality: ARHandChirality
    public let joints: [ARHandJointName: ARHandJoint2D]

    public init(
        chirality: ARHandChirality,
        joints: [ARHandJointName: ARHandJoint2D]
    ) {
        self.chirality = chirality
        self.joints = joints
    }
}

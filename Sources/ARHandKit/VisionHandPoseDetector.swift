import CoreVideo
import Foundation
import ImageIO
import Vision

/// Serializes access to Vision's mutable request object.
actor VisionHandPoseDetector {
    private let request: VNDetectHumanHandPoseRequest

    init(maximumHandCount: Int) {
        request = VNDetectHumanHandPoseRequest()
        request.maximumHandCount = maximumHandCount
    }

    func detect(
        in image: CVPixelBuffer,
        orientation: CGImagePropertyOrientation
    ) -> VisionHandPoseResult {
        let startedAt = DispatchTime.now().uptimeNanoseconds

        do {
            let handler = VNImageRequestHandler(
                cvPixelBuffer: image,
                orientation: orientation,
                options: [:]
            )
            try handler.perform([request])

            let hands = try (request.results ?? []).map(Self.makeObservation)
            return VisionHandPoseResult(
                hands: hands,
                errorMessage: nil,
                processingDuration: Self.elapsedSeconds(since: startedAt)
            )
        } catch {
            return VisionHandPoseResult(
                hands: [],
                errorMessage: error.localizedDescription,
                processingDuration: Self.elapsedSeconds(since: startedAt)
            )
        }
    }

    private static func makeObservation(
        from observation: VNHumanHandPoseObservation
    ) throws -> ARHandPoseObservation {
        let recognizedPoints = try observation.recognizedPoints(.all)
        var joints: [ARHandJointName: ARHandJoint2D] = [:]
        joints.reserveCapacity(ARHandJointName.allCases.count)

        for name in ARHandJointName.allCases {
            guard let point = recognizedPoints[name.visionJointName] else {
                continue
            }

            joints[name] = ARHandJoint2D(
                name: name,
                normalizedLocation: SIMD2(
                    Float(point.location.x),
                    Float(point.location.y)
                ),
                confidence: point.confidence
            )
        }

        return ARHandPoseObservation(
            chirality: ARHandChirality(observation.chirality),
            joints: joints
        )
    }

    private static func elapsedSeconds(since startedAt: UInt64) -> TimeInterval {
        let elapsedNanoseconds = DispatchTime.now().uptimeNanoseconds - startedAt
        return TimeInterval(elapsedNanoseconds) / 1_000_000_000
    }
}

struct VisionHandPoseResult: Sendable {
    let hands: [ARHandPoseObservation]
    let errorMessage: String?
    let processingDuration: TimeInterval
}

extension ARHandChirality {
    init(_ chirality: VNChirality) {
        switch chirality {
        case .left:
            self = .left
        case .right:
            self = .right
        case .unknown:
            self = .unknown
        @unknown default:
            self = .unknown
        }
    }
}

extension ARHandJointName {
    var visionJointName: VNHumanHandPoseObservation.JointName {
        switch self {
        case .wrist: .wrist
        case .thumbCMC: .thumbCMC
        case .thumbMP: .thumbMP
        case .thumbIP: .thumbIP
        case .thumbTip: .thumbTip
        case .indexMCP: .indexMCP
        case .indexPIP: .indexPIP
        case .indexDIP: .indexDIP
        case .indexTip: .indexTip
        case .middleMCP: .middleMCP
        case .middlePIP: .middlePIP
        case .middleDIP: .middleDIP
        case .middleTip: .middleTip
        case .ringMCP: .ringMCP
        case .ringPIP: .ringPIP
        case .ringDIP: .ringDIP
        case .ringTip: .ringTip
        case .littleMCP: .littleMCP
        case .littlePIP: .littlePIP
        case .littleDIP: .littleDIP
        case .littleTip: .littleTip
        }
    }
}

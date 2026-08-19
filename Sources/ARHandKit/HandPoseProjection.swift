import ImageIO
import simd

/// Integer coordinates in a native camera or depth pixel buffer.
public struct ARHandPixelCoordinate: Sendable, Equatable, Hashable {
    public let x: Int
    public let y: Int

    public init(x: Int, y: Int) {
        self.x = x
        self.y = y
    }
}

/// Person-masked scene depth sampled at one native camera-image point.
///
/// This value is independent of Vision and can support alternative 2D
/// landmark providers while preserving ARHandKit's person-depth sampling rule.
public struct ARHandHumanStencilSample: Sendable, Equatable {
    public let cameraNormalizedPoint: SIMD2<Float>
    public let cameraImagePoint: SIMD2<Float>
    public let depthPixel: ARHandPixelCoordinate
    public let depthInMeters: Float
    public let depthConfidence: ARHandDepthConfidence?
    public let cameraPosition: SIMD3<Float>
    public let worldPosition: SIMD3<Float>
    public let reliability: Float
    public let depthSampleCount: Int
    public let depthSpreadInMeters: Float

    public init(
        cameraNormalizedPoint: SIMD2<Float>,
        cameraImagePoint: SIMD2<Float>,
        depthPixel: ARHandPixelCoordinate,
        depthInMeters: Float,
        depthConfidence: ARHandDepthConfidence?,
        cameraPosition: SIMD3<Float>,
        worldPosition: SIMD3<Float>,
        reliability: Float,
        depthSampleCount: Int,
        depthSpreadInMeters: Float
    ) {
        self.cameraNormalizedPoint = cameraNormalizedPoint
        self.cameraImagePoint = cameraImagePoint
        self.depthPixel = depthPixel
        self.depthInMeters = depthInMeters
        self.depthConfidence = depthConfidence
        self.cameraPosition = cameraPosition
        self.worldPosition = worldPosition
        self.reliability = min(max(reliability, 0), 1)
        self.depthSampleCount = max(depthSampleCount, 0)
        self.depthSpreadInMeters = max(depthSpreadInMeters, 0)
    }
}

/// A Vision joint localized in AR world space.
public struct ARHandJoint3D: Sendable, Equatable {
    public let name: ARHandJointName
    public let worldPosition: SIMD3<Float>
    public let cameraPosition: SIMD3<Float>
    public let cameraImagePoint: SIMD2<Float>
    public let depthPixel: ARHandPixelCoordinate
    public let depthInMeters: Float

    /// ARKit's depth confidence is preserved as metadata. Low-confidence
    /// samples are not discarded because fingertips frequently report low.
    public let depthConfidence: ARHandDepthConfidence?

    /// The confidence of the source 2D landmark reported by Vision.
    public let visionConfidence: Float

    /// A package estimate in `0...1` describing the supporting evidence.
    /// It is diagnostic metadata, not a calibrated probability.
    public let reliability: Float

    /// Number of valid depth pixels supporting the selected cluster.
    public let depthSampleCount: Int

    /// Spread of the selected depth cluster in meters.
    public let depthSpreadInMeters: Float

    public init(
        name: ARHandJointName,
        worldPosition: SIMD3<Float>,
        cameraPosition: SIMD3<Float>,
        cameraImagePoint: SIMD2<Float>,
        depthPixel: ARHandPixelCoordinate,
        depthInMeters: Float,
        depthConfidence: ARHandDepthConfidence?,
        visionConfidence: Float,
        reliability: Float = 1,
        depthSampleCount: Int = 1,
        depthSpreadInMeters: Float = 0
    ) {
        self.name = name
        self.worldPosition = worldPosition
        self.cameraPosition = cameraPosition
        self.cameraImagePoint = cameraImagePoint
        self.depthPixel = depthPixel
        self.depthInMeters = depthInMeters
        self.depthConfidence = depthConfidence
        self.visionConfidence = visionConfidence
        self.reliability = min(max(reliability, 0), 1)
        self.depthSampleCount = max(depthSampleCount, 0)
        self.depthSpreadInMeters = max(depthSpreadInMeters, 0)
    }
}

/// One hand reconstructed in the AR session's world coordinate space.
public struct ARHandPose3D: Sendable, Equatable {
    /// Vision's chirality estimate for this independently processed frame.
    public let chirality: ARHandChirality
    public let joints: [ARHandJointName: ARHandJoint3D]

    public init(
        chirality: ARHandChirality,
        joints: [ARHandJointName: ARHandJoint3D]
    ) {
        self.chirality = chirality
        self.joints = joints
    }
}

/// Shared coordinate and camera-projection math for the person-depth pipeline.
enum ARHandProjectionMath {
    /// Converts Vision's lower-left-origin coordinates in the oriented image
    /// back into upper-left-origin coordinates in ARKit's native camera image.
    static func cameraNormalizedPoint(
        for visionPoint: SIMD2<Float>,
        orientation: CGImagePropertyOrientation
    ) -> SIMD2<Float>? {
        guard visionPoint.x.isFinite, visionPoint.y.isFinite else {
            return nil
        }

        let oriented = SIMD2(visionPoint.x, 1 - visionPoint.y)
        let raw: SIMD2<Float>

        switch orientation {
        case .up:
            raw = oriented
        case .upMirrored:
            raw = SIMD2(1 - oriented.x, oriented.y)
        case .down:
            raw = SIMD2(1 - oriented.x, 1 - oriented.y)
        case .downMirrored:
            raw = SIMD2(oriented.x, 1 - oriented.y)
        case .left:
            raw = SIMD2(1 - oriented.y, oriented.x)
        case .leftMirrored:
            raw = SIMD2(oriented.y, oriented.x)
        case .right:
            raw = SIMD2(oriented.y, 1 - oriented.x)
        case .rightMirrored:
            raw = SIMD2(1 - oriented.y, 1 - oriented.x)
        }

        guard (0...1).contains(raw.x), (0...1).contains(raw.y) else {
            return nil
        }

        return raw
    }

    static func pixelPoint(
        for normalizedPoint: SIMD2<Float>,
        size: ARHandPixelSize
    ) -> SIMD2<Float>? {
        guard size.width > 0, size.height > 0 else { return nil }

        return SIMD2(
            normalizedPoint.x * Float(max(size.width - 1, 0)),
            normalizedPoint.y * Float(max(size.height - 1, 0))
        )
    }

    static func nearestPixel(
        for normalizedPoint: SIMD2<Float>,
        size: ARHandPixelSize
    ) -> ARHandPixelCoordinate? {
        guard let point = pixelPoint(for: normalizedPoint, size: size) else {
            return nil
        }

        return ARHandPixelCoordinate(
            x: Int(point.x.rounded()),
            y: Int(point.y.rounded())
        )
    }

    static func confidence(
        at normalizedPoint: SIMD2<Float>,
        in map: ARHandConfidenceMap?
    ) -> ARHandDepthConfidence? {
        guard let map,
              let pixel = nearestPixel(
                for: normalizedPoint,
                size: map.size
              ) else {
            return nil
        }

        return map.confidence(x: pixel.x, y: pixel.y)
    }

    static func unproject(
        _ cameraImagePoint: SIMD2<Float>,
        depthInMeters: Float,
        intrinsics: simd_float3x3
    ) -> SIMD3<Float>? {
        let focalX = intrinsics.columns.0.x
        let focalY = intrinsics.columns.1.y
        let principalX = intrinsics.columns.2.x
        let principalY = intrinsics.columns.2.y

        guard focalX.isFinite, focalY.isFinite,
              principalX.isFinite, principalY.isFinite,
              focalX != 0, focalY != 0 else {
            return nil
        }

        // ARKit camera space looks down -Z and uses +Y as up, while camera
        // image rows increase downward from the top-left principal point.
        return SIMD3(
            (cameraImagePoint.x - principalX) * depthInMeters / focalX,
            -(cameraImagePoint.y - principalY) * depthInMeters / focalY,
            -depthInMeters
        )
    }

    static func depthConfidenceReliability(
        _ confidence: ARHandDepthConfidence?
    ) -> Float {
        switch confidence {
        case .high:
            1
        case .medium:
            0.8
        case .low:
            0.55
        case nil:
            0.45
        }
    }
}

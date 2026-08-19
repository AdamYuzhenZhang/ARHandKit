/// A copy of the selected depth data associated with one submitted AR frame.
///
/// ARHandKit copies the pixel-buffer contents before processing the frame so
/// the depth, confidence, camera metadata, and Vision observations published
/// in one `ARHandVisionUpdate` all describe that submitted frame. Values use
/// the depth buffer's native, unoriented row-major pixel coordinates.
public struct ARHandDepthFrame: Sendable {
    public let source: ARHandDepthSource
    public let depthMap: ARHandDepthMap
    public let confidenceMap: ARHandConfidenceMap?
    /// A separate ARKit person-segmentation mask from the same submitted
    /// frame. ARHandKit retains this for LiDAR depth sources. It is `nil` for
    /// `.personSegmentationWithDepth`, whose valid depth is already limited to
    /// person pixels by ARKit.
    public let personSegmentationMask: ARHandSegmentationMask?

    public init(
        source: ARHandDepthSource,
        depthMap: ARHandDepthMap,
        confidenceMap: ARHandConfidenceMap?,
        personSegmentationMask: ARHandSegmentationMask? = nil
    ) {
        self.source = source
        self.depthMap = depthMap
        self.confidenceMap = confidenceMap
        self.personSegmentationMask = personSegmentationMask
    }
}

extension ARHandDepthFrame {
    var isReadyForPersonDepthSampling: Bool {
        !source.requiresSeparatePersonSegmentationMask
            || personSegmentationMask != nil
    }
}

/// ARKit person-segmentation values in native row-major pixel order.
///
/// ARKit currently classifies pixels only as person or none. The threshold
/// matches realtimehand's `CPUHumanStencil` check.
public struct ARHandSegmentationMask: Sendable, Equatable {
    public let size: ARHandPixelSize
    public let values: [UInt8]

    public init?(size: ARHandPixelSize, values: [UInt8]) {
        guard let expectedCount = size.validPixelCount,
              values.count == expectedCount else {
            return nil
        }
        self.size = size
        self.values = values
    }

    public func containsPerson(x: Int, y: Int) -> Bool {
        guard x >= 0, x < size.width,
              y >= 0, y < size.height else {
            return false
        }
        return values[(y * size.width) + x] >= 128
    }
}

/// Camera-depth distances in meters, stored in native row-major pixel order.
public struct ARHandDepthMap: Sendable, Equatable {
    public let size: ARHandPixelSize
    public let values: [Float]

    /// Creates a map when the value count exactly matches its pixel size.
    public init?(size: ARHandPixelSize, values: [Float]) {
        guard let expectedCount = size.validPixelCount,
              values.count == expectedCount else {
            return nil
        }

        self.size = size
        self.values = values
    }

    /// Returns a valid distance in meters, or `nil` for invalid coordinates or
    /// for a nonfinite/nonpositive ARKit depth sample.
    public func distanceInMeters(x: Int, y: Int) -> Float? {
        guard let value = value(x: x, y: y),
              value.isFinite,
              value > 0 else {
            return nil
        }

        return value
    }

    private func value(x: Int, y: Int) -> Float? {
        guard x >= 0, x < size.width,
              y >= 0, y < size.height else {
            return nil
        }

        return values[(y * size.width) + x]
    }
}

/// ARKit's categorical confidence in one scene-depth sample.
public enum ARHandDepthConfidence: UInt8, Sendable, CaseIterable {
    case low = 0
    case medium = 1
    case high = 2
}

/// Depth confidence values stored in native row-major pixel order.
public struct ARHandConfidenceMap: Sendable, Equatable {
    public let size: ARHandPixelSize
    public let values: [UInt8]

    /// Creates a map when the value count exactly matches its pixel size.
    public init?(size: ARHandPixelSize, values: [UInt8]) {
        guard let expectedCount = size.validPixelCount,
              values.count == expectedCount else {
            return nil
        }

        self.size = size
        self.values = values
    }

    /// Returns ARKit's confidence category at a native map coordinate.
    public func confidence(x: Int, y: Int) -> ARHandDepthConfidence? {
        guard x >= 0, x < size.width,
              y >= 0, y < size.height else {
            return nil
        }

        return ARHandDepthConfidence(
            rawValue: values[(y * size.width) + x]
        )
    }
}

extension ARHandPixelSize {
    var validPixelCount: Int? {
        guard width > 0, height > 0 else { return nil }

        let result = width.multipliedReportingOverflow(by: height)
        return result.overflow ? nil : result.partialValue
    }
}

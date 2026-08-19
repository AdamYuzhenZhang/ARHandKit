import ARKit
import Foundation

/// The ARKit depth stream ARHandKit reads from each submitted frame.
public enum ARHandDepthSource: String, Sendable, CaseIterable {
    /// The current LiDAR depth estimate. This minimizes temporal latency.
    case sceneDepth

    /// ARKit's temporally smoothed depth estimate.
    case smoothedSceneDepth

    /// Depth for person pixels produced by ARKit's people-occlusion pipeline.
    /// This source works without LiDAR and doesn't provide confidence data.
    case personSegmentationWithDepth
}

/// Tuning values for ARHandKit's local person-depth sampler.
public struct ARHandHumanStencilConfiguration: Sendable, Equatable {
    /// Radius, in depth-map pixels, sampled around each Vision landmark.
    /// A value of 5 examines an 11-by-11 neighborhood.
    public let neighborhoodRadius: Int

    /// Valid samples this far behind the nearest depth are averaged.
    public let foregroundDepthBand: Float

    public init(
        neighborhoodRadius: Int = 5,
        foregroundDepthBand: Float = 0.1
    ) {
        self.neighborhoodRadius = min(max(neighborhoodRadius, 0), 12)
        self.foregroundDepthBand = max(foregroundDepthBand, 0.001)
    }
}

/// Configuration for ARHandKit's native Vision + ARKit provider.
public struct ARHandVisionConfiguration: Sendable, Equatable {
    /// The maximum number of hands Vision analyzes in one frame.
    /// Vision currently accepts values from 1 through 6.
    public let maximumHandCount: Int

    /// The depth stream sampled beneath Vision landmarks.
    public let depthSource: ARHandDepthSource

    /// Settings for the single-frame person-depth estimator.
    public let humanStencil: ARHandHumanStencilConfiguration

    public init(
        maximumHandCount: Int = 1,
        depthSource: ARHandDepthSource = .personSegmentationWithDepth,
        humanStencil: ARHandHumanStencilConfiguration = .init()
    ) {
        self.maximumHandCount = min(max(maximumHandCount, 1), 6)
        self.depthSource = depthSource
        self.humanStencil = humanStencil
    }

    /// Creates a world-tracking configuration with the selected depth source
    /// and its required person segmentation semantics enabled.
    public func makeARWorldTrackingConfiguration()
        throws -> ARWorldTrackingConfiguration
    {
        guard ARWorldTrackingConfiguration.isSupported else {
            throw ARHandKitError.worldTrackingUnavailable
        }

        let requiredSemantics = depthSource.requiredFrameSemantics
        guard ARWorldTrackingConfiguration.supportsFrameSemantics(
            requiredSemantics
        ) else {
            throw ARHandKitError.humanStencilUnavailable(depthSource)
        }

        let configuration = ARWorldTrackingConfiguration()
        configuration.frameSemantics = requiredSemantics
        return configuration
    }
}

/// Provider-independent values consumed by the optional MediaPipe adapter.
/// The core package can store and document these settings without importing
/// `MediaPipeTasksVision`.
public struct ARHandMediaPipeConfiguration: Sendable, Equatable {
    public let maximumHandCount: Int
    public let minimumDetectionConfidence: Float
    public let minimumPresenceConfidence: Float
    public let minimumTrackingConfidence: Float
    public let depthSource: ARHandDepthSource
    public let humanStencil: ARHandHumanStencilConfiguration
    public let sourceFrameCacheCapacity: Int

    public init(
        maximumHandCount: Int = 1,
        minimumDetectionConfidence: Float = 0.5,
        minimumPresenceConfidence: Float = 0.5,
        minimumTrackingConfidence: Float = 0.5,
        depthSource: ARHandDepthSource = .personSegmentationWithDepth,
        humanStencil: ARHandHumanStencilConfiguration = .init(),
        sourceFrameCacheCapacity: Int = 8
    ) {
        self.maximumHandCount = min(max(maximumHandCount, 1), 6)
        self.minimumDetectionConfidence = Self.clampConfidence(
            minimumDetectionConfidence
        )
        self.minimumPresenceConfidence = Self.clampConfidence(
            minimumPresenceConfidence
        )
        self.minimumTrackingConfidence = Self.clampConfidence(
            minimumTrackingConfidence
        )
        self.depthSource = depthSource
        self.humanStencil = humanStencil
        self.sourceFrameCacheCapacity = min(
            max(sourceFrameCacheCapacity, 2),
            30
        )
    }

    /// The shared ARKit requirements for the MediaPipe + depth provider.
    public var visionConfiguration: ARHandVisionConfiguration {
        ARHandVisionConfiguration(
            maximumHandCount: maximumHandCount,
            depthSource: depthSource,
            humanStencil: humanStencil
        )
    }

    public func makeARWorldTrackingConfiguration()
        throws -> ARWorldTrackingConfiguration
    {
        try visionConfiguration.makeARWorldTrackingConfiguration()
    }

    private static func clampConfidence(_ value: Float) -> Float {
        guard value.isFinite else { return 0.5 }
        return min(max(value, 0), 1)
    }
}

/// A configuration value an app can use to select a provider without erasing
/// provider-specific controls.
public enum ARHandTrackingProviderConfiguration: Sendable, Equatable {
    case vision(ARHandVisionConfiguration)
    case mediaPipe(ARHandMediaPipeConfiguration)

    public var backend: ARHandTrackingBackend {
        switch self {
        case .vision:
            .vision
        case .mediaPipe:
            .mediaPipe
        }
    }

    public var mode: ARHandTrackingMode {
        switch self {
        case .vision:
            .visionHumanStencil
        case .mediaPipe:
            .mediaPipeReprojection
        }
    }

    /// Configuration for the AR session shared by both providers.
    public var arConfiguration: ARHandVisionConfiguration {
        switch self {
        case .vision(let configuration):
            configuration
        case .mediaPipe(let configuration):
            configuration.visionConfiguration
        }
    }

    public func makeARWorldTrackingConfiguration()
        throws -> ARWorldTrackingConfiguration
    {
        try arConfiguration.makeARWorldTrackingConfiguration()
    }
}

/// Errors produced while preparing ARKit for ARHandKit processing.
public enum ARHandKitError: Error, LocalizedError, Sendable, Equatable {
    case worldTrackingUnavailable
    case humanStencilUnavailable(ARHandDepthSource)

    public var errorDescription: String? {
        switch self {
        case .worldTrackingUnavailable:
            "ARKit world tracking is unavailable on this device."
        case .humanStencilUnavailable(let source):
            "The selected \(source.displayName) source is unavailable on "
                + "this device. \(source.availabilityRequirement)"
        }
    }
}

extension ARHandDepthSource {
    /// Whether ARHandKit must apply a separate ARKit person-segmentation mask
    /// before sampling this depth source.
    var requiresSeparatePersonSegmentationMask: Bool {
        switch self {
        case .sceneDepth, .smoothedSceneDepth:
            true
        case .personSegmentationWithDepth:
            false
        }
    }

    var requiredFrameSemantics: ARConfiguration.FrameSemantics {
        switch self {
        case .sceneDepth:
            [.sceneDepth, .personSegmentation]
        case .smoothedSceneDepth:
            [.smoothedSceneDepth, .personSegmentation]
        case .personSegmentationWithDepth:
            .personSegmentationWithDepth
        }
    }

    fileprivate var availabilityRequirement: String {
        switch self {
        case .sceneDepth, .smoothedSceneDepth:
            "This source requires LiDAR and person segmentation support."
        case .personSegmentationWithDepth:
            "This source requires ARKit person segmentation with depth."
        }
    }

    /// A concise label suitable for diagnostics and settings interfaces.
    public var displayName: String {
        switch self {
        case .sceneDepth:
            "raw LiDAR scene depth"
        case .smoothedSceneDepth:
            "smoothed LiDAR scene depth"
        case .personSegmentationWithDepth:
            "person segmentation with depth"
        }
    }

    /// Whether ARKit supplies categorical confidence alongside this source.
    public var providesConfidenceMap: Bool {
        switch self {
        case .sceneDepth, .smoothedSceneDepth:
            true
        case .personSegmentationWithDepth:
            false
        }
    }
}

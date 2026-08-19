import ARKit

/// The ARKit capabilities ARHandKit needs from the current device.
public struct ARHandKitSupport: Sendable, Equatable {
    /// Whether the device supports rear-camera world tracking.
    public let supportsWorldTracking: Bool

    /// Whether the device can provide unsmoothed LiDAR scene depth.
    public let supportsSceneDepth: Bool

    /// Whether the device can provide temporally smoothed LiDAR scene depth.
    public let supportsSmoothedSceneDepth: Bool

    /// Whether ARKit can estimate depth for pixels classified as a person.
    public let supportsPersonSegmentationWithDepth: Bool

    /// Whether ARKit can provide its per-pixel person segmentation mask.
    public let supportsPersonSegmentation: Bool

    public init(
        supportsWorldTracking: Bool,
        supportsSceneDepth: Bool,
        supportsSmoothedSceneDepth: Bool,
        supportsPersonSegmentationWithDepth: Bool = false,
        supportsPersonSegmentation: Bool = false
    ) {
        self.supportsWorldTracking = supportsWorldTracking
        self.supportsSceneDepth = supportsSceneDepth
        self.supportsSmoothedSceneDepth = supportsSmoothedSceneDepth
        self.supportsPersonSegmentationWithDepth =
            supportsPersonSegmentationWithDepth
        self.supportsPersonSegmentation = supportsPersonSegmentation
    }

    /// The capabilities reported by ARKit for the current device.
    public static var current: ARHandKitSupport {
        ARHandKitSupport(
            supportsWorldTracking: ARWorldTrackingConfiguration.isSupported,
            supportsSceneDepth: ARWorldTrackingConfiguration.supportsFrameSemantics(
                .sceneDepth
            ),
            supportsSmoothedSceneDepth: ARWorldTrackingConfiguration.supportsFrameSemantics(
                .smoothedSceneDepth
            ),
            supportsPersonSegmentationWithDepth:
                ARWorldTrackingConfiguration.supportsFrameSemantics(
                    .personSegmentationWithDepth
                ),
            supportsPersonSegmentation: ARWorldTrackingConfiguration.supportsFrameSemantics(
                .personSegmentation
            )
        )
    }

    /// Returns whether the device supports the selected depth source.
    public func supports(_ depthSource: ARHandDepthSource) -> Bool {
        switch depthSource {
        case .sceneDepth:
            supportsSceneDepth
        case .smoothedSceneDepth:
            supportsSmoothedSceneDepth
        case .personSegmentationWithDepth:
            supportsPersonSegmentationWithDepth
        }
    }
}

import simd

/// Samples the selected ARKit person depth without requiring landmarks to
/// originate from Vision. LiDAR sources use a separate person mask; Person
/// mode is already masked by ARKit.
public enum ARHandHumanStencilDepthSampler {
    /// Samples a point expressed in the native, upper-left-origin AR camera
    /// image. Both components must be in `0...1`.
    public static func sample(
        at cameraNormalizedPoint: SIMD2<Float>,
        in snapshot: ARHandFrameSnapshot,
        configuration: ARHandHumanStencilConfiguration = .init()
    ) -> ARHandHumanStencilSample? {
        guard let depthFrame = snapshot.depthFrame else { return nil }
        return sample(
            at: cameraNormalizedPoint,
            frame: snapshot.metadata,
            depthFrame: depthFrame,
            configuration: configuration
        )
    }

    static func sample(
        at cameraNormalizedPoint: SIMD2<Float>,
        frame: ARHandFrameMetadata,
        depthFrame: ARHandDepthFrame,
        configuration: ARHandHumanStencilConfiguration
    ) -> ARHandHumanStencilSample? {
        guard cameraNormalizedPoint.x.isFinite,
              cameraNormalizedPoint.y.isFinite,
              (0...1).contains(cameraNormalizedPoint.x),
              (0...1).contains(cameraNormalizedPoint.y),
              let cameraImagePoint = ARHandProjectionMath.pixelPoint(
                for: cameraNormalizedPoint,
                size: frame.cameraImageSize
              ),
              let center = ARHandProjectionMath.nearestPixel(
                for: cameraNormalizedPoint,
                size: depthFrame.depthMap.size
              ),
              let selection = ARHandHumanStencilSampler.select(
                around: center,
                depthFrame: depthFrame,
                configuration: configuration
              ),
              let cameraPosition = ARHandProjectionMath.unproject(
                cameraImagePoint,
                depthInMeters: selection.depthInMeters,
                intrinsics: frame.cameraIntrinsics
              ) else {
            return nil
        }

        let world = frame.cameraTransform
            * SIMD4(cameraPosition.x, cameraPosition.y, cameraPosition.z, 1)
        let confidenceReliability =
            ARHandProjectionMath.depthConfidenceReliability(
                selection.depthConfidence
            )
        let support = min(Float(selection.sampleCount) / 8, 1)

        return ARHandHumanStencilSample(
            cameraNormalizedPoint: cameraNormalizedPoint,
            cameraImagePoint: cameraImagePoint,
            depthPixel: selection.representativePixel,
            depthInMeters: selection.depthInMeters,
            depthConfidence: selection.depthConfidence,
            cameraPosition: cameraPosition,
            worldPosition: SIMD3(world.x, world.y, world.z),
            reliability: 0.6 * support + 0.4 * confidenceReliability,
            depthSampleCount: selection.sampleCount,
            depthSpreadInMeters: selection.spreadInMeters
        )
    }
}

/// Projects Vision landmarks with source-appropriate person depth. Every
/// frame is processed independently.
enum ARHandHumanStencilProjector {
    static func project(
        hands: [ARHandPoseObservation],
        frame: ARHandFrameMetadata,
        depthFrame: ARHandDepthFrame,
        configuration: ARHandHumanStencilConfiguration
    ) -> [ARHandPose3D] {
        hands.map { hand in
            var joints: [ARHandJointName: ARHandJoint3D] = [:]
            joints.reserveCapacity(hand.joints.count)

            for joint in hand.joints.values {
                if let projected = project(
                    joint,
                    frame: frame,
                    depthFrame: depthFrame,
                    configuration: configuration
                ) {
                    joints[joint.name] = projected
                }
            }

            return ARHandPose3D(chirality: hand.chirality, joints: joints)
        }
    }

    private static func project(
        _ joint: ARHandJoint2D,
        frame: ARHandFrameMetadata,
        depthFrame: ARHandDepthFrame,
        configuration: ARHandHumanStencilConfiguration
    ) -> ARHandJoint3D? {
        guard let normalized = ARHandProjectionMath.cameraNormalizedPoint(
            for: joint.normalizedLocation,
            orientation: frame.imageOrientation
        ), let sample = ARHandHumanStencilDepthSampler.sample(
            at: normalized,
            frame: frame,
            depthFrame: depthFrame,
            configuration: configuration
        ) else {
            return nil
        }

        return ARHandJoint3D(
            name: joint.name,
            worldPosition: sample.worldPosition,
            cameraPosition: sample.cameraPosition,
            cameraImagePoint: sample.cameraImagePoint,
            depthPixel: sample.depthPixel,
            depthInMeters: sample.depthInMeters,
            depthConfidence: sample.depthConfidence,
            visionConfidence: joint.confidence,
            reliability: min(max(joint.confidence, 0), 1)
                * sample.reliability,
            depthSampleCount: sample.depthSampleCount,
            depthSpreadInMeters: sample.depthSpreadInMeters
        )
    }
}

struct ARHandDepthSelection: Sendable, Equatable {
    let depthInMeters: Float
    let representativePixel: ARHandPixelCoordinate
    let depthConfidence: ARHandDepthConfidence?
    let sampleCount: Int
    let spreadInMeters: Float
}

/// Inside a local neighborhood, keep valid person-depth pixels, find the
/// nearest depth, and average samples within a configurable foreground band.
/// LiDAR sources are gated by a separate person mask; Person mode directly
/// consumes ARKit's already-segmented depth.
enum ARHandHumanStencilSampler {
    private struct Sample {
        let depth: Float
        let pixel: ARHandPixelCoordinate
        let confidence: ARHandDepthConfidence?
    }

    static func select(
        around center: ARHandPixelCoordinate,
        depthFrame: ARHandDepthFrame,
        configuration: ARHandHumanStencilConfiguration
    ) -> ARHandDepthSelection? {
        let mask: ARHandSegmentationMask?
        if depthFrame.source.requiresSeparatePersonSegmentationMask {
            guard let personMask = depthFrame.personSegmentationMask else {
                return nil
            }
            mask = personMask
        } else {
            mask = nil
        }

        let radius = configuration.neighborhoodRadius
        var samples: [Sample] = []
        samples.reserveCapacity((radius * 2 + 1) * (radius * 2 + 1))

        for y in (center.y - radius)...(center.y + radius) {
            for x in (center.x - radius)...(center.x + radius) {
                let pixel = ARHandPixelCoordinate(x: x, y: y)
                if let mask,
                   !containsPerson(
                       at: pixel,
                       depthSize: depthFrame.depthMap.size,
                       mask: mask
                   ) {
                    continue
                }

                guard let depth = depthFrame.depthMap.distanceInMeters(
                    x: x,
                    y: y
                ) else {
                    continue
                }

                samples.append(
                    Sample(
                        depth: depth,
                        pixel: pixel,
                        confidence: confidence(
                            at: pixel,
                            depthSize: depthFrame.depthMap.size,
                            map: depthFrame.confidenceMap
                        )
                    )
                )
            }
        }

        guard let nearestDepth = samples.map(\.depth).min() else { return nil }
        let foreground = samples.filter {
            $0.depth - nearestDepth < configuration.foregroundDepthBand
        }
        guard !foreground.isEmpty else { return nil }

        let averageDepth = foreground.reduce(0) { $0 + $1.depth }
            / Float(foreground.count)
        let representative = foreground.min {
            abs($0.depth - averageDepth) < abs($1.depth - averageDepth)
        }
        let depths = foreground.map(\.depth)
        guard let representative,
              let minimum = depths.min(),
              let maximum = depths.max() else {
            return nil
        }

        return ARHandDepthSelection(
            depthInMeters: averageDepth,
            representativePixel: representative.pixel,
            depthConfidence: representative.confidence,
            sampleCount: foreground.count,
            spreadInMeters: maximum - minimum
        )
    }

    private static func containsPerson(
        at pixel: ARHandPixelCoordinate,
        depthSize: ARHandPixelSize,
        mask: ARHandSegmentationMask
    ) -> Bool {
        guard let mapped = mappedPixel(pixel, from: depthSize, to: mask.size)
        else {
            return false
        }
        return mask.containsPerson(x: mapped.x, y: mapped.y)
    }

    private static func confidence(
        at pixel: ARHandPixelCoordinate,
        depthSize: ARHandPixelSize,
        map: ARHandConfidenceMap?
    ) -> ARHandDepthConfidence? {
        guard let map,
              let mapped = mappedPixel(pixel, from: depthSize, to: map.size)
        else {
            return nil
        }
        return map.confidence(x: mapped.x, y: mapped.y)
    }

    private static func mappedPixel(
        _ pixel: ARHandPixelCoordinate,
        from source: ARHandPixelSize,
        to destination: ARHandPixelSize
    ) -> ARHandPixelCoordinate? {
        guard pixel.x >= 0, pixel.x < source.width,
              pixel.y >= 0, pixel.y < source.height,
              source.width > 0, source.height > 0,
              destination.width > 0, destination.height > 0 else {
            return nil
        }

        let x = Float(pixel.x) / Float(max(source.width - 1, 1))
        let y = Float(pixel.y) / Float(max(source.height - 1, 1))
        return ARHandPixelCoordinate(
            x: Int((x * Float(max(destination.width - 1, 0))).rounded()),
            y: Int((y * Float(max(destination.height - 1, 0))).rounded())
        )
    }
}

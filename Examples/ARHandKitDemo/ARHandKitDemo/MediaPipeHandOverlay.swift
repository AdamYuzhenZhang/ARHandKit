import ARHandKit
import SwiftUI
import simd

/// Demo rendering of MediaPipe's normalized image landmarks.
///
/// MediaPipe and Vision apply camera orientation differently. MediaPipe's
/// normalized point is transformed in rendering-image space by rotating 90°
/// clockwise and then mirroring horizontally before it enters the viewport.
struct MediaPipeHandOverlay: View {
    let frame: MediaPipeHandFrame?
    let contentMode: ARHandImageContentMode

    var body: some View {
        Canvas { context, size in
            guard let frame else { return }

            let mapper = ARHandViewportMapper(
                imageSize: frame.imageSize,
                imageOrientation: frame.imageOrientation,
                viewportSize: SIMD2(Float(size.width), Float(size.height)),
                contentMode: contentMode
            )
            for (index, hand) in frame.hands.enumerated() {
                let stencilSamples = frame.humanStencilSamples.indices
                    .contains(index)
                    ? frame.humanStencilSamples[index]
                    : []
                draw(
                    hand,
                    index: index,
                    stencilSamples: stencilSamples,
                    alignedHand: frame.alignedHands.indices.contains(index)
                        ? frame.alignedHands[index]
                        : nil,
                    intrinsics: frame.synchronization.sourceFrame.metadata
                        .cameraIntrinsics,
                    imageSize: frame.imageSize,
                    using: mapper,
                    in: &context
                )
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func draw(
        _ hand: MediaPipeHandObservation,
        index: Int,
        stencilSamples: [ARHandHumanStencilSample?],
        alignedHand: MediaPipeAlignedHand?,
        intrinsics: simd_float3x3,
        imageSize: ARHandPixelSize,
        using mapper: ARHandViewportMapper,
        in context: inout GraphicsContext
    ) {
        let color = MediaPipeSkeleton.color(for: index)
        var skeleton = Path()

        for connection in MediaPipeSkeleton.connections {
            guard let start = point(
                at: connection.0,
                in: hand,
                using: mapper
            ), let end = point(
                at: connection.1,
                in: hand,
                using: mapper
            ) else {
                continue
            }

            skeleton.move(to: start)
            skeleton.addLine(to: end)
        }

        context.stroke(
            skeleton,
            with: .color(color.opacity(0.9)),
            style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round)
        )

        let finiteDepths = hand.imageLandmarks
            .map(\.position.z)
            .filter(\.isFinite)
        let depthRange = depthRange(for: finiteDepths)

        for (jointIndex, landmark) in hand.imageLandmarks.enumerated() {
            guard let center = point(
                at: jointIndex,
                in: hand,
                using: mapper
            ) else {
                continue
            }

            let relativeDepth = normalizedDepth(
                landmark.position.z,
                in: depthRange
            )
            let radius: CGFloat = MediaPipeSkeleton.tipIndices.contains(jointIndex)
                ? 5
                : 3.5
            let dot = CGRect(
                x: center.x - radius,
                y: center.y - radius,
                width: radius * 2,
                height: radius * 2
            )
            context.fill(
                Path(ellipseIn: dot),
                with: .color(
                    color.opacity(0.55 + (Double(relativeDepth) * 0.45))
                )
            )

            if stencilSamples.indices.contains(jointIndex),
               stencilSamples[jointIndex] != nil {
                let ringRadius = radius + 2.5
                let ring = CGRect(
                    x: center.x - ringRadius,
                    y: center.y - ringRadius,
                    width: ringRadius * 2,
                    height: ringRadius * 2
                )
                context.stroke(
                    Path(ellipseIn: ring),
                    with: .color(.white.opacity(0.85)),
                    lineWidth: 1.5
                )
            }
        }

        if let alignedHand {
            drawReprojectedJoints(
                alignedHand,
                intrinsics: intrinsics,
                imageSize: imageSize,
                using: mapper,
                in: &context
            )
        }

        guard let wrist = point(at: 0, in: hand, using: mapper) else { return }
        let confidence = Int((hand.handednessConfidence * 100).rounded())
        let label = Text("\(hand.handedness) · \(confidence)%")
            .font(.caption2.bold())
            .foregroundColor(color)
        context.draw(
            context.resolve(label),
            at: CGPoint(x: wrist.x + 8, y: wrist.y + 8),
            anchor: .topLeading
        )
    }

    private func point(
        at index: Int,
        in hand: MediaPipeHandObservation,
        using mapper: ARHandViewportMapper
    ) -> CGPoint? {
        guard hand.imageLandmarks.indices.contains(index) else { return nil }
        let landmark = hand.imageLandmarks[index].position
        guard landmark.x.isFinite, landmark.y.isFinite else {
            return nil
        }

        return displayPoint(
            for: SIMD2(landmark.x, landmark.y),
            using: mapper
        )
    }

    private func drawReprojectedJoints(
        _ hand: MediaPipeAlignedHand,
        intrinsics: simd_float3x3,
        imageSize: ARHandPixelSize,
        using mapper: ARHandViewportMapper,
        in context: inout GraphicsContext
    ) {
        guard imageSize.width > 1, imageSize.height > 1 else { return }
        for joint in hand.joints.values {
            guard let pixel = ARHandCameraProjection.project(
                joint.cameraPosition,
                intrinsics: intrinsics
            ), let center = displayPoint(
                for: SIMD2(
                    pixel.x / Float(imageSize.width - 1),
                    pixel.y / Float(imageSize.height - 1)
                ),
                using: mapper
            ) else {
                continue
            }

            var cross = Path()
            cross.move(to: CGPoint(x: center.x - 4, y: center.y))
            cross.addLine(to: CGPoint(x: center.x + 4, y: center.y))
            cross.move(to: CGPoint(x: center.x, y: center.y - 4))
            cross.addLine(to: CGPoint(x: center.x, y: center.y + 4))
            context.stroke(
                cross,
                with: .color(reprojectionColor(for: joint)),
                style: StrokeStyle(lineWidth: 1.5, lineCap: .round)
            )
        }
    }

    private func reprojectionColor(
        for joint: MediaPipeAlignedJoint
    ) -> Color {
        switch joint.depthAgreement()?.relation {
        case .similar:
            .green
        case .deeper:
            .cyan
        case .closer:
            .red
        case nil:
            .orange
        }
    }

    private func displayPoint(
        for nativeNormalizedPoint: SIMD2<Float>,
        using mapper: ARHandViewportMapper
    ) -> CGPoint? {
        guard nativeNormalizedPoint.x.isFinite,
              nativeNormalizedPoint.y.isFinite,
              let imageRect = mapper.renderedImageRect else {
            return nil
        }

        // In normalized upper-left-origin image coordinates:
        // clockwise 90°:       (x, y) -> (1 - y, x)
        // horizontal mirror:   (x, y) -> (1 - x, y)
        // combined:            (x, y) -> (y, x)
        // final display mirror:          (1 - y, x)
        let displayedPoint = SIMD2(
            1 - nativeNormalizedPoint.y,
            nativeNormalizedPoint.x
        )
        let mapped = imageRect.origin + (displayedPoint * imageRect.size)
        return CGPoint(
            x: CGFloat(mapped.x),
            y: CGFloat(mapped.y)
        )
    }

    private func depthRange(for values: [Float]) -> ClosedRange<Float> {
        guard let minimum = values.min(), let maximum = values.max(),
              maximum - minimum > 0.000_001 else {
            return 0...1
        }
        return minimum...maximum
    }

    /// MediaPipe's relative z becomes brighter toward the camera.
    private func normalizedDepth(
        _ depth: Float,
        in range: ClosedRange<Float>
    ) -> Float {
        guard depth.isFinite, range.upperBound > range.lowerBound else {
            return 0.5
        }
        return 1 - ((depth - range.lowerBound)
            / (range.upperBound - range.lowerBound))
    }
}

/// A compact side view of MediaPipe's model-predicted local 3D landmarks.
/// It intentionally does not imply AR world registration or measured depth.
struct MediaPipeWorldHandInset: View {
    let frame: MediaPipeHandFrame?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("MediaPipe local 3D")
                .font(.caption.bold())
            Text("side view · near ← → far")
                .font(.caption2)
                .foregroundStyle(.secondary)

            Canvas { context, size in
                guard let frame else { return }
                for (index, hand) in frame.hands.enumerated() {
                    draw(hand, index: index, size: size, in: &context)
                }
            }
            .frame(height: 130)
        }
        .padding(10)
        .frame(width: 190)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
        .overlay {
            RoundedRectangle(cornerRadius: 14)
                .strokeBorder(.white.opacity(0.15), lineWidth: 1)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func draw(
        _ hand: MediaPipeHandObservation,
        index: Int,
        size: CGSize,
        in context: inout GraphicsContext
    ) {
        guard !hand.worldLandmarks.isEmpty else { return }
        let points = hand.worldLandmarks.map(\.position)
        let yValues = points.map(\.y).filter(\.isFinite)
        let zValues = points.map(\.z).filter(\.isFinite)
        guard let minY = yValues.min(), let maxY = yValues.max(),
              let minZ = zValues.min(), let maxZ = zValues.max() else {
            return
        }

        let padding: CGFloat = 10
        let ySpan = max(CGFloat(maxY - minY), 0.001)
        let zSpan = max(CGFloat(maxZ - minZ), 0.001)
        let scale = min(
            (size.width - (padding * 2)) / zSpan,
            (size.height - (padding * 2)) / ySpan
        )
        let centerY = CGFloat(minY + maxY) / 2
        let centerZ = CGFloat(minZ + maxZ) / 2

        func projectedPoint(at landmarkIndex: Int) -> CGPoint? {
            guard points.indices.contains(landmarkIndex) else { return nil }
            let point = points[landmarkIndex]
            guard point.y.isFinite, point.z.isFinite else { return nil }
            return CGPoint(
                x: (size.width / 2) + ((CGFloat(point.z) - centerZ) * scale),
                y: (size.height / 2) + ((CGFloat(point.y) - centerY) * scale)
            )
        }

        let color = MediaPipeSkeleton.color(for: index)
        var skeleton = Path()
        for connection in MediaPipeSkeleton.connections {
            guard let start = projectedPoint(at: connection.0),
                  let end = projectedPoint(at: connection.1) else {
                continue
            }
            skeleton.move(to: start)
            skeleton.addLine(to: end)
        }
        context.stroke(
            skeleton,
            with: .color(color.opacity(0.85)),
            style: StrokeStyle(lineWidth: 2, lineCap: .round)
        )

        for jointIndex in points.indices {
            guard let center = projectedPoint(at: jointIndex) else { continue }
            let radius: CGFloat = MediaPipeSkeleton.tipIndices.contains(jointIndex)
                ? 3.5
                : 2.5
            context.fill(
                Path(
                    ellipseIn: CGRect(
                        x: center.x - radius,
                        y: center.y - radius,
                        width: radius * 2,
                        height: radius * 2
                    )
                ),
                with: .color(color)
            )
        }
    }
}

private enum MediaPipeSkeleton {
    static let connections: [(Int, Int)] = [
        (0, 1), (1, 2), (2, 3), (3, 4),
        (0, 5), (5, 6), (6, 7), (7, 8),
        (0, 9), (9, 10), (10, 11), (11, 12),
        (0, 13), (13, 14), (14, 15), (15, 16),
        (0, 17), (17, 18), (18, 19), (19, 20),
        (5, 9), (9, 13), (13, 17),
    ]

    static let tipIndices: Set<Int> = [4, 8, 12, 16, 20]

    static func color(for handIndex: Int) -> Color {
        handIndex.isMultiple(of: 2) ? .mint : .pink
    }
}

import ARHandKit
import SwiftUI

/// Demo-only rendering for ARHandKit's renderer-independent observations.
struct HandPoseOverlay: View {
    let update: ARHandVisionUpdate?
    let contentMode: ARHandImageContentMode

    private let minimumConfidence: Float = 0.25

    var body: some View {
        Canvas { context, size in
            guard let update else { return }

            let mapper = ARHandViewportMapper(
                imageSize: update.frame.cameraImageSize,
                imageOrientation: update.frame.imageOrientation,
                viewportSize: SIMD2(Float(size.width), Float(size.height)),
                contentMode: contentMode
            )

            for (index, hand) in update.hands.enumerated() {
                draw(
                    hand,
                    index: index,
                    using: mapper,
                    in: &context
                )
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func draw(
        _ hand: ARHandPoseObservation,
        index: Int,
        using mapper: ARHandViewportMapper,
        in context: inout GraphicsContext
    ) {
        let color = color(for: hand.chirality, index: index)
        var skeleton = Path()

        for connection in ARHandSkeleton.connections {
            guard let start = reliablePoint(
                connection.start,
                in: hand,
                using: mapper
            ), let end = reliablePoint(
                connection.end,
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
            with: .color(color.opacity(0.85)),
            style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round)
        )

        for joint in hand.joints.values where joint.confidence >= minimumConfidence {
            guard let point = mapper.viewportPoint(
                for: joint.normalizedLocation
            ) else {
                continue
            }

            let center = CGPoint(x: CGFloat(point.x), y: CGFloat(point.y))
            let radius: CGFloat = joint.name.isFingerTip ? 5 : 3.5
            let dot = CGRect(
                x: center.x - radius,
                y: center.y - radius,
                width: radius * 2,
                height: radius * 2
            )
            context.fill(Path(ellipseIn: dot), with: .color(color))
        }

        drawLabel(for: hand, index: index, color: color, using: mapper, in: &context)
    }

    private func reliablePoint(
        _ name: ARHandJointName,
        in hand: ARHandPoseObservation,
        using mapper: ARHandViewportMapper
    ) -> CGPoint? {
        guard let joint = hand.joints[name],
              joint.confidence >= minimumConfidence,
              let point = mapper.viewportPoint(
                for: joint.normalizedLocation
              ) else {
            return nil
        }

        return CGPoint(x: CGFloat(point.x), y: CGFloat(point.y))
    }

    private func drawLabel(
        for hand: ARHandPoseObservation,
        index: Int,
        color: Color,
        using mapper: ARHandViewportMapper,
        in context: inout GraphicsContext
    ) {
        guard let wrist = reliablePoint(.wrist, in: hand, using: mapper) else {
            return
        }

        let text = Text("\(index + 1) · \(hand.chirality.shortLabel)")
            .font(.caption2.bold())
            .foregroundColor(color)
        context.draw(
            context.resolve(text),
            at: CGPoint(x: wrist.x + 8, y: wrist.y + 8),
            anchor: .topLeading
        )
    }

    private func color(for chirality: ARHandChirality, index: Int) -> Color {
        switch chirality {
        case .left:
            .cyan
        case .right:
            .orange
        case .unknown:
            index.isMultiple(of: 2) ? .green : .purple
        }
    }
}

private extension ARHandJointName {
    var isFingerTip: Bool {
        switch self {
        case .thumbTip, .indexTip, .middleTip, .ringTip, .littleTip:
            true
        default:
            false
        }
    }
}

private extension ARHandChirality {
    var shortLabel: String {
        switch self {
        case .left:
            "Left"
        case .right:
            "Right"
        case .unknown:
            "Unknown"
        }
    }
}

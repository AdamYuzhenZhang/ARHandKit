import ImageIO
import simd

/// A line between two Vision hand landmarks.
///
/// Vision returns labeled points rather than a connected skeleton. ARHandKit
/// provides these connections as a conventional topology that renderers may
/// use or replace.
public struct ARHandSkeletonConnection: Sendable, Equatable, Hashable {
    public let start: ARHandJointName
    public let end: ARHandJointName

    public init(start: ARHandJointName, end: ARHandJointName) {
        self.start = start
        self.end = end
    }
}

/// The default line topology for drawing Vision's 21 hand landmarks.
public enum ARHandSkeleton {
    public static let connections: [ARHandSkeletonConnection] = [
        .init(start: .wrist, end: .thumbCMC),
        .init(start: .thumbCMC, end: .thumbMP),
        .init(start: .thumbMP, end: .thumbIP),
        .init(start: .thumbIP, end: .thumbTip),

        .init(start: .wrist, end: .indexMCP),
        .init(start: .indexMCP, end: .indexPIP),
        .init(start: .indexPIP, end: .indexDIP),
        .init(start: .indexDIP, end: .indexTip),

        .init(start: .wrist, end: .middleMCP),
        .init(start: .middleMCP, end: .middlePIP),
        .init(start: .middlePIP, end: .middleDIP),
        .init(start: .middleDIP, end: .middleTip),

        .init(start: .wrist, end: .ringMCP),
        .init(start: .ringMCP, end: .ringPIP),
        .init(start: .ringPIP, end: .ringDIP),
        .init(start: .ringDIP, end: .ringTip),

        .init(start: .wrist, end: .littleMCP),
        .init(start: .littleMCP, end: .littlePIP),
        .init(start: .littlePIP, end: .littleDIP),
        .init(start: .littleDIP, end: .littleTip),

        // These lines make the palm shape easier to read onscreen.
        .init(start: .indexMCP, end: .middleMCP),
        .init(start: .middleMCP, end: .ringMCP),
        .init(start: .ringMCP, end: .littleMCP),
    ]
}

/// How an oriented camera image is scaled into a viewport.
public enum ARHandImageContentMode: String, Sendable, CaseIterable {
    /// Shows the entire image and may leave unused space around it.
    case aspectFit

    /// Covers the entire viewport and may crop the image at its edges.
    case aspectFill
}

/// A lightweight rectangle in viewport coordinates.
public struct ARHandViewportRect: Sendable, Equatable {
    public let origin: SIMD2<Float>
    public let size: SIMD2<Float>

    public init(origin: SIMD2<Float>, size: SIMD2<Float>) {
        self.origin = origin
        self.size = size
    }
}

/// Converts Vision-normalized points into points suitable for a 2D renderer.
///
/// Vision reports points relative to the oriented image with a lower-left
/// origin. Most UI renderers use an upper-left origin, so this mapper also
/// flips the vertical axis. It contains no SwiftUI or RealityKit dependency.
public struct ARHandViewportMapper: Sendable {
    public let imageSize: ARHandPixelSize
    public let imageOrientation: CGImagePropertyOrientation
    public let viewportSize: SIMD2<Float>
    public let contentMode: ARHandImageContentMode

    public init(
        imageSize: ARHandPixelSize,
        imageOrientation: CGImagePropertyOrientation,
        viewportSize: SIMD2<Float>,
        contentMode: ARHandImageContentMode
    ) {
        self.imageSize = imageSize
        self.imageOrientation = imageOrientation
        self.viewportSize = viewportSize
        self.contentMode = contentMode
    }

    /// Pixel dimensions after applying the orientation supplied to Vision.
    public var orientedImageSize: SIMD2<Float> {
        switch imageOrientation {
        case .left, .leftMirrored, .right, .rightMirrored:
            SIMD2(Float(imageSize.height), Float(imageSize.width))
        default:
            SIMD2(Float(imageSize.width), Float(imageSize.height))
        }
    }

    /// The oriented image's bounds after fit/fill scaling into the viewport.
    public var renderedImageRect: ARHandViewportRect? {
        let image = orientedImageSize
        guard image.x > 0, image.y > 0,
              viewportSize.x > 0, viewportSize.y > 0 else {
            return nil
        }

        let widthScale = viewportSize.x / image.x
        let heightScale = viewportSize.y / image.y
        let scale: Float

        switch contentMode {
        case .aspectFit:
            scale = min(widthScale, heightScale)
        case .aspectFill:
            scale = max(widthScale, heightScale)
        }

        let renderedSize = image * scale
        return ARHandViewportRect(
            origin: (viewportSize - renderedSize) / 2,
            size: renderedSize
        )
    }

    /// Maps one Vision point into upper-left-origin viewport coordinates.
    public func viewportPoint(
        for normalizedLocation: SIMD2<Float>
    ) -> SIMD2<Float>? {
        guard normalizedLocation.x.isFinite,
              normalizedLocation.y.isFinite,
              let imageRect = renderedImageRect else {
            return nil
        }

        return imageRect.origin + SIMD2(
            normalizedLocation.x * imageRect.size.x,
            (1 - normalizedLocation.y) * imageRect.size.y
        )
    }
}

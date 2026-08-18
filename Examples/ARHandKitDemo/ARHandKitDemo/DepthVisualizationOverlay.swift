import ARHandKit
import CoreGraphics
import Foundation
import ImageIO
import SwiftUI

/// Demo-only color rendering for ARHandKit's renderer-independent depth data.
struct DepthVisualizationOverlay: View {
    let update: ARHandVisionUpdate?
    let mode: CameraDataMode

    var body: some View {
        if let image, let update {
            Image(
                decorative: image,
                scale: 1,
                orientation: update.frame.imageOrientation.imageOrientation
            )
            .resizable()
            .interpolation(.none)
            .aspectRatio(contentMode: .fill)
            .opacity(0.68)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    private var image: CGImage? {
        guard let depthFrame = update?.depthFrame else { return nil }

        switch mode {
        case .rgb:
            return nil
        case .depth:
            return DepthOverlayImageRenderer.depthImage(
                from: depthFrame.depthMap
            )
        case .confidence:
            guard let confidenceMap = depthFrame.confidenceMap else {
                return nil
            }
            return DepthOverlayImageRenderer.confidenceImage(
                from: confidenceMap
            )
        case .personMask:
            guard let mask = depthFrame.personSegmentationMask else {
                return nil
            }
            return DepthOverlayImageRenderer.personMaskImage(from: mask)
        }
    }
}

enum CameraDataMode: String, CaseIterable, Identifiable {
    case rgb
    case depth
    case confidence
    case personMask

    var id: Self { self }

    var title: String {
        switch self {
        case .rgb:
            "RGB"
        case .depth:
            "Depth"
        case .confidence:
            "Confidence"
        case .personMask:
            "Person"
        }
    }
}

private enum DepthOverlayImageRenderer {
    /// Matches the compact indoor range used for this Stage 2 debug view.
    private static let displayedDepthRange: ClosedRange<Float> = 0.2...3

    static func depthImage(from map: ARHandDepthMap) -> CGImage? {
        var pixels = [UInt8](repeating: 0, count: map.values.count * 4)
        let range = displayedDepthRange.upperBound
            - displayedDepthRange.lowerBound

        for (index, value) in map.values.enumerated() {
            guard value.isFinite, value > 0 else { continue }

            let normalized = min(
                max(
                    (value - displayedDepthRange.lowerBound) / range,
                    0
                ),
                1
            )
            let color = depthColor(at: normalized)
            let offset = index * 4
            pixels[offset] = color.red
            pixels[offset + 1] = color.green
            pixels[offset + 2] = color.blue
            pixels[offset + 3] = 255
        }

        return makeImage(pixels: pixels, size: map.size)
    }

    static func confidenceImage(from map: ARHandConfidenceMap) -> CGImage? {
        var pixels = [UInt8](repeating: 0, count: map.values.count * 4)

        for (index, value) in map.values.enumerated() {
            let color: RGBA

            switch ARHandDepthConfidence(rawValue: value) {
            case .low:
                color = RGBA(red: 255, green: 48, blue: 48)
            case .medium:
                color = RGBA(red: 52, green: 220, blue: 92)
            case .high:
                color = RGBA(red: 45, green: 120, blue: 255)
            case nil:
                continue
            }

            let offset = index * 4
            pixels[offset] = color.red
            pixels[offset + 1] = color.green
            pixels[offset + 2] = color.blue
            pixels[offset + 3] = 255
        }

        return makeImage(pixels: pixels, size: map.size)
    }

    static func personMaskImage(from mask: ARHandSegmentationMask) -> CGImage? {
        var pixels = [UInt8](repeating: 0, count: mask.values.count * 4)
        for (index, value) in mask.values.enumerated() where value >= 128 {
            let offset = index * 4
            pixels[offset] = 45
            pixels[offset + 1] = 225
            pixels[offset + 2] = 130
            pixels[offset + 3] = 255
        }
        return makeImage(pixels: pixels, size: mask.size)
    }

    private static func depthColor(at value: Float) -> RGBA {
        let stops = [
            RGBA(red: 35, green: 45, blue: 255),
            RGBA(red: 0, green: 210, blue: 255),
            RGBA(red: 20, green: 230, blue: 100),
            RGBA(red: 255, green: 220, blue: 35),
            RGBA(red: 255, green: 45, blue: 35),
        ]
        let scaled = value * Float(stops.count - 1)
        let lowerIndex = min(Int(scaled), stops.count - 2)
        return stops[lowerIndex].interpolated(
            to: stops[lowerIndex + 1],
            amount: scaled - Float(lowerIndex)
        )
    }

    private static func makeImage(
        pixels: [UInt8],
        size: ARHandPixelSize
    ) -> CGImage? {
        guard size.width > 0, size.height > 0,
              let provider = CGDataProvider(
                data: Data(pixels) as CFData
              ) else {
            return nil
        }

        return CGImage(
            width: size.width,
            height: size.height,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: size.width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo(
                rawValue: CGImageAlphaInfo.premultipliedLast.rawValue
            ),
            provider: provider,
            decode: nil,
            shouldInterpolate: false,
            intent: .defaultIntent
        )
    }
}

private struct RGBA {
    let red: UInt8
    let green: UInt8
    let blue: UInt8

    func interpolated(to other: RGBA, amount: Float) -> RGBA {
        RGBA(
            red: channel(red, other.red, amount: amount),
            green: channel(green, other.green, amount: amount),
            blue: channel(blue, other.blue, amount: amount)
        )
    }

    private func channel(
        _ start: UInt8,
        _ end: UInt8,
        amount: Float
    ) -> UInt8 {
        UInt8(Float(start) + ((Float(end) - Float(start)) * amount))
    }
}

private extension CGImagePropertyOrientation {
    var imageOrientation: Image.Orientation {
        switch self {
        case .up:
            .up
        case .upMirrored:
            .upMirrored
        case .down:
            .down
        case .downMirrored:
            .downMirrored
        case .left:
            .left
        case .leftMirrored:
            .leftMirrored
        case .right:
            .right
        case .rightMirrored:
            .rightMirrored
        }
    }
}

import ARKit
import CoreVideo
import Foundation
import ImageIO

/// Package-owned camera metadata and depth buffers copied from one `ARFrame`.
///
/// A snapshot can outlive the host-owned AR frame, making it suitable for
/// matching asynchronous landmark results back to the exact depth and camera
/// transform that produced their source image.
public struct ARHandFrameSnapshot: Sendable {
    public let metadata: ARHandFrameMetadata
    public let depthFrame: ARHandDepthFrame?

    public init(
        metadata: ARHandFrameMetadata,
        depthFrame: ARHandDepthFrame?
    ) {
        self.metadata = metadata
        self.depthFrame = depthFrame
    }

    public init(
        frame: ARFrame,
        orientation: CGImagePropertyOrientation,
        depthSource: ARHandDepthSource
    ) {
        let depthData = Self.depthData(from: frame, source: depthSource)
        let segmentationMask = depthSource.requiresSeparatePersonSegmentationMask
            ? frame.segmentationBuffer.flatMap(Self.copySegmentationMask)
            : nil

        depthFrame = depthData.flatMap {
            Self.makeDepthFrame(
                from: $0,
                source: depthSource,
                segmentationMask: segmentationMask
            )
        }
        metadata = ARHandFrameMetadata(
            timestamp: frame.timestamp,
            cameraImageSize: ARHandPixelSize(
                width: CVPixelBufferGetWidth(frame.capturedImage),
                height: CVPixelBufferGetHeight(frame.capturedImage)
            ),
            imageOrientation: orientation,
            cameraTransform: frame.camera.transform,
            cameraIntrinsics: frame.camera.intrinsics,
            cameraTrackingState: ARHandCameraTrackingState(
                frame.camera.trackingState
            ),
            depth: depthData.map {
                Self.makeDepthMetadata(
                    from: $0,
                    source: depthSource,
                    segmentationMask: segmentationMask
                )
            }
        )
    }

    private static func depthData(
        from frame: ARFrame,
        source: ARHandDepthSource
    ) -> SelectedDepthData? {
        switch source {
        case .sceneDepth:
            frame.sceneDepth.map(SelectedDepthData.init)
        case .smoothedSceneDepth:
            frame.smoothedSceneDepth.map(SelectedDepthData.init)
        case .personSegmentationWithDepth:
            frame.estimatedDepthData.map {
                SelectedDepthData(depthMap: $0, confidenceMap: nil)
            }
        }
    }

    private static func makeDepthMetadata(
        from depthData: SelectedDepthData,
        source: ARHandDepthSource,
        segmentationMask: ARHandSegmentationMask?
    ) -> ARHandDepthMetadata {
        ARHandDepthMetadata(
            source: source,
            depthMapSize: ARHandPixelSize(
                width: CVPixelBufferGetWidth(depthData.depthMap),
                height: CVPixelBufferGetHeight(depthData.depthMap)
            ),
            confidenceMapSize: depthData.confidenceMap.map {
                ARHandPixelSize(
                    width: CVPixelBufferGetWidth($0),
                    height: CVPixelBufferGetHeight($0)
                )
            },
            personSegmentationMaskSize: segmentationMask?.size
        )
    }

    private static func makeDepthFrame(
        from depthData: SelectedDepthData,
        source: ARHandDepthSource,
        segmentationMask: ARHandSegmentationMask?
    ) -> ARHandDepthFrame? {
        guard let depthMap = copyDepthMap(depthData.depthMap) else {
            return nil
        }

        return ARHandDepthFrame(
            source: source,
            depthMap: depthMap,
            confidenceMap: depthData.confidenceMap.flatMap(copyConfidenceMap),
            personSegmentationMask: segmentationMask
        )
    }

    private struct SelectedDepthData {
        let depthMap: CVPixelBuffer
        let confidenceMap: CVPixelBuffer?

        init(depthMap: CVPixelBuffer, confidenceMap: CVPixelBuffer?) {
            self.depthMap = depthMap
            self.confidenceMap = confidenceMap
        }

        init(_ depthData: ARDepthData) {
            depthMap = depthData.depthMap
            confidenceMap = depthData.confidenceMap
        }
    }

    private static func copyDepthMap(
        _ pixelBuffer: CVPixelBuffer
    ) -> ARHandDepthMap? {
        guard CVPixelBufferGetPixelFormatType(pixelBuffer)
                == kCVPixelFormatType_DepthFloat32,
              CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly)
                == kCVReturnSuccess else {
            return nil
        }
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }

        let width = CVPixelBufferGetWidth(pixelBuffer)
        let height = CVPixelBufferGetHeight(pixelBuffer)
        let sourceBytesPerRow = CVPixelBufferGetBytesPerRow(pixelBuffer)
        let destinationBytesPerRow = width * MemoryLayout<Float>.stride

        guard sourceBytesPerRow >= destinationBytesPerRow,
              let source = CVPixelBufferGetBaseAddress(pixelBuffer) else {
            return nil
        }

        var values = [Float](repeating: .nan, count: width * height)
        values.withUnsafeMutableBytes { destination in
            guard let destinationBase = destination.baseAddress else { return }

            for row in 0..<height {
                destinationBase
                    .advanced(by: row * destinationBytesPerRow)
                    .copyMemory(
                        from: source.advanced(by: row * sourceBytesPerRow),
                        byteCount: destinationBytesPerRow
                    )
            }
        }

        return ARHandDepthMap(
            size: ARHandPixelSize(width: width, height: height),
            values: values
        )
    }

    private static func copyConfidenceMap(
        _ pixelBuffer: CVPixelBuffer
    ) -> ARHandConfidenceMap? {
        guard let copy = copyOneComponent8(pixelBuffer) else { return nil }
        return ARHandConfidenceMap(size: copy.size, values: copy.values)
    }

    private static func copySegmentationMask(
        _ pixelBuffer: CVPixelBuffer
    ) -> ARHandSegmentationMask? {
        guard let copy = copyOneComponent8(pixelBuffer) else { return nil }
        return ARHandSegmentationMask(size: copy.size, values: copy.values)
    }

    private static func copyOneComponent8(
        _ pixelBuffer: CVPixelBuffer
    ) -> (size: ARHandPixelSize, values: [UInt8])? {
        guard CVPixelBufferGetPixelFormatType(pixelBuffer)
                == kCVPixelFormatType_OneComponent8,
              CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly)
                == kCVReturnSuccess else {
            return nil
        }
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }

        let width = CVPixelBufferGetWidth(pixelBuffer)
        let height = CVPixelBufferGetHeight(pixelBuffer)
        let sourceBytesPerRow = CVPixelBufferGetBytesPerRow(pixelBuffer)
        guard sourceBytesPerRow >= width,
              let source = CVPixelBufferGetBaseAddress(pixelBuffer) else {
            return nil
        }

        var values = [UInt8](repeating: 0, count: width * height)
        values.withUnsafeMutableBytes { destination in
            guard let destinationBase = destination.baseAddress else { return }
            for row in 0..<height {
                destinationBase
                    .advanced(by: row * width)
                    .copyMemory(
                        from: source.advanced(by: row * sourceBytesPerRow),
                        byteCount: width
                    )
            }
        }
        return (ARHandPixelSize(width: width, height: height), values)
    }
}

private extension ARHandCameraTrackingState {
    init(_ trackingState: ARCamera.TrackingState) {
        switch trackingState {
        case .normal:
            self = .normal
        case .notAvailable:
            self = .unavailable
        case .limited(let reason):
            self = .limited(ARHandCameraTrackingLimitation(reason))
        }
    }
}

private extension ARHandCameraTrackingLimitation {
    init(_ reason: ARCamera.TrackingState.Reason) {
        switch reason {
        case .initializing:
            self = .initializing
        case .excessiveMotion:
            self = .excessiveMotion
        case .insufficientFeatures:
            self = .insufficientFeatures
        case .relocalizing:
            self = .relocalizing
        @unknown default:
            self = .unknown
        }
    }
}

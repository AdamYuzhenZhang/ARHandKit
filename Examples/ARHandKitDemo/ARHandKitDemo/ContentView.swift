import ARHandKit
import Foundation
import ImageIO
import SwiftUI
import simd

struct ContentView: View {
    @State private var depthSource: ARHandDepthSource =
        .personSegmentationWithDepth

    var body: some View {
        DemoContentView(depthSource: $depthSource)
            // The package configuration and providers are intentionally
            // immutable. Recreate this demo experience when its depth source
            // changes so the session and frame consumer stay in sync.
            .id(depthSource)
    }
}

private struct DemoContentView: View {
    @Binding private var depthSource: ARHandDepthSource
    @StateObject private var model: DemoModel
    @State private var previewMode: CameraPreviewMode = .fit
    @State private var cameraDataMode: CameraDataMode = .rgb
    @State private var trackingDisplayMode: TrackingDisplayMode = .both
    @State private var showsHandOcclusion = false
    @State private var showsMediaPipeWorldInset = true
    @State private var showsDiagnostics = false

    init(depthSource: Binding<ARHandDepthSource>) {
        _depthSource = depthSource
        _model = StateObject(
            wrappedValue: DemoModel(
                configuration: .init(
                    maximumHandCount: 2,
                    depthSource: depthSource.wrappedValue
                )
            )
        )
    }

    var body: some View {
        GeometryReader { geometry in
            let previewFrame = previewFrame(in: geometry.size)

            ZStack {
                Color.black
                    .ignoresSafeArea()

                cameraPreview
                    .frame(
                        width: previewFrame.width,
                        height: previewFrame.height
                    )
                    .clipShape(
                        RoundedRectangle(
                            cornerRadius: previewMode == .fit ? 22 : 0
                        )
                    )
                    .overlay {
                        RoundedRectangle(
                            cornerRadius: previewMode == .fit ? 22 : 0
                        )
                        .strokeBorder(
                            .white.opacity(previewMode == .fit ? 0.2 : 0),
                            lineWidth: 1
                        )
                    }
                    .position(x: previewFrame.midX, y: previewFrame.midY)
                    .animation(.easeInOut(duration: 0.25), value: previewMode)

                VStack(spacing: 12) {
                    header
                    previewControls
                    Spacer()
                    diagnosticsPanel
                }
                .padding()
            }
        }
        .preferredColorScheme(.dark)
    }

    private var cameraPreview: some View {
        ZStack {
            ARCameraView(
                model: model,
                trackingBackend: model.trackingBackend,
                spatialHands: spatialHands,
                showsSpatialSkeleton: model.trackingBackend == .mediaPipe
                    || trackingDisplayMode.shows3D,
                showsHandOcclusion: showsHandOcclusion
            )
            if model.trackingBackend == .vision {
                DepthVisualizationOverlay(
                    update: model.latestUpdate,
                    mode: cameraDataMode
                )
                if trackingDisplayMode.shows2D {
                    HandPoseOverlay(
                        update: model.latestUpdate,
                        contentMode: .aspectFill
                    )
                }
            } else {
                MediaPipeHandOverlay(
                    frame: model.latestMediaPipeFrame,
                    contentMode: .aspectFill
                )

                if showsMediaPipeWorldInset {
                    VStack {
                        Spacer()
                        HStack {
                            Spacer()
                            MediaPipeWorldHandInset(
                                frame: model.latestMediaPipeFrame
                            )
                        }
                    }
                    .padding(.trailing, 10)
                    .padding(.bottom, showsDiagnostics ? 330 : 74)
                    .animation(
                        .easeInOut(duration: 0.2),
                        value: showsDiagnostics
                    )
                }
            }
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: "hand.raised.fill")
                .font(.title2)

            VStack(alignment: .leading, spacing: 2) {
                Text(headerTitle)
                    .font(.headline)
                Text(headerSubtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Label(headerStatusTitle, systemImage: sessionSymbol)
                .font(.caption.weight(.semibold))
                .foregroundStyle(sessionColor)
        }
        .padding(14)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18))
    }

    private var previewControls: some View {
        VStack(spacing: 10) {
            Picker("Tracker", selection: $model.trackingBackend) {
                ForEach(ARHandTrackingBackend.allCases) { backend in
                    Text(backend.title).tag(backend)
                }
            }
            .pickerStyle(.segmented)

            Picker("Depth source", selection: depthSourceSelection) {
                ForEach(ARHandDepthSource.allCases, id: \.self) { source in
                    Text(source.demoTitle)
                        .tag(source)
                        .disabled(!model.support.supports(source))
                }
            }
            .pickerStyle(.segmented)

            if model.trackingBackend == .vision {
                Picker("Camera data", selection: $cameraDataMode) {
                    ForEach(availableCameraDataModes) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .pickerStyle(.segmented)

                Picker("Tracking display", selection: $trackingDisplayMode) {
                    ForEach(TrackingDisplayMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .pickerStyle(.segmented)

                if trackingDisplayMode.shows3D {
                    Toggle(isOn: $showsHandOcclusion) {
                        Label("Hand occlusion", systemImage: "hand.raised")
                            .font(.caption.weight(.semibold))
                    }
                    .tint(.blue)
                }
            } else {
                Toggle(isOn: $showsMediaPipeWorldInset) {
                    Label("Local 3D side view", systemImage: "cube.transparent")
                        .font(.caption.weight(.semibold))
                }
                .tint(.mint)
            }

            HStack(spacing: 12) {
                Picker("Camera preview", selection: $previewMode) {
                    ForEach(CameraPreviewMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .pickerStyle(.segmented)

                Text("Up to \(model.configuration.maximumHandCount) hands")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .fixedSize()
            }

            if model.trackingBackend == .vision {
                visualizationLegend
            } else {
                VStack(spacing: 2) {
                    Text("White rings: valid stencil depth")
                    Text(
                        "3D crosses: green ≈ depth · cyan deeper · red closer"
                    )
                }
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(10)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
    }

    private var availableCameraDataModes: [CameraDataMode] {
        CameraDataMode.allCases.filter {
            switch $0 {
            case .confidence:
                model.configuration.depthSource.providesConfidenceMap
            case .personMask:
                model.configuration.depthSource
                    != .personSegmentationWithDepth
            case .rgb, .depth:
                true
            }
        }
    }

    private var depthSourceSelection: Binding<ARHandDepthSource> {
        Binding(
            get: { depthSource },
            set: { source in
                if cameraDataMode == .confidence,
                   !source.providesConfidenceMap {
                    cameraDataMode = .depth
                }
                if cameraDataMode == .personMask,
                   source == .personSegmentationWithDepth {
                    cameraDataMode = .depth
                }
                depthSource = source
            }
        )
    }

    @ViewBuilder
    private var visualizationLegend: some View {
        switch cameraDataMode {
        case .rgb:
            Text(
                "3D: person-masked \(model.configuration.depthSource.displayName)"
            )
                .font(.caption2)
                .foregroundStyle(.secondary)
        case .depth:
            HStack(spacing: 8) {
                Text("0.2 m")
                LinearGradient(
                    colors: [.blue, .cyan, .green, .yellow, .red],
                    startPoint: .leading,
                    endPoint: .trailing
                )
                .frame(height: 6)
                .clipShape(Capsule())
                Text("3 m")
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
        case .confidence:
            HStack(spacing: 12) {
                confidenceLegendItem("Low", color: .red)
                confidenceLegendItem("Medium", color: .green)
                confidenceLegendItem("High", color: .blue)
            }
        case .personMask:
            Text("Green pixels are classified as a person by ARKit")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    private func confidenceLegendItem(
        _ title: String,
        color: Color
    ) -> some View {
        Label {
            Text(title)
        } icon: {
            Circle()
                .fill(color)
                .frame(width: 7, height: 7)
        }
        .font(.caption2)
        .foregroundStyle(.secondary)
    }

    private var diagnosticsPanel: some View {
        DisclosureGroup(isExpanded: $showsDiagnostics) {
            ScrollView {
                diagnosticDetails
            }
            .frame(maxHeight: 300)
            .padding(.top, 10)
        } label: {
            Label("Details", systemImage: "info.circle")
                .font(.callout.weight(.semibold))
        }
        .tint(.primary)
        .padding(14)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18))
        .animation(.easeInOut(duration: 0.2), value: showsDiagnostics)
    }

    private var diagnosticDetails: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let message = model.sessionState.message {
                Text(message)
                    .font(.callout)
                    .foregroundStyle(.orange)
            }

            if model.trackingBackend == .mediaPipe,
               let message = model.mediaPipeState.message {
                Text(message)
                    .font(.callout)
                    .foregroundStyle(.orange)
            }

            if model.trackingBackend == .mediaPipe {
                mediaPipeDiagnosticDetails
            } else {
                arHandKitDiagnosticDetails
            }
        }
    }

    private var arHandKitDiagnosticDetails: some View {
        Group {

            DiagnosticRow(
                title: "World tracking",
                value: availability(model.support.supportsWorldTracking)
            )
            DiagnosticRow(
                title: "LiDAR scene depth",
                value: availability(model.support.supportsSceneDepth)
            )
            DiagnosticRow(
                title: "Smoothed depth",
                value: availability(model.support.supportsSmoothedSceneDepth)
            )
            DiagnosticRow(
                title: "Person segmentation with depth",
                value: availability(
                    model.support.supportsPersonSegmentationWithDepth
                )
            )
            DiagnosticRow(
                title: "Person segmentation",
                value: availability(model.support.supportsPersonSegmentation)
            )

            Divider()

            if let update = model.latestUpdate {
                DiagnosticRow(
                    title: "Camera tracking",
                    value: cameraTrackingDescription(
                        update.frame.cameraTrackingState
                    )
                )
                DiagnosticRow(
                    title: "Camera image",
                    value: sizeDescription(update.frame.cameraImageSize)
                )
                DiagnosticRow(
                    title: "Camera position",
                    value: cameraPositionDescription(update.frame.cameraTransform)
                )
                DiagnosticRow(
                    title: "Focal length",
                    value: focalLengthDescription(update.frame.cameraIntrinsics)
                )
                DiagnosticRow(
                    title: "Depth map",
                    value: update.frame.depth.map {
                        "\($0.source.displayName) · "
                            + sizeDescription($0.depthMapSize)
                    } ?? "Waiting"
                )
                DiagnosticRow(
                    title: "Depth confidence",
                    value: update.frame.depth?.confidenceMapSize.map(
                        sizeDescription
                    ) ?? "Unavailable"
                )
                DiagnosticRow(
                    title: "Person mask",
                    value: personMaskDescription(
                        source: update.frame.depth?.source,
                        size: update.frame.depth?.personSegmentationMaskSize,
                        unavailable: "Waiting"
                    )
                )
                DiagnosticRow(
                    title: "Vision",
                    value: detectionDescription(update.detectionState)
                )
                DiagnosticRow(
                    title: "Landmarks",
                    value: landmarkDescription(update.hands)
                )
                DiagnosticRow(
                    title: "Stencil-projected joints",
                    value: projectedJointDescription(update.projectedHands)
                )
                DiagnosticRow(
                    title: "Vision time",
                    value: String(
                        format: "%.1f ms",
                        update.visionProcessingDuration * 1_000
                    )
                )
                DiagnosticRow(
                    title: "Frames skipped",
                    value: "\(update.droppedFrameCount)"
                )
                DiagnosticRow(
                    title: "AR timestamp",
                    value: String(format: "%.2f s", update.frame.timestamp)
                )
            } else {
                Text(
                    "Point the rear camera at a hand to verify Vision. "
                        + "Select a depth source supported by this device."
                )
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var mediaPipeDiagnosticDetails: some View {
        Group {
            DiagnosticRow(
                title: "MediaPipe task",
                value: model.mediaPipeState.title
            )
            DiagnosticRow(
                title: "Input",
                value: "MediaPipe RGB + synchronized AR depth"
            )
            DiagnosticRow(
                title: "Maximum hands",
                value: "\(model.configuration.maximumHandCount)"
            )

            Divider()

            if let frame = model.latestMediaPipeFrame {
                let synchronization = frame.synchronization
                let source = synchronization.sourceFrame

                DiagnosticRow(
                    title: "Camera image",
                    value: sizeDescription(frame.imageSize)
                )
                DiagnosticRow(
                    title: "Hands",
                    value: "\(frame.hands.count)"
                )
                DiagnosticRow(
                    title: "Handedness",
                    value: mediaPipeHandednessDescription(frame.hands)
                )
                DiagnosticRow(
                    title: "Image landmarks",
                    value: mediaPipeLandmarkDescription(
                        frame.hands,
                        keyPath: \.imageLandmarks
                    )
                )
                DiagnosticRow(
                    title: "Local 3D landmarks",
                    value: mediaPipeLandmarkDescription(
                        frame.hands,
                        keyPath: \.worldLandmarks
                    )
                )
                DiagnosticRow(
                    title: "Matched AR frame",
                    value: synchronization.matchedExactTimestamp
                        ? "Exact timestamp"
                        : "Pending-frame fallback"
                )
                DiagnosticRow(
                    title: "Frame sequence",
                    value: "#\(synchronization.sourceFrameSequence) → "
                        + "#\(synchronization.deliveryFrameSequence)"
                )
                DiagnosticRow(
                    title: "Delivery lag",
                    value: "\(synchronization.delayedFrameCount) frames · "
                        + String(
                            format: "%.1f ms",
                            synchronization.delayedTime * 1_000
                        )
                )
                DiagnosticRow(
                    title: "Inference round trip",
                    value: String(
                        format: "%.1f ms",
                        frame.inferenceDuration * 1_000
                    )
                )
                DiagnosticRow(
                    title: "Depth map",
                    value: source.depthFrame.map {
                        "\($0.source.displayName) · "
                            + sizeDescription($0.depthMap.size)
                    } ?? "Unavailable"
                )
                DiagnosticRow(
                    title: "Person mask",
                    value: personMaskDescription(
                        source: source.depthFrame?.source,
                        size: source.depthFrame?.personSegmentationMask?.size,
                        unavailable: "Unavailable"
                    )
                )
                DiagnosticRow(
                    title: "Stencil samples",
                    value: mediaPipeStencilDescription(frame)
                )
                DiagnosticRow(
                    title: "Alignment method",
                    value: "Reprojection"
                )
                DiagnosticRow(
                    title: "Aligned hands",
                    value: "\(frame.alignedHands.compactMap { $0 }.count)"
                        + " / \(frame.hands.count)"
                )
                DiagnosticRow(
                    title: "Fit quality",
                    value: mediaPipeFitDescription(frame)
                )
                DiagnosticRow(
                    title: "Scale",
                    value: mediaPipeScaleDescription(frame)
                )
                DiagnosticRow(
                    title: "Depth agreement (±15 mm)",
                    value: mediaPipeDepthAgreementDescription(frame)
                )
                DiagnosticRow(
                    title: "Signed depth difference",
                    value: mediaPipeDepthDifferenceDescription(frame)
                )
                DiagnosticRow(
                    title: "Closest stencil joint",
                    value: mediaPipeClosestJointDescription(frame)
                )
                DiagnosticRow(
                    title: "Closest-anchor scale",
                    value: mediaPipeClosestAnchorScaleDescription(frame)
                )
                DiagnosticRow(
                    title: "World hand center",
                    value: mediaPipeWorldCenterDescription(frame)
                )
                DiagnosticRow(
                    title: "Source timestamp",
                    value: String(
                        format: "%.3f s",
                        source.metadata.timestamp
                    )
                )

                Text(
                    "The inset shows MediaPipe's predicted hand-local "
                        + "coordinates. Reprojection fits them to the 2D "
                        + "landmarks and uses stencil depth for metric scale."
                )
                .font(.caption2)
                .foregroundStyle(.secondary)
            } else {
                Text("Point the rear camera at one or two hands.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var headerTitle: String {
        switch model.trackingBackend {
        case .vision:
            "ARHandKit — Stage 3"
        case .mediaPipe:
            "MediaPipe — Evaluation"
        }
    }

    private var headerSubtitle: String {
        switch model.trackingBackend {
        case .vision:
            "3D hand joints from \(model.configuration.depthSource.displayName)"
        case .mediaPipe:
            "MediaPipe + \(model.configuration.depthSource.displayName)"
        }
    }

    private var sessionSymbol: String {
        if model.trackingBackend == .mediaPipe,
           model.sessionState == .running {
            switch model.mediaPipeState {
            case .tracking:
                return "checkmark.circle.fill"
            case .ready:
                return "clock.fill"
            case .unavailable, .failed:
                return "exclamationmark.triangle.fill"
            }
        }

        switch model.sessionState {
        case .running:
            return "checkmark.circle.fill"
        case .preparing, .interrupted:
            return "clock.fill"
        case .unsupported, .failed:
            return "exclamationmark.triangle.fill"
        }
    }

    private var headerStatusTitle: String {
        if model.trackingBackend == .mediaPipe,
           model.sessionState == .running {
            return model.mediaPipeState.title
        }
        return model.sessionState.title
    }

    private var sessionColor: Color {
        if model.trackingBackend == .mediaPipe,
           model.sessionState == .running {
            switch model.mediaPipeState {
            case .tracking:
                return .green
            case .ready:
                return .yellow
            case .unavailable, .failed:
                return .orange
            }
        }

        switch model.sessionState {
        case .running:
            return .green
        case .preparing, .interrupted:
            return .yellow
        case .unsupported, .failed:
            return .orange
        }
    }

    private func availability(_ isAvailable: Bool) -> String {
        isAvailable ? "Available" : "Unavailable"
    }

    private func sizeDescription(_ size: ARHandPixelSize) -> String {
        "\(size.width) × \(size.height)"
    }

    private func personMaskDescription(
        source: ARHandDepthSource?,
        size: ARHandPixelSize?,
        unavailable: String
    ) -> String {
        guard let source else { return unavailable }
        if source == .personSegmentationWithDepth {
            return "Built into person depth"
        }
        return size.map(sizeDescription) ?? unavailable
    }

    private func cameraPositionDescription(_ transform: simd_float4x4) -> String {
        let position = transform.columns.3
        return String(
            format: "%.2f, %.2f, %.2f m",
            position.x,
            position.y,
            position.z
        )
    }

    private func focalLengthDescription(_ intrinsics: simd_float3x3) -> String {
        String(
            format: "fx %.0f · fy %.0f px",
            intrinsics.columns.0.x,
            intrinsics.columns.1.y
        )
    }

    private func detectionDescription(_ state: ARHandDetectionState) -> String {
        switch state {
        case .detected(let handCount):
            "Detected \(handCount) hand\(handCount == 1 ? "" : "s")"
        case .noHandDetected:
            "No hand"
        case .failed(let message):
            "Error: \(message)"
        }
    }

    private func landmarkDescription(_ hands: [ARHandPoseObservation]) -> String {
        guard !hands.isEmpty else { return "—" }

        return hands.enumerated().map { index, hand in
            "\(index + 1): \(hand.joints.count) · \(hand.chirality.rawValue)"
        }
        .joined(separator: "  |  ")
    }

    private func projectedJointDescription(_ hands: [ARHandPose3D]) -> String {
        guard !hands.isEmpty else { return "—" }

        return hands.enumerated().map { index, hand in
            "\(index + 1): \(hand.joints.count) / 21"
        }
        .joined(separator: "  |  ")
    }

    private func mediaPipeHandednessDescription(
        _ hands: [MediaPipeHandObservation]
    ) -> String {
        guard !hands.isEmpty else { return "—" }
        return hands.map { hand in
            let confidence = Int((hand.handednessConfidence * 100).rounded())
            return "\(hand.handedness) \(confidence)%"
        }
        .joined(separator: "  |  ")
    }

    private func mediaPipeLandmarkDescription<Landmark>(
        _ hands: [MediaPipeHandObservation],
        keyPath: KeyPath<MediaPipeHandObservation, [Landmark]>
    ) -> String {
        guard !hands.isEmpty else { return "—" }
        return hands.enumerated().map { index, hand in
            "\(index + 1): \(hand[keyPath: keyPath].count)"
        }
        .joined(separator: "  |  ")
    }

    private func mediaPipeStencilDescription(
        _ frame: MediaPipeHandFrame
    ) -> String {
        guard !frame.humanStencilSamples.isEmpty else { return "—" }

        return frame.humanStencilSamples.enumerated().map { index, samples in
            let valid = samples.compactMap { $0 }
            guard let minimum = valid.map(\.depthInMeters).min(),
                  let maximum = valid.map(\.depthInMeters).max() else {
                return "\(index + 1): 0 / \(samples.count)"
            }
            return String(
                format: "%d: %d / %d · %.2f–%.2f m",
                index + 1,
                valid.count,
                samples.count,
                minimum,
                maximum
            )
        }
        .joined(separator: "  |  ")
    }

    private func mediaPipeFitDescription(
        _ frame: MediaPipeHandFrame
    ) -> String {
        let descriptions = frame.alignedHands.enumerated().compactMap {
            index, hand -> String? in
            guard let hand else { return nil }
            let fit = hand.fit
            let depth = fit.rootMeanSquareDepthErrorInMeters.map {
                String(format: " · %.1f mm depth", $0 * 1_000)
            } ?? ""
            return String(
                format: "%d: %d/%d · %.1f px RMS · %.1f px median",
                index + 1,
                fit.reprojectionInlierCount,
                fit.correspondenceCount,
                fit.rootMeanSquareReprojectionErrorInPixels,
                fit.medianReprojectionErrorInPixels
            ) + depth
        }
        return descriptions.isEmpty ? "Unavailable" : descriptions.joined(
            separator: "  |  "
        )
    }

    private func mediaPipeScaleDescription(
        _ frame: MediaPipeHandFrame
    ) -> String {
        let descriptions = frame.alignedHands.enumerated().compactMap {
            index, hand -> String? in
            guard let hand else { return nil }
            return String(
                format: "%d: %.3f×",
                index + 1,
                hand.fit.transform.scale
            )
        }
        return descriptions.isEmpty ? "—" : descriptions.joined(separator: "  |  ")
    }

    private func mediaPipeDepthAgreementDescription(
        _ frame: MediaPipeHandFrame
    ) -> String {
        let descriptions = frame.alignedHands.enumerated().compactMap { index, hand -> String? in
            guard let hand else { return nil }
            let agreements = depthAgreements(for: hand)
            let similar = agreements.filter { $0.agreement.relation == .similar }
                .count
            let deeper = agreements.filter { $0.agreement.relation == .deeper }
                .count
            let closer = agreements.filter { $0.agreement.relation == .closer }
                .count
            return "\(index + 1): \(similar) similar · \(deeper) deeper · "
                + "\(closer) closer"
        }
        return descriptions.isEmpty ? "Unavailable" : descriptions.joined(
            separator: "  |  "
        )
    }

    private func mediaPipeDepthDifferenceDescription(
        _ frame: MediaPipeHandFrame
    ) -> String {
        let descriptions = frame.alignedHands.enumerated().compactMap { index, hand -> String? in
            guard let hand else { return nil }
            let differences = depthAgreements(for: hand).map {
                $0.agreement.signedDifferenceInMeters * 1_000
            }.sorted()
            guard let minimum = differences.first,
                  let maximum = differences.last else {
                return "\(index + 1): —"
            }
            let middle = differences.count / 2
            let median = differences.count.isMultiple(of: 2)
                ? (differences[middle - 1] + differences[middle]) / 2
                : differences[middle]
            return String(
                format: "%d: median %+.1f mm · %+.1f…%+.1f mm",
                index + 1,
                median,
                minimum,
                maximum
            )
        }
        return descriptions.isEmpty ? "—" : descriptions.joined(separator: "  |  ")
    }

    private func mediaPipeClosestJointDescription(
        _ frame: MediaPipeHandFrame
    ) -> String {
        let descriptions = frame.alignedHands.enumerated().compactMap { index, hand -> String? in
            guard let hand,
                  let closest = depthAgreements(for: hand).min(by: {
                      $0.agreement.measuredDepthInMeters
                          < $1.agreement.measuredDepthInMeters
                  }) else {
                return nil
            }
            return String(
                format: "%d: %@ · predicted %.3f m · stencil %.3f m",
                index + 1,
                closest.joint.name.rawValue,
                closest.agreement.predictedDepthInMeters,
                closest.agreement.measuredDepthInMeters
            )
        }
        return descriptions.isEmpty ? "—" : descriptions.joined(separator: "  |  ")
    }

    private func mediaPipeClosestAnchorScaleDescription(
        _ frame: MediaPipeHandFrame
    ) -> String {
        let descriptions = frame.alignedHands.enumerated().compactMap { index, hand -> String? in
            guard let hand,
                  let closest = depthAgreements(for: hand).min(by: {
                      $0.agreement.measuredDepthInMeters
                          < $1.agreement.measuredDepthInMeters
                  }), closest.agreement.predictedDepthInMeters > 0 else {
                return nil
            }
            let currentScale = hand.fit.transform.scale
            let suggestedScale = currentScale
                * closest.agreement.measuredDepthInMeters
                / closest.agreement.predictedDepthInMeters
            return String(
                format: "%d: %.3f× from %@ · current %.3f×",
                index + 1,
                suggestedScale,
                closest.joint.name.rawValue,
                currentScale
            )
        }
        return descriptions.isEmpty ? "—" : descriptions.joined(
            separator: "  |  "
        )
    }

    private func depthAgreements(
        for hand: MediaPipeAlignedHand
    ) -> [(joint: MediaPipeAlignedJoint, agreement: MediaPipeDepthAgreement)] {
        hand.joints.values.compactMap { joint in
            joint.depthAgreement().map { (joint, $0) }
        }.sorted { $0.joint.landmarkIndex < $1.joint.landmarkIndex }
    }

    private func mediaPipeWorldCenterDescription(
        _ frame: MediaPipeHandFrame
    ) -> String {
        let descriptions = frame.alignedHands.enumerated().compactMap {
            index, hand -> String? in
            guard let hand else { return nil }
            let center = hand.worldFromLocalTransform.columns.3
            return String(
                format: "%d: (%.2f, %.2f, %.2f) m",
                index + 1,
                center.x,
                center.y,
                center.z
            )
        }
        return descriptions.isEmpty ? "—" : descriptions.joined(separator: "  |  ")
    }

    private var spatialHands: [SpatialHandPose] {
        (model.latestTrackingResult?.hands ?? []).map(SpatialHandPose.init)
    }

    private func cameraTrackingDescription(_ state: ARHandCameraTrackingState) -> String {
        switch state {
        case .normal:
            "Normal"
        case .unavailable:
            "Unavailable"
        case .limited(let reason):
            "Limited · \(reason.rawValue)"
        }
    }

    private func previewFrame(in containerSize: CGSize) -> CGRect {
        guard previewMode == .fit else {
            return CGRect(origin: .zero, size: containerSize)
        }

        let availableSize = CGSize(
            width: max(containerSize.width - 24, 1),
            height: max(containerSize.height - 24, 1)
        )
        let imageSize: ARHandPixelSize
        let orientation: CGImagePropertyOrientation
        switch model.trackingBackend {
        case .vision:
            imageSize = model.latestUpdate?.frame.cameraImageSize
                ?? ARHandPixelSize(width: 3, height: 4)
            orientation = model.latestUpdate?.frame.imageOrientation ?? .up
        case .mediaPipe:
            imageSize = model.latestMediaPipeFrame?.imageSize
                ?? ARHandPixelSize(width: 3, height: 4)
            orientation = model.latestMediaPipeFrame?.imageOrientation ?? .up
        }
        let mapper = ARHandViewportMapper(
            imageSize: imageSize,
            imageOrientation: orientation,
            viewportSize: SIMD2(
                Float(availableSize.width),
                Float(availableSize.height)
            ),
            contentMode: .aspectFit
        )
        let fittedSize = mapper.renderedImageRect?.size
            ?? SIMD2(Float(availableSize.width), Float(availableSize.height))
        let size = CGSize(
            width: CGFloat(fittedSize.x),
            height: CGFloat(fittedSize.y)
        )

        return CGRect(
            x: (containerSize.width - size.width) / 2,
            y: (containerSize.height - size.height) / 2,
            width: size.width,
            height: size.height
        )
    }
}

private extension ARHandDepthSource {
    var demoTitle: String {
        switch self {
        case .sceneDepth:
            "Raw LiDAR"
        case .smoothedSceneDepth:
            "Smooth LiDAR"
        case .personSegmentationWithDepth:
            "Person"
        }
    }
}

private enum CameraPreviewMode: String, CaseIterable, Identifiable {
    case fit
    case full

    var id: Self { self }

    var title: String {
        switch self {
        case .fit:
            "Fit"
        case .full:
            "Full"
        }
    }
}

private enum TrackingDisplayMode: String, CaseIterable, Identifiable {
    case twoDimensional
    case threeDimensional
    case both

    var id: Self { self }

    var title: String {
        switch self {
        case .twoDimensional:
            "2D"
        case .threeDimensional:
            "3D"
        case .both:
            "Both"
        }
    }

    var shows2D: Bool {
        self != .threeDimensional
    }

    var shows3D: Bool {
        self != .twoDimensional
    }
}

private struct DiagnosticRow: View {
    let title: String
    let value: String

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .foregroundStyle(.secondary)
            Spacer()
            Text(value)
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
        }
        .font(.caption)
    }
}

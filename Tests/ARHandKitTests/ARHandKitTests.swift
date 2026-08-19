import ImageIO
import simd
import UIKit
import XCTest
@testable import ARHandKit

final class ARHandKitTests: XCTestCase {
    func testDefaultConfigurationUsesPersonSegmentationWithDepth() {
        let configuration = ARHandVisionConfiguration()

        XCTAssertEqual(configuration.maximumHandCount, 1)
        XCTAssertEqual(
            configuration.depthSource,
            .personSegmentationWithDepth
        )
        XCTAssertEqual(configuration.humanStencil.neighborhoodRadius, 5)
        XCTAssertEqual(configuration.humanStencil.foregroundDepthBand, 0.1)
    }

    func testMaximumHandCountIsClampedToVisionLimits() {
        XCTAssertEqual(
            ARHandVisionConfiguration(maximumHandCount: 0).maximumHandCount,
            1
        )
        XCTAssertEqual(
            ARHandVisionConfiguration(maximumHandCount: 100).maximumHandCount,
            6
        )
    }

    func testHumanStencilConfigurationClampsInvalidValues() {
        let stencil = ARHandHumanStencilConfiguration(
            neighborhoodRadius: 100,
            foregroundDepthBand: -1
        )

        XCTAssertEqual(stencil.neighborhoodRadius, 12)
        XCTAssertEqual(stencil.foregroundDepthBand, 0.001)
    }

    func testMediaPipeConfigurationPreservesProviderSpecificControls() {
        let configuration = ARHandMediaPipeConfiguration(
            maximumHandCount: 20,
            minimumDetectionConfidence: -1,
            minimumPresenceConfidence: .nan,
            minimumTrackingConfidence: 2,
            depthSource: .sceneDepth,
            sourceFrameCacheCapacity: 100
        )

        XCTAssertEqual(configuration.maximumHandCount, 6)
        XCTAssertEqual(configuration.minimumDetectionConfidence, 0)
        XCTAssertEqual(configuration.minimumPresenceConfidence, 0.5)
        XCTAssertEqual(configuration.minimumTrackingConfidence, 1)
        XCTAssertEqual(configuration.depthSource, .sceneDepth)
        XCTAssertEqual(configuration.sourceFrameCacheCapacity, 30)
        XCTAssertEqual(
            configuration.visionConfiguration.depthSource,
            .sceneDepth
        )
    }

    func testPersonDepthUsesApplePersonSegmentationWithDepthSemantics() {
        XCTAssertEqual(
            ARHandDepthSource.personSegmentationWithDepth
                .requiredFrameSemantics,
            .personSegmentationWithDepth
        )
        XCTAssertFalse(
            ARHandDepthSource.personSegmentationWithDepth
                .providesConfidenceMap
        )
        XCTAssertTrue(ARHandDepthSource.sceneDepth.providesConfidenceMap)
    }

    func testProviderConfigurationReportsBackendAndTrackingMode() {
        let vision = ARHandTrackingProviderConfiguration.vision(.init())
        let mediaPipe = ARHandTrackingProviderConfiguration.mediaPipe(
            .init()
        )

        XCTAssertEqual(vision.backend, .vision)
        XCTAssertEqual(vision.mode, .visionHumanStencil)
        XCTAssertEqual(mediaPipe.backend, .mediaPipe)
        XCTAssertEqual(mediaPipe.mode, .mediaPipeReprojection)
    }

    func testUniversalHandKeepsTwoDJointWithoutSpatialLocalization() {
        let imageJoint = ARHandJoint2D(
            name: .indexTip,
            normalizedLocation: SIMD2(0.25, 0.75),
            confidence: 0.9
        )
        let update = ARHandVisionUpdate(
            frame: makeFrame(
                imageSize: ARHandPixelSize(width: 100, height: 100),
                orientation: .up,
                cameraTransform: matrix_identity_float4x4,
                intrinsics: matrix_identity_float3x3
            ),
            depthFrame: nil,
            detectionState: .detected(handCount: 1),
            hands: [
                ARHandPoseObservation(
                    chirality: .left,
                    joints: [.indexTip: imageJoint]
                ),
            ],
            projectedHands: [],
            visionProcessingDuration: 0.01,
            droppedFrameCount: 2
        )

        let result = update.trackingResult
        let joint = result.hands.first?[.indexTip]

        XCTAssertEqual(result.mode, .visionHumanStencil)
        XCTAssertEqual(result.hands.first?.chirality, .left)
        XCTAssertEqual(joint?.imagePosition, SIMD2(0.25, 0.25))
        XCTAssertNil(joint?.worldPosition)
        XCTAssertNil(joint?.positionSource)
        XCTAssertEqual(joint?.detectorConfidence, 0.9)
        XCTAssertEqual(result.droppedFrameCount, 2)
    }

    func testVisionJointModelContainsAllTwentyOneUniqueLandmarks() {
        let joints = ARHandJointName.allCases

        XCTAssertEqual(joints.count, 21)
        XCTAssertEqual(Set(joints).count, joints.count)
    }

    func testDefaultSkeletonConnectionsUseKnownLandmarks() {
        XCTAssertFalse(ARHandSkeleton.connections.isEmpty)

        for connection in ARHandSkeleton.connections {
            XCTAssertTrue(ARHandJointName.allCases.contains(connection.start))
            XCTAssertTrue(ARHandJointName.allCases.contains(connection.end))
            XCTAssertNotEqual(connection.start, connection.end)
        }
    }

    func testObservationStoresPackageOwnedJointValues() {
        let indexTip = ARHandJoint2D(
            name: .indexTip,
            normalizedLocation: SIMD2(0.25, 0.75),
            confidence: 0.9
        )
        let observation = ARHandPoseObservation(
            chirality: .left,
            joints: [.indexTip: indexTip]
        )

        XCTAssertEqual(observation.chirality, .left)
        XCTAssertEqual(observation.joints[.indexTip], indexTip)
    }

    func testBackCameraOrientationMatchesInterfaceOrientation() {
        XCTAssertEqual(
            ARHandImageOrientation.backCamera(for: .portrait),
            .right
        )
        XCTAssertEqual(
            ARHandImageOrientation.backCamera(for: .portraitUpsideDown),
            .left
        )
        XCTAssertEqual(
            ARHandImageOrientation.backCamera(for: .landscapeLeft),
            .up
        )
        XCTAssertEqual(
            ARHandImageOrientation.backCamera(for: .landscapeRight),
            .down
        )
    }

    func testViewportMapperAccountsForOrientation() {
        let mapper = ARHandViewportMapper(
            imageSize: ARHandPixelSize(width: 200, height: 100),
            imageOrientation: .right,
            viewportSize: SIMD2(100, 200),
            contentMode: .aspectFit
        )

        XCTAssertEqual(mapper.orientedImageSize, SIMD2(100, 200))
        XCTAssertEqual(mapper.renderedImageRect?.origin, SIMD2(0, 0))
        XCTAssertEqual(mapper.renderedImageRect?.size, SIMD2(100, 200))
    }

    func testAspectFitMapperFlipsVisionVerticalAxis() {
        let mapper = ARHandViewportMapper(
            imageSize: ARHandPixelSize(width: 200, height: 100),
            imageOrientation: .up,
            viewportSize: SIMD2(100, 100),
            contentMode: .aspectFit
        )

        XCTAssertEqual(mapper.viewportPoint(for: SIMD2(0, 0)), SIMD2(0, 75))
        XCTAssertEqual(mapper.viewportPoint(for: SIMD2(1, 1)), SIMD2(100, 25))
    }

    func testAspectFillMapperAccountsForCropping() {
        let mapper = ARHandViewportMapper(
            imageSize: ARHandPixelSize(width: 200, height: 100),
            imageOrientation: .up,
            viewportSize: SIMD2(100, 100),
            contentMode: .aspectFill
        )

        XCTAssertEqual(mapper.renderedImageRect?.origin, SIMD2(-50, 0))
        XCTAssertEqual(mapper.renderedImageRect?.size, SIMD2(200, 100))
        XCTAssertEqual(
            mapper.viewportPoint(for: SIMD2(0.5, 0.5)),
            SIMD2(50, 50)
        )
    }

    func testSupportSelectsTheRequestedDepthCapability() {
        let support = ARHandKitSupport(
            supportsWorldTracking: true,
            supportsSceneDepth: true,
            supportsSmoothedSceneDepth: false,
            supportsPersonSegmentationWithDepth: true
        )

        XCTAssertTrue(support.supports(.sceneDepth))
        XCTAssertFalse(support.supports(.smoothedSceneDepth))
        XCTAssertTrue(support.supports(.personSegmentationWithDepth))
    }

    func testHumanStencilUnavailableErrorExplainsRequirements() {
        let message = ARHandKitError
            .humanStencilUnavailable(.sceneDepth)
            .localizedDescription

        XCTAssertTrue(message.contains("requires LiDAR"))
        XCTAssertTrue(message.contains("person segmentation"))
    }

    func testPersonDepthErrorExplainsItsOwnRequirement() {
        let message = ARHandKitError
            .humanStencilUnavailable(.personSegmentationWithDepth)
            .localizedDescription

        XCTAssertFalse(message.contains("LiDAR"))
        XCTAssertTrue(message.contains("person segmentation with depth"))
    }

    func testDepthMapValidatesDimensionsAndSamplesMeters() throws {
        let map = try XCTUnwrap(
            ARHandDepthMap(
                size: ARHandPixelSize(width: 2, height: 2),
                values: [0.5, .nan, -1, 1.25]
            )
        )

        XCTAssertEqual(map.distanceInMeters(x: 0, y: 0), 0.5)
        XCTAssertNil(map.distanceInMeters(x: 1, y: 0))
        XCTAssertNil(map.distanceInMeters(x: 0, y: 1))
        XCTAssertEqual(map.distanceInMeters(x: 1, y: 1), 1.25)
        XCTAssertNil(map.distanceInMeters(x: 2, y: 1))
        XCTAssertNil(
            ARHandDepthMap(
                size: ARHandPixelSize(width: 2, height: 2),
                values: [1, 2, 3]
            )
        )
    }

    func testConfidenceMapPreservesARKitCategories() throws {
        let map = try XCTUnwrap(
            ARHandConfidenceMap(
                size: ARHandPixelSize(width: 3, height: 1),
                values: [0, 1, 2]
            )
        )

        XCTAssertEqual(map.confidence(x: 0, y: 0), .low)
        XCTAssertEqual(map.confidence(x: 1, y: 0), .medium)
        XCTAssertEqual(map.confidence(x: 2, y: 0), .high)
        XCTAssertNil(map.confidence(x: -1, y: 0))
    }

    func testPersonSegmentationMaskDistinguishesPersonPixels() throws {
        let mask = try XCTUnwrap(
            ARHandSegmentationMask(
                size: ARHandPixelSize(width: 2, height: 1),
                values: [0, 255]
            )
        )

        XCTAssertFalse(mask.containsPerson(x: 0, y: 0))
        XCTAssertTrue(mask.containsPerson(x: 1, y: 0))
        XCTAssertFalse(mask.containsPerson(x: 2, y: 0))
    }

    func testHumanStencilProjectionKeepsLowConfidenceAndTransformsToWorld()
        throws
    {
        var cameraTransform = matrix_identity_float4x4
        cameraTransform.columns.3 = SIMD4(1, 2, 3, 1)
        let frame = makeFrame(
            imageSize: ARHandPixelSize(width: 3, height: 3),
            orientation: .up,
            cameraTransform: cameraTransform,
            intrinsics: makeIntrinsics(
                focalX: 2,
                focalY: 2,
                principalX: 1,
                principalY: 1
            )
        )
        let depthFrame = try makeDepthFrame(
            size: ARHandPixelSize(width: 3, height: 3),
            depths: Array(repeating: 2, count: 9),
            confidences: Array(repeating: 0, count: 9),
            personMask: Array(repeating: 255, count: 9)
        )
        let hand = makeHand(
            joint: .indexTip,
            location: SIMD2(0.5, 0.5),
            confidence: 0.9
        )

        let joint = try XCTUnwrap(
            ARHandHumanStencilProjector.project(
                hands: [hand],
                frame: frame,
                depthFrame: depthFrame,
                configuration: .init(neighborhoodRadius: 0)
            ).first?.joints[.indexTip]
        )

        XCTAssertEqual(joint.depthPixel, ARHandPixelCoordinate(x: 1, y: 1))
        XCTAssertEqual(joint.depthInMeters, 2)
        XCTAssertEqual(joint.depthConfidence, .low)
        XCTAssertEqual(joint.cameraPosition, SIMD3(0, 0, -2))
        XCTAssertEqual(joint.worldPosition, SIMD3(1, 2, 1))
        XCTAssertEqual(joint.depthSampleCount, 1)
    }

    func testProjectionMapsRightOrientedVisionPointBackToDepthPixel() throws {
        let size = ARHandPixelSize(width: 5, height: 5)
        var depths = [Float](repeating: .nan, count: 25)
        depths[6] = 1.5
        let frame = makeFrame(
            imageSize: size,
            orientation: .right,
            cameraTransform: matrix_identity_float4x4,
            intrinsics: makeIntrinsics(
                focalX: 4,
                focalY: 4,
                principalX: 2,
                principalY: 2
            )
        )
        let depthFrame = try makeDepthFrame(
            size: size,
            depths: depths,
            confidences: Array(repeating: 2, count: 25),
            personMask: Array(repeating: 255, count: 25)
        )
        let hand = makeHand(
            joint: .wrist,
            location: SIMD2(0.75, 0.75),
            confidence: 0.8
        )

        let joint = try XCTUnwrap(
            ARHandHumanStencilProjector.project(
                hands: [hand],
                frame: frame,
                depthFrame: depthFrame,
                configuration: .init(neighborhoodRadius: 0)
            ).first?.joints[.wrist]
        )

        XCTAssertEqual(joint.depthPixel, ARHandPixelCoordinate(x: 1, y: 1))
        XCTAssertEqual(joint.cameraImagePoint, SIMD2(1, 1))
        XCTAssertEqual(joint.cameraPosition, SIMD3(-0.375, 0.375, -1.5))
    }

    func testProjectionCoordinateMappingHandlesEveryImageOrientation() {
        let expectedRawPoint = SIMD2<Float>(0.25, 0.75)
        let visionPoints: [CGImagePropertyOrientation: SIMD2<Float>] = [
            .up: SIMD2(0.25, 0.25),
            .upMirrored: SIMD2(0.75, 0.25),
            .down: SIMD2(0.75, 0.75),
            .downMirrored: SIMD2(0.25, 0.75),
            .left: SIMD2(0.75, 0.25),
            .leftMirrored: SIMD2(0.75, 0.75),
            .right: SIMD2(0.25, 0.75),
            .rightMirrored: SIMD2(0.25, 0.25),
        ]

        for (orientation, visionPoint) in visionPoints {
            XCTAssertEqual(
                ARHandProjectionMath.cameraNormalizedPoint(
                    for: visionPoint,
                    orientation: orientation
                ),
                expectedRawPoint,
                "Incorrect mapping for \(orientation)"
            )
        }
    }

    func testHumanStencilSamplerRejectsNonPersonAndUsesNearestBand() throws {
        let size = ARHandPixelSize(width: 5, height: 5)
        var depths = [Float](repeating: 0.2, count: 25)
        var mask = [UInt8](repeating: 0, count: 25)
        depths[6] = 0.50
        depths[7] = 0.54
        depths[11] = 0.68
        mask[6] = 255
        mask[7] = 255
        mask[11] = 255
        let frame = try makeDepthFrame(
            size: size,
            depths: depths,
            confidences: Array(repeating: 0, count: 25),
            personMask: mask
        )

        let selection = try XCTUnwrap(
            ARHandHumanStencilSampler.select(
                around: ARHandPixelCoordinate(x: 2, y: 2),
                depthFrame: frame,
                configuration: .init(
                    neighborhoodRadius: 1,
                    foregroundDepthBand: 0.1
                )
            )
        )

        XCTAssertEqual(selection.depthInMeters, 0.52, accuracy: 0.001)
        XCTAssertEqual(selection.sampleCount, 2)
        XCTAssertEqual(selection.depthConfidence, .low)
    }

    func testLiDARSamplerRequiresPersonMask() throws {
        let frame = try makeDepthFrame(
            size: ARHandPixelSize(width: 1, height: 1),
            depths: [0.5],
            confidences: [2]
        )

        XCTAssertNil(
            ARHandHumanStencilSampler.select(
                around: ARHandPixelCoordinate(x: 0, y: 0),
                depthFrame: frame,
                configuration: .init()
            )
        )
    }

    func testPersonDepthSamplerDoesNotRequireSeparateMask() throws {
        let size = ARHandPixelSize(width: 3, height: 3)
        let depthMap = try XCTUnwrap(
            ARHandDepthMap(
                size: size,
                values: [
                    .nan, .nan, .nan,
                    .nan, 0.50, 0.54,
                    .nan, 0.72, .nan,
                ]
            )
        )
        let frame = ARHandDepthFrame(
            source: .personSegmentationWithDepth,
            depthMap: depthMap,
            confidenceMap: nil
        )

        let selection = try XCTUnwrap(
            ARHandHumanStencilSampler.select(
                around: ARHandPixelCoordinate(x: 1, y: 1),
                depthFrame: frame,
                configuration: .init(
                    neighborhoodRadius: 1,
                    foregroundDepthBand: 0.1
                )
            )
        )

        XCTAssertEqual(selection.depthInMeters, 0.52, accuracy: 0.001)
        XCTAssertEqual(selection.sampleCount, 2)
        XCTAssertNil(selection.depthConfidence)
    }

    func testHumanStencilProjectionProducesWorldPosition() throws {
        let size = ARHandPixelSize(width: 3, height: 3)
        let frame = makeFrame(
            imageSize: size,
            orientation: .up,
            cameraTransform: matrix_identity_float4x4,
            intrinsics: makeIntrinsics(
                focalX: 2,
                focalY: 2,
                principalX: 1,
                principalY: 1
            )
        )
        let depthFrame = try makeDepthFrame(
            size: size,
            depths: Array(repeating: 0.5, count: 9),
            confidences: Array(repeating: 2, count: 9),
            personMask: Array(repeating: 255, count: 9)
        )
        let hand = makeHand(
            joint: .middleMCP,
            location: SIMD2(0.5, 0.5),
            confidence: 1
        )

        let joint = try XCTUnwrap(
            ARHandHumanStencilProjector.project(
                hands: [hand],
                frame: frame,
                depthFrame: depthFrame,
                configuration: .init(neighborhoodRadius: 1)
            ).first?.joints[.middleMCP]
        )

        XCTAssertEqual(joint.worldPosition, SIMD3(0, 0, -0.5))
        XCTAssertEqual(joint.depthSampleCount, 9)
    }

    func testPublicStencilSamplerAcceptsNativeCameraCoordinates() throws {
        let size = ARHandPixelSize(width: 3, height: 3)
        var depths = [Float](repeating: .nan, count: 9)
        depths[5] = 0.75
        let metadata = makeFrame(
            imageSize: size,
            orientation: .right,
            cameraTransform: matrix_identity_float4x4,
            intrinsics: makeIntrinsics(
                focalX: 2,
                focalY: 2,
                principalX: 1,
                principalY: 1
            )
        )
        let depthFrame = try makeDepthFrame(
            size: size,
            depths: depths,
            confidences: Array(repeating: 2, count: 9),
            personMask: Array(repeating: 255, count: 9)
        )
        let snapshot = ARHandFrameSnapshot(
            metadata: metadata,
            depthFrame: depthFrame
        )

        let sample = try XCTUnwrap(
            ARHandHumanStencilDepthSampler.sample(
                at: SIMD2(1, 0.5),
                in: snapshot,
                configuration: .init(neighborhoodRadius: 0)
            )
        )

        XCTAssertEqual(sample.depthPixel, ARHandPixelCoordinate(x: 2, y: 1))
        XCTAssertEqual(sample.depthInMeters, 0.75)
        XCTAssertEqual(sample.cameraImagePoint, SIMD2(2, 1))
        XCTAssertEqual(sample.cameraPosition, SIMD3(0.375, 0, -0.75))
        XCTAssertEqual(sample.worldPosition, sample.cameraPosition)
    }

    func testCameraProjectionUsesARKitNegativeZConvention() throws {
        let intrinsics = makeIntrinsics(
            focalX: 100,
            focalY: 120,
            principalX: 50,
            principalY: 60
        )

        XCTAssertEqual(
            ARHandCameraProjection.project(
                SIMD3(0.1, 0.05, -0.5),
                intrinsics: intrinsics
            ),
            SIMD2(70, 48)
        )
        XCTAssertNil(
            ARHandCameraProjection.project(
                SIMD3(0, 0, 0.5),
                intrinsics: intrinsics
            )
        )
    }

    func testReprojectionAlignmentRecoversPoseAndMetricDepthScale() throws {
        let intrinsics = makeIntrinsics(
            focalX: 1_000,
            focalY: 980,
            principalX: 960,
            principalY: 720
        )
        let source: [SIMD3<Float>] = [
            SIMD3(-0.05, -0.04, 0),
            SIMD3(-0.025, -0.02, 0.015),
            SIMD3(0, -0.05, -0.01),
            SIMD3(0.04, -0.035, 0.01),
            SIMD3(-0.055, 0.02, -0.015),
            SIMD3(-0.03, 0.065, 0.02),
            SIMD3(0, 0.085, -0.025),
            SIMD3(0.03, 0.07, 0.015),
            SIMD3(0.055, 0.025, -0.01),
            SIMD3(0.01, 0.025, 0.04),
        ]
        let expected = ARHandSimilarityTransform(
            scale: 1.25,
            rotation: simd_quatf(
                angle: 0.42,
                axis: simd_normalize(SIMD3(0.4, 0.7, -0.2))
            ),
            translation: SIMD3(0.035, -0.025, -0.58)
        )
        var correspondences = try source.map { point in
            let camera = expected.transformPoint(point)
            return ARHandReprojectionCorrespondence(
                sourcePosition: point,
                cameraImagePoint: try XCTUnwrap(
                    ARHandCameraProjection.project(
                        camera,
                        intrinsics: intrinsics
                    )
                ),
                measuredDepthInMeters: -camera.z
            )
        }
        // A foreground depth from an occluder must not control metric scale.
        correspondences[9] = ARHandReprojectionCorrespondence(
            sourcePosition: correspondences[9].sourcePosition,
            cameraImagePoint: correspondences[9].cameraImagePoint,
            measuredDepthInMeters:
                (correspondences[9].measuredDepthInMeters ?? 0) - 0.12
        )

        let seedRelativeTranslation = (expected.translation / expected.scale)
            + SIMD3(0.015, -0.01, 0.025)
        let seedScale: Float = 0.9
        let seed = ARHandSimilarityTransform(
            scale: seedScale,
            rotation: simd_quatf(
                angle: 0.06,
                axis: simd_normalize(SIMD3(-0.2, 0.4, 0.7))
            ) * expected.rotation,
            translation: seedRelativeTranslation * seedScale
        )

        let result = try XCTUnwrap(
            ARHandReprojectionAligner.align(
                correspondences,
                intrinsics: intrinsics,
                initialCameraFromSource: seed
            )
        )

        XCTAssertLessThan(
            result.rootMeanSquareReprojectionErrorInPixels,
            0.01
        )
        XCTAssertEqual(result.transform.scale, expected.scale, accuracy: 0.02)
        for point in source.dropLast() {
            XCTAssertLessThan(
                simd_distance(
                    result.transform.transformPoint(point),
                    expected.transformPoint(point)
                ),
                0.012
            )
        }
    }

    func testSimilarityAlignmentRecoversScaleRotationAndTranslation() throws {
        let source: [SIMD3<Float>] = [
            SIMD3(-0.04, -0.03, 0.01),
            SIMD3(0.05, -0.02, -0.01),
            SIMD3(-0.03, 0.06, 0.02),
            SIMD3(0.04, 0.07, -0.025),
            SIMD3(0.01, 0.02, 0.05),
        ]
        let expected = ARHandSimilarityTransform(
            scale: 1.3,
            rotation: simd_quatf(
                angle: .pi / 3,
                axis: simd_normalize(SIMD3(0.3, 0.8, -0.2))
            ),
            translation: SIMD3(0.12, -0.08, -0.65)
        )
        let correspondences = source.map {
            ARHandPointCorrespondence(
                sourcePosition: $0,
                targetPosition: expected.transformPoint($0)
            )
        }

        let result = try XCTUnwrap(
            ARHandSimilarityAligner.align(correspondences)
        )

        XCTAssertEqual(result.transform.scale, expected.scale, accuracy: 1e-4)
        XCTAssertEqual(result.rootMeanSquareErrorInMeters, 0, accuracy: 1e-5)
        XCTAssertEqual(result.inlierCount, source.count)
        for point in source {
            let actual = result.transform.transformPoint(point)
            let target = expected.transformPoint(point)
            XCTAssertLessThan(simd_distance(actual, target), 1e-5)
        }
        XCTAssertEqual(
            simd_determinant(simd_float3x3(result.transform.rotation)),
            1,
            accuracy: 1e-5
        )
    }

    func testSimilarityAlignmentDownweightsOneDepthOutlier() throws {
        let source: [SIMD3<Float>] = [
            SIMD3(-0.05, -0.04, 0),
            SIMD3(0, -0.05, 0.01),
            SIMD3(0.05, -0.04, -0.01),
            SIMD3(-0.06, 0.02, 0.01),
            SIMD3(-0.03, 0.06, -0.02),
            SIMD3(0, 0.08, 0.02),
            SIMD3(0.03, 0.06, -0.01),
            SIMD3(0.06, 0.02, 0.015),
        ]
        let expected = ARHandSimilarityTransform(
            scale: 0.9,
            rotation: simd_quatf(angle: 0.4, axis: simd_normalize(SIMD3(1, 2, 1))),
            translation: SIMD3(-0.1, 0.03, -0.5)
        )
        var correspondences = source.map {
            ARHandPointCorrespondence(
                sourcePosition: $0,
                targetPosition: expected.transformPoint($0)
            )
        }
        correspondences[7] = ARHandPointCorrespondence(
            sourcePosition: source[7],
            targetPosition: expected.transformPoint(source[7])
                + SIMD3(0, 0, 0.15)
        )

        let result = try XCTUnwrap(
            ARHandSimilarityAligner.align(correspondences)
        )

        let reliableErrors = source.dropLast().map {
            simd_distance(
                result.transform.transformPoint($0),
                expected.transformPoint($0)
            )
        }
        XCTAssertLessThan(reliableErrors.max() ?? 1, 0.015)
        XCTAssertLessThan(result.inlierCount, result.correspondenceCount)
    }

    func testSimilarityAlignmentRejectsCoincidentGeometry() {
        let correspondences = (0..<4).map { _ in
            ARHandPointCorrespondence(
                sourcePosition: .zero,
                targetPosition: SIMD3(1, 2, 3)
            )
        }

        XCTAssertNil(ARHandSimilarityAligner.align(correspondences))
    }

    private func makeFrame(
        timestamp: TimeInterval = 1,
        imageSize: ARHandPixelSize,
        orientation: CGImagePropertyOrientation,
        cameraTransform: simd_float4x4,
        intrinsics: simd_float3x3
    ) -> ARHandFrameMetadata {
        ARHandFrameMetadata(
            timestamp: timestamp,
            cameraImageSize: imageSize,
            imageOrientation: orientation,
            cameraTransform: cameraTransform,
            cameraIntrinsics: intrinsics,
            cameraTrackingState: .normal,
            depth: nil
        )
    }

    private func makeIntrinsics(
        focalX: Float,
        focalY: Float,
        principalX: Float,
        principalY: Float
    ) -> simd_float3x3 {
        simd_float3x3(
            SIMD3(focalX, 0, 0),
            SIMD3(0, focalY, 0),
            SIMD3(principalX, principalY, 1)
        )
    }

    private func makeDepthFrame(
        size: ARHandPixelSize,
        depths: [Float],
        confidences: [UInt8],
        personMask: [UInt8]? = nil
    ) throws -> ARHandDepthFrame {
        ARHandDepthFrame(
            source: .smoothedSceneDepth,
            depthMap: try XCTUnwrap(
                ARHandDepthMap(size: size, values: depths)
            ),
            confidenceMap: try XCTUnwrap(
                ARHandConfidenceMap(size: size, values: confidences)
            ),
            personSegmentationMask: personMask.flatMap {
                ARHandSegmentationMask(size: size, values: $0)
            }
        )
    }

    private func makeHand(
        joint: ARHandJointName,
        location: SIMD2<Float>,
        confidence: Float
    ) -> ARHandPoseObservation {
        ARHandPoseObservation(
            chirality: .left,
            joints: [
                joint: ARHandJoint2D(
                    name: joint,
                    normalizedLocation: location,
                    confidence: confidence
                ),
            ]
        )
    }
}

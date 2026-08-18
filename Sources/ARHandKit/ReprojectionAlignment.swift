import simd

/// A model-local 3D landmark paired with its observation in the native AR
/// camera image. Pixel coordinates use an upper-left origin and the same image
/// dimensions as the supplied camera intrinsics.
public struct ARHandReprojectionCorrespondence: Sendable, Equatable {
    public let sourcePosition: SIMD3<Float>
    public let cameraImagePoint: SIMD2<Float>
    public let imageWeight: Float
    public let measuredDepthInMeters: Float?
    public let depthWeight: Float

    public init(
        sourcePosition: SIMD3<Float>,
        cameraImagePoint: SIMD2<Float>,
        imageWeight: Float = 1,
        measuredDepthInMeters: Float? = nil,
        depthWeight: Float = 1
    ) {
        self.sourcePosition = sourcePosition
        self.cameraImagePoint = cameraImagePoint
        self.imageWeight = imageWeight
        self.measuredDepthInMeters = measuredDepthInMeters
        self.depthWeight = depthWeight
    }
}

public struct ARHandReprojectionAlignmentConfiguration: Sendable, Equatable {
    public let minimumCorrespondenceCount: Int
    public let maximumIterationCount: Int
    public let reprojectionHuberThresholdInPixels: Float
    public let depthHuberThresholdInMeters: Float
    public let minimumDepthSampleCount: Int
    public let permittedScale: ClosedRange<Float>

    public init(
        minimumCorrespondenceCount: Int = 6,
        maximumIterationCount: Int = 15,
        reprojectionHuberThresholdInPixels: Float = 5,
        depthHuberThresholdInMeters: Float = 0.015,
        minimumDepthSampleCount: Int = 3,
        permittedScale: ClosedRange<Float> = 0.5...2
    ) {
        self.minimumCorrespondenceCount = max(minimumCorrespondenceCount, 4)
        self.maximumIterationCount = min(max(maximumIterationCount, 1), 40)
        self.reprojectionHuberThresholdInPixels = max(
            reprojectionHuberThresholdInPixels,
            0.1
        )
        self.depthHuberThresholdInMeters = max(
            depthHuberThresholdInMeters,
            0.0001
        )
        self.minimumDepthSampleCount = max(minimumDepthSampleCount, 1)

        let lower = max(permittedScale.lowerBound, 0.0001)
        let upper = max(permittedScale.upperBound, lower)
        self.permittedScale = lower...upper
    }
}

/// Diagnostics from a 2D-reprojection pose fit followed by robust metric depth
/// scaling.
public struct ARHandReprojectionAlignmentResult: Sendable {
    /// Maps source-local points into ARKit camera space.
    public let transform: ARHandSimilarityTransform
    /// Translation before metric scale is applied. Scaling this translation
    /// and all local points together leaves their image projection unchanged.
    public let relativeTranslation: SIMD3<Float>
    public let rootMeanSquareReprojectionErrorInPixels: Float
    public let medianReprojectionErrorInPixels: Float
    public let maximumReprojectionErrorInPixels: Float
    public let reprojectionInlierCount: Int
    public let correspondenceCount: Int
    public let rootMeanSquareDepthErrorInMeters: Float?
    public let medianDepthErrorInMeters: Float?
    public let depthSampleCount: Int
    public let iterationCount: Int

    public init(
        transform: ARHandSimilarityTransform,
        relativeTranslation: SIMD3<Float>,
        rootMeanSquareReprojectionErrorInPixels: Float,
        medianReprojectionErrorInPixels: Float,
        maximumReprojectionErrorInPixels: Float,
        reprojectionInlierCount: Int,
        correspondenceCount: Int,
        rootMeanSquareDepthErrorInMeters: Float?,
        medianDepthErrorInMeters: Float?,
        depthSampleCount: Int,
        iterationCount: Int
    ) {
        self.transform = transform
        self.relativeTranslation = relativeTranslation
        self.rootMeanSquareReprojectionErrorInPixels =
            rootMeanSquareReprojectionErrorInPixels
        self.medianReprojectionErrorInPixels =
            medianReprojectionErrorInPixels
        self.maximumReprojectionErrorInPixels =
            maximumReprojectionErrorInPixels
        self.reprojectionInlierCount = reprojectionInlierCount
        self.correspondenceCount = correspondenceCount
        self.rootMeanSquareDepthErrorInMeters =
            rootMeanSquareDepthErrorInMeters
        self.medianDepthErrorInMeters = medianDepthErrorInMeters
        self.depthSampleCount = depthSampleCount
        self.iterationCount = iterationCount
    }
}

/// Pinhole projection in ARKit's native camera coordinate convention: +X is
/// right, +Y is up, and visible points are in the -Z direction.
public enum ARHandCameraProjection {
    public static func project(
        _ cameraPosition: SIMD3<Float>,
        intrinsics: simd_float3x3
    ) -> SIMD2<Float>? {
        guard cameraPosition.x.isFinite,
              cameraPosition.y.isFinite,
              cameraPosition.z.isFinite,
              cameraPosition.z < -0.0001 else {
            return nil
        }

        let focalX = intrinsics.columns.0.x
        let focalY = intrinsics.columns.1.y
        let principalX = intrinsics.columns.2.x
        let principalY = intrinsics.columns.2.y
        guard focalX.isFinite, focalY.isFinite,
              principalX.isFinite, principalY.isFinite,
              focalX > 0, focalY > 0 else {
            return nil
        }

        return SIMD2(
            principalX - (focalX * cameraPosition.x / cameraPosition.z),
            principalY + (focalY * cameraPosition.y / cameraPosition.z)
        )
    }
}

/// Refines a local 3D geometry against its calibrated 2D image landmarks, then
/// uses synchronized depth only to recover metric scale and range.
///
/// The supplied initial transform keeps this small native solver modular: an
/// app can seed it with ARHandKit's depth-similarity fit, another PnP method,
/// or its previous-frame pose. The returned result never mutates that seed.
public enum ARHandReprojectionAligner {
    private struct ValidCorrespondence {
        let source: SIMD3<Double>
        let image: SIMD2<Double>
        let imageWeight: Double
        let measuredDepth: Double?
        let depthWeight: Double

        init?(_ correspondence: ARHandReprojectionCorrespondence) {
            guard correspondence.sourcePosition.allComponentsAreFinite,
                  correspondence.cameraImagePoint.isFinite,
                  correspondence.imageWeight.isFinite,
                  correspondence.imageWeight > 0 else {
                return nil
            }
            source = SIMD3<Double>(correspondence.sourcePosition)
            image = SIMD2<Double>(correspondence.cameraImagePoint)
            imageWeight = Double(correspondence.imageWeight)
            measuredDepth = correspondence.measuredDepthInMeters.flatMap {
                $0.isFinite && $0 > 0 ? Double($0) : nil
            }
            depthWeight = correspondence.depthWeight.isFinite
                ? max(Double(correspondence.depthWeight), 0)
                : 0
        }
    }

    private struct RelativePose {
        let rotation: simd_quatd
        let translation: SIMD3<Double>
    }

    private struct Linearization {
        let normalMatrix: [Double]
        let gradient: [Double]
        let cost: Double
        let usedCount: Int
    }

    public static func align(
        _ correspondences: [ARHandReprojectionCorrespondence],
        intrinsics: simd_float3x3,
        initialCameraFromSource: ARHandSimilarityTransform,
        configuration: ARHandReprojectionAlignmentConfiguration = .init()
    ) -> ARHandReprojectionAlignmentResult? {
        let valid = correspondences.compactMap(ValidCorrespondence.init)
        guard valid.count >= configuration.minimumCorrespondenceCount,
              intrinsics.isUsableForProjection,
              initialCameraFromSource.scale > 0 else {
            return nil
        }

        var pose = RelativePose(
            rotation: simd_quatd(
                ix: Double(initialCameraFromSource.rotation.imag.x),
                iy: Double(initialCameraFromSource.rotation.imag.y),
                iz: Double(initialCameraFromSource.rotation.imag.z),
                r: Double(initialCameraFromSource.rotation.real)
            ),
            translation: SIMD3<Double>(initialCameraFromSource.translation)
                / Double(initialCameraFromSource.scale)
        )
        var damping = 1e-3
        var completedIterations = 0

        for iteration in 0..<configuration.maximumIterationCount {
            guard let linearization = linearize(
                valid,
                pose: pose,
                intrinsics: intrinsics,
                huberThreshold: Double(
                    configuration.reprojectionHuberThresholdInPixels
                )
            ), linearization.usedCount >= configuration.minimumCorrespondenceCount
            else {
                return nil
            }

            var acceptedPose: RelativePose?
            var acceptedDelta: [Double]?
            for _ in 0..<6 {
                var matrix = linearization.normalMatrix
                for index in 0..<6 {
                    let diagonal = (index * 6) + index
                    matrix[diagonal] += damping
                        * max(linearization.normalMatrix[diagonal], 1e-6)
                }

                guard let delta = solve6x6(
                    matrix,
                    linearization.gradient.map(-)
                ) else {
                    damping *= 10
                    continue
                }
                let candidate = applying(delta: delta, to: pose)
                let candidateCost = reprojectionCost(
                    valid,
                    pose: candidate,
                    intrinsics: intrinsics,
                    huberThreshold: Double(
                        configuration.reprojectionHuberThresholdInPixels
                    )
                )
                if candidateCost < linearization.cost {
                    acceptedPose = candidate
                    acceptedDelta = delta
                    damping = max(damping * 0.3, 1e-9)
                    break
                }
                damping *= 10
            }

            guard let acceptedPose, let acceptedDelta else { break }
            pose = acceptedPose
            completedIterations = iteration + 1

            let rotationStep = sqrt(
                acceptedDelta[0] * acceptedDelta[0]
                    + acceptedDelta[1] * acceptedDelta[1]
                    + acceptedDelta[2] * acceptedDelta[2]
            )
            let translationStep = sqrt(
                acceptedDelta[3] * acceptedDelta[3]
                    + acceptedDelta[4] * acceptedDelta[4]
                    + acceptedDelta[5] * acceptedDelta[5]
            )
            if rotationStep < 1e-7, translationStep < 1e-7 { break }
        }

        let scale = metricScale(
            for: valid,
            pose: pose,
            fallback: Double(initialCameraFromSource.scale),
            configuration: configuration
        )
        let floatRotation = simd_quatf(
            ix: Float(pose.rotation.imag.x),
            iy: Float(pose.rotation.imag.y),
            iz: Float(pose.rotation.imag.z),
            r: Float(pose.rotation.real)
        )
        let transform = ARHandSimilarityTransform(
            scale: Float(scale),
            rotation: floatRotation,
            translation: SIMD3<Float>(pose.translation * scale)
        )
        let reprojectionErrors = reprojectionErrors(
            valid,
            pose: pose,
            intrinsics: intrinsics
        )
        guard reprojectionErrors.count == valid.count else {
            return nil
        }
        let reprojectionWeights = valid.map(\.imageWeight)
        let depthErrors = metricDepthErrors(valid, pose: pose, scale: scale)

        return ARHandReprojectionAlignmentResult(
            transform: transform,
            relativeTranslation: SIMD3<Float>(pose.translation),
            rootMeanSquareReprojectionErrorInPixels: Float(
                weightedRootMeanSquare(
                    reprojectionErrors,
                    weights: reprojectionWeights
                )
            ),
            medianReprojectionErrorInPixels: Float(
                median(reprojectionErrors)
            ),
            maximumReprojectionErrorInPixels: Float(
                reprojectionErrors.max() ?? 0
            ),
            reprojectionInlierCount: reprojectionErrors.filter {
                $0 <= Double(configuration.reprojectionHuberThresholdInPixels)
            }.count,
            correspondenceCount: reprojectionErrors.count,
            rootMeanSquareDepthErrorInMeters: depthErrors.isEmpty
                ? nil
                : Float(weightedRootMeanSquare(
                    depthErrors.map { $0.error },
                    weights: depthErrors.map { $0.weight }
                )),
            medianDepthErrorInMeters: depthErrors.isEmpty
                ? nil
                : Float(median(depthErrors.map { $0.error })),
            depthSampleCount: depthErrors.count,
            iterationCount: completedIterations
        )
    }

    private static func linearize(
        _ correspondences: [ValidCorrespondence],
        pose: RelativePose,
        intrinsics: simd_float3x3,
        huberThreshold: Double
    ) -> Linearization? {
        let focalX = Double(intrinsics.columns.0.x)
        let focalY = Double(intrinsics.columns.1.y)
        let principalX = Double(intrinsics.columns.2.x)
        let principalY = Double(intrinsics.columns.2.y)
        var normal = [Double](repeating: 0, count: 36)
        var gradient = [Double](repeating: 0, count: 6)
        var cost = 0.0
        var usedCount = 0

        for correspondence in correspondences {
            let rotated = pose.rotation.act(correspondence.source)
            let camera = rotated + pose.translation
            guard camera.z < -1e-6 else { continue }

            let predicted = SIMD2(
                principalX - (focalX * camera.x / camera.z),
                principalY + (focalY * camera.y / camera.z)
            )
            let residual = predicted - correspondence.image
            let norm = simd_length(residual)
            let robustWeight = norm <= huberThreshold
                ? 1
                : huberThreshold / max(norm, .leastNonzeroMagnitude)
            let weight = correspondence.imageWeight * robustWeight
            cost += correspondence.imageWeight
                * huberCost(norm, threshold: huberThreshold)
            usedCount += 1

            let inverseZ = 1 / camera.z
            let inverseZSquared = inverseZ * inverseZ
            let projectionX = SIMD3(
                -focalX * inverseZ,
                0,
                focalX * camera.x * inverseZSquared
            )
            let projectionY = SIMD3(
                0,
                focalY * inverseZ,
                -focalY * camera.y * inverseZSquared
            )
            let rotationColumns = [
                SIMD3(0, -rotated.z, rotated.y),
                SIMD3(rotated.z, 0, -rotated.x),
                SIMD3(-rotated.y, rotated.x, 0),
            ]
            var jacobianX = [Double](repeating: 0, count: 6)
            var jacobianY = [Double](repeating: 0, count: 6)
            for column in 0..<3 {
                jacobianX[column] = simd_dot(
                    projectionX,
                    rotationColumns[column]
                )
                jacobianY[column] = simd_dot(
                    projectionY,
                    rotationColumns[column]
                )
                jacobianX[column + 3] = projectionX[column]
                jacobianY[column + 3] = projectionY[column]
            }

            for row in 0..<6 {
                gradient[row] += weight
                    * ((jacobianX[row] * residual.x)
                        + (jacobianY[row] * residual.y))
                for column in row..<6 {
                    let value = weight
                        * ((jacobianX[row] * jacobianX[column])
                            + (jacobianY[row] * jacobianY[column]))
                    normal[(row * 6) + column] += value
                    if row != column {
                        normal[(column * 6) + row] += value
                    }
                }
            }
        }

        guard cost.isFinite else { return nil }
        return Linearization(
            normalMatrix: normal,
            gradient: gradient,
            cost: cost,
            usedCount: usedCount
        )
    }

    private static func applying(
        delta: [Double],
        to pose: RelativePose
    ) -> RelativePose {
        let rotationDelta = SIMD3(delta[0], delta[1], delta[2])
        let angle = simd_length(rotationDelta)
        let deltaQuaternion: simd_quatd
        if angle > 1e-12 {
            deltaQuaternion = simd_quatd(
                angle: angle,
                axis: rotationDelta / angle
            )
        } else {
            deltaQuaternion = simd_quatd(angle: 0, axis: SIMD3(1, 0, 0))
        }

        return RelativePose(
            rotation: (deltaQuaternion * pose.rotation).normalized,
            translation: pose.translation + SIMD3(
                delta[3],
                delta[4],
                delta[5]
            )
        )
    }

    private static func reprojectionCost(
        _ correspondences: [ValidCorrespondence],
        pose: RelativePose,
        intrinsics: simd_float3x3,
        huberThreshold: Double
    ) -> Double {
        let errors = reprojectionErrors(
            correspondences,
            pose: pose,
            intrinsics: intrinsics
        )
        guard errors.count == correspondences.count else {
            return .infinity
        }
        return zip(errors, correspondences).reduce(0) {
            $0 + ($1.1.imageWeight
                * huberCost($1.0, threshold: huberThreshold))
        }
    }

    private static func reprojectionErrors(
        _ correspondences: [ValidCorrespondence],
        pose: RelativePose,
        intrinsics: simd_float3x3
    ) -> [Double] {
        correspondences.compactMap { correspondence in
            let camera = pose.rotation.act(correspondence.source)
                + pose.translation
            guard let projected = project(camera, intrinsics: intrinsics) else {
                return nil
            }
            return simd_distance(projected, correspondence.image)
        }
    }

    private static func metricScale(
        for correspondences: [ValidCorrespondence],
        pose: RelativePose,
        fallback: Double,
        configuration: ARHandReprojectionAlignmentConfiguration
    ) -> Double {
        let samples = correspondences.compactMap { correspondence
            -> (relativeDepth: Double, measured: Double, weight: Double)? in
            guard let measured = correspondence.measuredDepth,
                  measured.isFinite, measured > 0,
                  correspondence.depthWeight > 0 else {
                return nil
            }
            let camera = pose.rotation.act(correspondence.source)
                + pose.translation
            let relativeDepth = -camera.z
            guard relativeDepth.isFinite, relativeDepth > 1e-6 else {
                return nil
            }
            return (relativeDepth, measured, correspondence.depthWeight)
        }
        guard samples.count >= configuration.minimumDepthSampleCount else {
            return clamp(fallback, to: configuration.permittedScale)
        }

        var scale = weightedMedian(
            samples.map { $0.measured / $0.relativeDepth },
            weights: samples.map(\.weight)
        )
        let threshold = Double(configuration.depthHuberThresholdInMeters)
        for _ in 0..<4 {
            var numerator = 0.0
            var denominator = 0.0
            for sample in samples {
                let error = abs((scale * sample.relativeDepth) - sample.measured)
                let robustWeight = error <= threshold
                    ? 1
                    : threshold / max(error, .leastNonzeroMagnitude)
                let weight = sample.weight * robustWeight
                numerator += weight * sample.relativeDepth * sample.measured
                denominator += weight * sample.relativeDepth * sample.relativeDepth
            }
            guard denominator > .leastNonzeroMagnitude else { break }
            scale = numerator / denominator
        }
        return clamp(scale, to: configuration.permittedScale)
    }

    private static func metricDepthErrors(
        _ correspondences: [ValidCorrespondence],
        pose: RelativePose,
        scale: Double
    ) -> [(error: Double, weight: Double)] {
        correspondences.compactMap { correspondence in
            guard let measured = correspondence.measuredDepth,
                  correspondence.depthWeight > 0 else {
                return nil
            }
            let camera = pose.rotation.act(correspondence.source)
                + pose.translation
            let predicted = -camera.z * scale
            guard predicted.isFinite, predicted > 0 else { return nil }
            return (abs(predicted - measured), correspondence.depthWeight)
        }
    }

    private static func project(
        _ camera: SIMD3<Double>,
        intrinsics: simd_float3x3
    ) -> SIMD2<Double>? {
        guard camera.z < -1e-6 else { return nil }
        return SIMD2(
            Double(intrinsics.columns.2.x)
                - (Double(intrinsics.columns.0.x) * camera.x / camera.z),
            Double(intrinsics.columns.2.y)
                + (Double(intrinsics.columns.1.y) * camera.y / camera.z)
        )
    }

    private static func solve6x6(
        _ inputMatrix: [Double],
        _ inputVector: [Double]
    ) -> [Double]? {
        guard inputMatrix.count == 36, inputVector.count == 6 else { return nil }
        var matrix = inputMatrix
        var vector = inputVector

        for pivot in 0..<6 {
            var bestRow = pivot
            var bestValue = abs(matrix[(pivot * 6) + pivot])
            for row in (pivot + 1)..<6 {
                let value = abs(matrix[(row * 6) + pivot])
                if value > bestValue {
                    bestValue = value
                    bestRow = row
                }
            }
            guard bestValue.isFinite, bestValue > 1e-12 else { return nil }

            if bestRow != pivot {
                for column in pivot..<6 {
                    matrix.swapAt(
                        (pivot * 6) + column,
                        (bestRow * 6) + column
                    )
                }
                vector.swapAt(pivot, bestRow)
            }

            let pivotValue = matrix[(pivot * 6) + pivot]
            for row in (pivot + 1)..<6 {
                let factor = matrix[(row * 6) + pivot] / pivotValue
                matrix[(row * 6) + pivot] = 0
                for column in (pivot + 1)..<6 {
                    matrix[(row * 6) + column] -= factor
                        * matrix[(pivot * 6) + column]
                }
                vector[row] -= factor * vector[pivot]
            }
        }

        var solution = [Double](repeating: 0, count: 6)
        for row in stride(from: 5, through: 0, by: -1) {
            var value = vector[row]
            for column in (row + 1)..<6 {
                value -= matrix[(row * 6) + column] * solution[column]
            }
            let diagonal = matrix[(row * 6) + row]
            guard abs(diagonal) > 1e-12 else { return nil }
            solution[row] = value / diagonal
        }
        return solution.allSatisfy(\.isFinite) ? solution : nil
    }

    private static func weightedMedian(
        _ values: [Double],
        weights: [Double]
    ) -> Double {
        let pairs = zip(values, weights)
            .filter { $0.0.isFinite && $0.1.isFinite && $0.1 > 0 }
            .sorted { $0.0 < $1.0 }
        guard !pairs.isEmpty else { return 1 }
        let halfWeight = pairs.reduce(0) { $0 + $1.1 } / 2
        var accumulated = 0.0
        for pair in pairs {
            accumulated += pair.1
            if accumulated >= halfWeight { return pair.0 }
        }
        return pairs.last?.0 ?? 1
    }

    private static func weightedRootMeanSquare(
        _ values: [Double],
        weights: [Double]
    ) -> Double {
        let pairs = zip(values, weights).filter {
            $0.0.isFinite && $0.1.isFinite && $0.1 > 0
        }
        let weightSum = pairs.reduce(0) { $0 + $1.1 }
        guard weightSum > .leastNonzeroMagnitude else { return 0 }
        return sqrt(
            pairs.reduce(0) { $0 + ($1.1 * $1.0 * $1.0) } / weightSum
        )
    }

    private static func median(_ values: [Double]) -> Double {
        let sorted = values.filter(\.isFinite).sorted()
        guard !sorted.isEmpty else { return 0 }
        let middle = sorted.count / 2
        return sorted.count.isMultiple(of: 2)
            ? (sorted[middle - 1] + sorted[middle]) / 2
            : sorted[middle]
    }

    private static func huberCost(_ error: Double, threshold: Double) -> Double {
        error <= threshold
            ? 0.5 * error * error
            : threshold * (error - (0.5 * threshold))
    }

    private static func clamp(
        _ value: Double,
        to range: ClosedRange<Float>
    ) -> Double {
        min(max(value, Double(range.lowerBound)), Double(range.upperBound))
    }
}

private extension simd_float3x3 {
    var isUsableForProjection: Bool {
        columns.0.x.isFinite && columns.0.x > 0
            && columns.1.y.isFinite && columns.1.y > 0
            && columns.2.x.isFinite && columns.2.y.isFinite
    }
}

private extension SIMD2 where Scalar == Float {
    var isFinite: Bool { x.isFinite && y.isFinite }
}

private extension SIMD3 where Scalar == Float {
    var allComponentsAreFinite: Bool {
        x.isFinite && y.isFinite && z.isFinite
    }
}

import simd

/// One relationship between a point in a model-local coordinate system and
/// its measured position in another 3D coordinate system.
public struct ARHandPointCorrespondence: Sendable, Equatable {
    public let sourcePosition: SIMD3<Float>
    public let targetPosition: SIMD3<Float>
    public let weight: Float

    public init(
        sourcePosition: SIMD3<Float>,
        targetPosition: SIMD3<Float>,
        weight: Float = 1
    ) {
        self.sourcePosition = sourcePosition
        self.targetPosition = targetPosition
        self.weight = weight
    }
}

/// Controls robust whole-pose alignment of local 3D landmarks to measured
/// camera-space points.
public struct ARHandSimilarityAlignmentConfiguration: Sendable, Equatable {
    public let minimumCorrespondenceCount: Int
    public let robustIterationCount: Int
    public let minimumRobustThresholdInMeters: Float
    public let permittedScale: ClosedRange<Float>

    public init(
        minimumCorrespondenceCount: Int = 3,
        robustIterationCount: Int = 4,
        minimumRobustThresholdInMeters: Float = 0.008,
        permittedScale: ClosedRange<Float> = 0.5...2
    ) {
        self.minimumCorrespondenceCount = max(minimumCorrespondenceCount, 3)
        self.robustIterationCount = min(max(robustIterationCount, 0), 10)
        self.minimumRobustThresholdInMeters = max(
            minimumRobustThresholdInMeters,
            0.0001
        )

        let lower = max(permittedScale.lowerBound, 0.0001)
        let upper = max(permittedScale.upperBound, lower)
        self.permittedScale = lower...upper
    }
}

/// A proper 3D similarity transform: positive uniform scale, rotation without
/// reflection, and translation.
public struct ARHandSimilarityTransform: Sendable {
    public let scale: Float
    public let rotation: simd_quatf
    public let translation: SIMD3<Float>

    public init(
        scale: Float,
        rotation: simd_quatf,
        translation: SIMD3<Float>
    ) {
        self.scale = max(scale, 0)
        self.rotation = rotation.normalized
        self.translation = translation
    }

    /// A matrix that maps a source-local point into the target space.
    public var matrix: simd_float4x4 {
        let rotationMatrix = simd_float3x3(rotation)
        return simd_float4x4(
            SIMD4(rotationMatrix.columns.0 * scale, 0),
            SIMD4(rotationMatrix.columns.1 * scale, 0),
            SIMD4(rotationMatrix.columns.2 * scale, 0),
            SIMD4(translation, 1)
        )
    }

    public func transformPoint(_ point: SIMD3<Float>) -> SIMD3<Float> {
        translation + (rotation.act(point) * scale)
    }
}

/// Diagnostics for one fitted similarity transform. Residuals use the order
/// of the finite, positive-weight correspondences accepted by the solver.
public struct ARHandSimilarityAlignmentResult: Sendable {
    public let transform: ARHandSimilarityTransform
    public let rootMeanSquareErrorInMeters: Float
    public let medianErrorInMeters: Float
    public let maximumErrorInMeters: Float
    public let inlierCount: Int
    public let correspondenceCount: Int
    public let residualsInMeters: [Float]

    public init(
        transform: ARHandSimilarityTransform,
        rootMeanSquareErrorInMeters: Float,
        medianErrorInMeters: Float,
        maximumErrorInMeters: Float,
        inlierCount: Int,
        correspondenceCount: Int,
        residualsInMeters: [Float]
    ) {
        self.transform = transform
        self.rootMeanSquareErrorInMeters = rootMeanSquareErrorInMeters
        self.medianErrorInMeters = medianErrorInMeters
        self.maximumErrorInMeters = maximumErrorInMeters
        self.inlierCount = inlierCount
        self.correspondenceCount = correspondenceCount
        self.residualsInMeters = residualsInMeters
    }
}

/// Fits one hand-local 3D geometry to measured camera-space points.
///
/// The initial estimate is the weighted, proper similarity solution. A small
/// iteratively reweighted pass then reduces the influence of depth samples
/// that disagree with the majority of the hand geometry. No reflection is
/// permitted, so the source pose's chirality is preserved.
public enum ARHandSimilarityAligner {
    public static func align(
        _ correspondences: [ARHandPointCorrespondence],
        configuration: ARHandSimilarityAlignmentConfiguration = .init()
    ) -> ARHandSimilarityAlignmentResult? {
        let valid = correspondences.filter {
            $0.weight.isFinite && $0.weight > 0
                && $0.sourcePosition.isFinite
                && $0.targetPosition.isFinite
        }
        guard valid.count >= configuration.minimumCorrespondenceCount else {
            return nil
        }

        let baseWeights = valid.map { Double($0.weight) }
        var workingWeights = baseWeights
        guard var transform = solve(
            valid,
            weights: workingWeights,
            permittedScale: configuration.permittedScale
        ) else {
            return nil
        }

        for _ in 0..<configuration.robustIterationCount {
            let residuals = residuals(for: valid, transform: transform)
            let median = medianValue(residuals)
            let threshold = max(
                Double(configuration.minimumRobustThresholdInMeters),
                median * 2.5
            )

            workingWeights = zip(baseWeights, residuals).map { base, error in
                guard error > threshold else { return base }
                // Huber influence: an outlier still contributes weakly, which
                // is safer than dropping most points for a side-on hand.
                return base * (threshold / error)
            }

            guard let refined = solve(
                valid,
                weights: workingWeights,
                permittedScale: configuration.permittedScale
            ) else {
                break
            }
            transform = refined
        }

        let finalResiduals = residuals(for: valid, transform: transform)
        let median = medianValue(finalResiduals)
        let inlierThreshold = max(
            Double(configuration.minimumRobustThresholdInMeters) * 2,
            median * 2.5
        )
        let weightSum = baseWeights.reduce(0, +)
        let weightedSquaredError = zip(baseWeights, finalResiduals).reduce(0) {
            $0 + ($1.0 * $1.1 * $1.1)
        }

        return ARHandSimilarityAlignmentResult(
            transform: transform,
            rootMeanSquareErrorInMeters: Float(
                sqrt(weightedSquaredError / max(weightSum, .leastNonzeroMagnitude))
            ),
            medianErrorInMeters: Float(median),
            maximumErrorInMeters: Float(finalResiduals.max() ?? 0),
            inlierCount: finalResiduals.filter { $0 <= inlierThreshold }.count,
            correspondenceCount: valid.count,
            residualsInMeters: finalResiduals.map(Float.init)
        )
    }

    private static func solve(
        _ correspondences: [ARHandPointCorrespondence],
        weights: [Double],
        permittedScale: ClosedRange<Float>
    ) -> ARHandSimilarityTransform? {
        guard correspondences.count == weights.count else { return nil }
        let weightSum = weights.reduce(0, +)
        guard weightSum.isFinite, weightSum > .leastNonzeroMagnitude else {
            return nil
        }

        var sourceCentroid = SIMD3<Double>(repeating: 0)
        var targetCentroid = SIMD3<Double>(repeating: 0)
        for (correspondence, weight) in zip(correspondences, weights) {
            sourceCentroid += SIMD3<Double>(correspondence.sourcePosition)
                * weight
            targetCentroid += SIMD3<Double>(correspondence.targetPosition)
                * weight
        }
        sourceCentroid /= weightSum
        targetCentroid /= weightSum

        var covariance = simd_double3x3(
            SIMD3<Double>(repeating: 0),
            SIMD3<Double>(repeating: 0),
            SIMD3<Double>(repeating: 0)
        )
        var sourceVariance = 0.0
        var targetVariance = 0.0

        for (correspondence, weight) in zip(correspondences, weights) {
            let source = SIMD3<Double>(correspondence.sourcePosition)
                - sourceCentroid
            let target = SIMD3<Double>(correspondence.targetPosition)
                - targetCentroid
            sourceVariance += weight * simd_length_squared(source)
            targetVariance += weight * simd_length_squared(target)

            // Horn's quaternion form expects source * target^T when solving
            // the rotation that maps source points onto target points.
            covariance += weight * simd_double3x3(
                source * target.x,
                source * target.y,
                source * target.z
            )
        }

        guard sourceVariance.isFinite, targetVariance.isFinite,
              sourceVariance > 1e-12, targetVariance > 1e-12,
              let rotation = properRotation(from: covariance) else {
            return nil
        }

        var scaleNumerator = 0.0
        for (correspondence, weight) in zip(correspondences, weights) {
            let source = SIMD3<Double>(correspondence.sourcePosition)
                - sourceCentroid
            let target = SIMD3<Double>(correspondence.targetPosition)
                - targetCentroid
            scaleNumerator += weight * simd_dot(target, rotation.act(source))
        }

        let unconstrainedScale = scaleNumerator / sourceVariance
        guard unconstrainedScale.isFinite, unconstrainedScale > 0 else {
            return nil
        }
        let scale = min(
            max(unconstrainedScale, Double(permittedScale.lowerBound)),
            Double(permittedScale.upperBound)
        )
        let translation = targetCentroid
            - (rotation.act(sourceCentroid) * scale)
        let floatRotation = simd_quatf(
            ix: Float(rotation.imag.x),
            iy: Float(rotation.imag.y),
            iz: Float(rotation.imag.z),
            r: Float(rotation.real)
        )

        guard translation.isFinite else { return nil }
        return ARHandSimilarityTransform(
            scale: Float(scale),
            rotation: floatRotation,
            translation: SIMD3<Float>(translation)
        )
    }

    private static func properRotation(
        from covariance: simd_double3x3
    ) -> simd_quatd? {
        let m00 = covariance[0, 0]
        let m01 = covariance[1, 0]
        let m02 = covariance[2, 0]
        let m10 = covariance[0, 1]
        let m11 = covariance[1, 1]
        let m12 = covariance[2, 1]
        let m20 = covariance[0, 2]
        let m21 = covariance[1, 2]
        let m22 = covariance[2, 2]

        // Horn's symmetric 4x4 matrix, with quaternion order w, x, y, z.
        let matrix = [
            m00 + m11 + m22, m12 - m21, m20 - m02, m01 - m10,
            m12 - m21, m00 - m11 - m22, m01 + m10, m20 + m02,
            m20 - m02, m01 + m10, -m00 + m11 - m22, m12 + m21,
            m01 - m10, m20 + m02, m12 + m21, -m00 - m11 + m22,
        ]
        guard let eigenvector = largestEigenvector(ofSymmetric4x4: matrix)
        else {
            return nil
        }

        let quaternion = simd_quatd(
            ix: eigenvector[1],
            iy: eigenvector[2],
            iz: eigenvector[3],
            r: eigenvector[0]
        )
        guard quaternion.vector.isFinite,
              simd_length_squared(quaternion.vector) > 1e-12 else {
            return nil
        }
        return quaternion.normalized
    }

    /// Jacobi diagonalization is tiny and deterministic for this symmetric
    /// 4x4 problem, avoiding an additional linear-algebra dependency.
    private static func largestEigenvector(
        ofSymmetric4x4 input: [Double]
    ) -> [Double]? {
        guard input.count == 16, input.allSatisfy(\.isFinite) else {
            return nil
        }
        var matrix = input
        var eigenvectors = [
            1.0, 0, 0, 0,
            0, 1.0, 0, 0,
            0, 0, 1.0, 0,
            0, 0, 0, 1.0,
        ]

        func index(_ row: Int, _ column: Int) -> Int {
            (row * 4) + column
        }

        for _ in 0..<40 {
            var p = 0
            var q = 1
            var largest = abs(matrix[index(p, q)])
            for row in 0..<4 {
                for column in (row + 1)..<4 {
                    let candidate = abs(matrix[index(row, column)])
                    if candidate > largest {
                        largest = candidate
                        p = row
                        q = column
                    }
                }
            }
            if largest < 1e-12 { break }

            let app = matrix[index(p, p)]
            let aqq = matrix[index(q, q)]
            let apq = matrix[index(p, q)]
            let angle = 0.5 * atan2(2 * apq, aqq - app)
            let cosine = cos(angle)
            let sine = sin(angle)

            for k in 0..<4 where k != p && k != q {
                let mkp = matrix[index(k, p)]
                let mkq = matrix[index(k, q)]
                let rotatedP = (cosine * mkp) - (sine * mkq)
                let rotatedQ = (sine * mkp) + (cosine * mkq)
                matrix[index(k, p)] = rotatedP
                matrix[index(p, k)] = rotatedP
                matrix[index(k, q)] = rotatedQ
                matrix[index(q, k)] = rotatedQ
            }

            matrix[index(p, p)] = (cosine * cosine * app)
                - (2 * sine * cosine * apq)
                + (sine * sine * aqq)
            matrix[index(q, q)] = (sine * sine * app)
                + (2 * sine * cosine * apq)
                + (cosine * cosine * aqq)
            matrix[index(p, q)] = 0
            matrix[index(q, p)] = 0

            for row in 0..<4 {
                let vip = eigenvectors[index(row, p)]
                let viq = eigenvectors[index(row, q)]
                eigenvectors[index(row, p)] = (cosine * vip)
                    - (sine * viq)
                eigenvectors[index(row, q)] = (sine * vip)
                    + (cosine * viq)
            }
        }

        let largestIndex = (0..<4).max {
            matrix[index($0, $0)] < matrix[index($1, $1)]
        } ?? 0
        var result = (0..<4).map {
            eigenvectors[index($0, largestIndex)]
        }
        let length = sqrt(result.reduce(0) { $0 + ($1 * $1) })
        guard length.isFinite, length > 1e-12 else { return nil }
        for index in result.indices {
            result[index] /= length
        }
        return result
    }

    private static func residuals(
        for correspondences: [ARHandPointCorrespondence],
        transform: ARHandSimilarityTransform
    ) -> [Double] {
        correspondences.map {
            Double(simd_distance(
                transform.transformPoint($0.sourcePosition),
                $0.targetPosition
            ))
        }
    }

    private static func medianValue(_ values: [Double]) -> Double {
        guard !values.isEmpty else { return 0 }
        let sorted = values.sorted()
        let middle = sorted.count / 2
        if sorted.count.isMultiple(of: 2) {
            return (sorted[middle - 1] + sorted[middle]) / 2
        }
        return sorted[middle]
    }
}

private extension SIMD3 where Scalar == Float {
    var isFinite: Bool {
        x.isFinite && y.isFinite && z.isFinite
    }
}

private extension SIMD3 where Scalar == Double {
    var isFinite: Bool {
        x.isFinite && y.isFinite && z.isFinite
    }
}

private extension SIMD4 where Scalar == Double {
    var isFinite: Bool {
        x.isFinite && y.isFinite && z.isFinite && w.isFinite
    }
}

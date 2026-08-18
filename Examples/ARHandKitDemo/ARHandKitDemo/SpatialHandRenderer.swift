import ARHandKit
import RealityKit
import UIKit
import simd

/// Demo-only RealityKit rendering for ARHandKit's world-space observations.
struct SpatialHandPose {
    let joints: [ARHandJointName: SIMD3<Float>]

    nonisolated init(_ hand: ARHand) {
        joints = hand.joints.compactMapValues(\.worldPosition)
    }
}

@MainActor
final class SpatialHandRenderer {
    private let anchor = AnchorEntity(world: .zero)
    private let jointMesh = MeshResource.generateSphere(radius: 0.005)
    private let boneMesh = MeshResource.generateBox(
        size: SIMD3(0.004, 1, 0.004)
    )

    private var jointEntities: [JointKey: ModelEntity] = [:]
    private var boneEntities: [BoneKey: ModelEntity] = [:]

    func install(in view: ARView) {
        guard anchor.parent == nil else { return }
        view.scene.addAnchor(anchor)
    }

    func render(_ hands: [SpatialHandPose], isVisible: Bool) {
        anchor.isEnabled = isVisible
        guard isVisible else { return }

        jointEntities.values.forEach { $0.isEnabled = false }
        boneEntities.values.forEach { $0.isEnabled = false }

        for (handIndex, hand) in hands.enumerated() {
            renderJoints(hand, handIndex: handIndex)
            renderBones(hand, handIndex: handIndex)
        }
    }

    private func renderJoints(
        _ hand: SpatialHandPose,
        handIndex: Int
    ) {
        for (name, worldPosition) in hand.joints {
            let key = JointKey(handIndex: handIndex, name: name)
            let entity = jointEntities[key] ?? makeJointEntity(
                for: key,
                handIndex: handIndex
            )

            entity.position = worldPosition
            entity.model?.materials = [material(for: handIndex)]
            entity.isEnabled = true
        }
    }

    private func renderBones(
        _ hand: SpatialHandPose,
        handIndex: Int
    ) {
        for connection in ARHandSkeleton.connections {
            guard let start = hand.joints[connection.start],
                  let end = hand.joints[connection.end] else {
                continue
            }

            let offset = end - start
            let length = simd_length(offset)
            guard length.isFinite, length > 0.0001 else { continue }

            let key = BoneKey(
                handIndex: handIndex,
                connection: connection
            )
            let entity = boneEntities[key] ?? makeBoneEntity(
                for: key,
                handIndex: handIndex
            )

            entity.transform = Transform(
                scale: SIMD3(1, length, 1),
                rotation: simd_quatf(
                    from: SIMD3(0, 1, 0),
                    to: offset / length
                ),
                translation: (start + end) / 2
            )
            entity.model?.materials = [material(for: handIndex)]
            entity.isEnabled = true
        }
    }

    private func makeJointEntity(
        for key: JointKey,
        handIndex: Int
    ) -> ModelEntity {
        let entity = ModelEntity(
            mesh: jointMesh,
            materials: [material(for: handIndex)]
        )
        jointEntities[key] = entity
        anchor.addChild(entity)
        return entity
    }

    private func makeBoneEntity(
        for key: BoneKey,
        handIndex: Int
    ) -> ModelEntity {
        let entity = ModelEntity(
            mesh: boneMesh,
            materials: [material(for: handIndex)]
        )
        boneEntities[key] = entity
        anchor.addChild(entity)
        return entity
    }

    private func material(for handIndex: Int) -> SimpleMaterial {
        let color: UIColor = handIndex.isMultiple(of: 2)
            ? .systemPink
            : .systemTeal
        return SimpleMaterial(
            color: color,
            isMetallic: false
        )
    }
}

private struct JointKey: Hashable {
    let handIndex: Int
    let name: ARHandJointName
}

private struct BoneKey: Hashable {
    let handIndex: Int
    let connection: ARHandSkeletonConnection
}

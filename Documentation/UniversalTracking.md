# Universal tracking format

ARHandKit providers publish `ARHandTrackingResult`. Rendering, gesture logic,
and application code should depend on this result rather than provider SDK
types.

## Result hierarchy

```text
ARHandTrackingResult
├── mode: ARHandTrackingMode
├── frame: ARHandFrameMetadata
├── detectionState: ARHandDetectionState
└── hands: [ARHand]
    ├── chirality + optional chirality confidence
    └── joints: [ARHandJointName: ARHandJoint]
        ├── imagePosition
        ├── cameraPosition? / worldPosition?
        ├── localModelPosition?
        ├── detector confidence / visibility / presence
        ├── depth evidence?
        └── positionSource?
```

All providers use `ARHandJointName`, the common 21-joint topology. A joint can
exist with a 2D image position but no spatial position. This is expected when
scene depth or alignment is unavailable and is preferable to discarding the
detector result.

## Coordinates

| Value | Convention |
| --- | --- |
| `imagePosition` | Native AR camera image, normalized `0...1`, upper-left origin |
| `cameraPosition` | ARKit camera space in meters: +X right, +Y up, visible points along -Z |
| `worldPosition` | Current AR session world space in meters |
| `localModelPosition` | Provider-owned hand-local space; not camera or AR world space |

`positionSource` explains the spatial value instead of forcing callers to infer
it from which fields happen to be present. `depth` describes the synchronized
person-depth sample at the 2D landmark. That sample may originate from
`.sceneDepth`, `.smoothedSceneDepth`, or `.personSegmentationWithDepth`, as
recorded by `depthFrame.source`. LiDAR sources use a separate person mask;
Person mode directly samples ARKit's already-segmented depth. For MediaPipe
reprojection, the sample supports the shared metric scale but the final joint
is not snapped to the sampled skin surface.

## Hand identity and transforms

`ARHand` intentionally has no persistent identifier. Neither current provider
guarantees stable hand ordering across frames. Applications must not use the
array index as identity.

The current format publishes positions, not anatomical joint rotations. A full
joint transform would require estimating an underconstrained twist and should
not be presented as measured data. A future optional temporal/kinematic layer
can add derived transforms with explicit provenance.

## Provider behavior observed so far

| Mode | Strongest case | Current limitation |
| --- | --- | --- |
| `visionHumanStencil` | Stable open hand facing the camera with little self-occlusion | Hidden landmarks can acquire an occluding skin surface; chirality can flip |
| `mediaPipeReprojection` | Coherent fingers and chirality during finger self-occlusion | Global hand pose has some offset and jitter |

These are physical-device observations, not guarantees. ARHandKit exposes the
mode and evidence so an application can choose its own tradeoff.

# ARHandKit

ARHandKit is a Swift package for spatial hand tracking on iOS. It supports
ARKit's scene depth, smoothed scene depth, and person segmentation with depth.

It exposes one renderer-independent `ARHandTrackingResult` format for Apple's
Vision + ARKit pipeline and optional landmark providers such as MediaPipe. All
providers describe the same hand, 21 joint names, coordinate conventions,
confidence evidence, and spatial-position provenance.

The native provider combines Vision's 2D hand points with a selected ARKit
person-depth source. The optional MediaPipe reference
provider preserves a coherent inferred hand shape through finger
self-occlusion and aligns it into AR space. ARHandKit runs on iOS 17 or later;
device requirements depend on the selected depth source.

ARHandKit is in early development. Its API and tracking behavior are not yet stable or ready for production use.

## Tracking modes

| Mode | Best observed behavior | Main limitation |
| --- | --- | --- |
| Vision + Human Stencil | Most stable for an open, camera-facing hand | Self-occlusion and chirality flips |
| MediaPipe reprojection | Better finger geometry through occlusion and better chirality | Some global offset and jitter |

MediaPipe reprojection uses a private depth-based initializer, then fits the
model's coherent geometry to its calibrated image landmarks. The initializer
is an implementation detail rather than a second public tracking mode.

See [Universal tracking format](Documentation/UniversalTracking.md) for the
data contract and [Optional MediaPipe provider](Documentation/MediaPipeSetup.md)
for complete setup instructions.

## Native Vision pipeline

Each submitted `ARFrame` is processed independently:

1. Vision detects up to the configured number of hands and returns normalized 2D landmarks.
2. ARHandKit copies the selected depth map and optional depth confidence. For LiDAR sources, it also copies the synchronized person-segmentation mask; Person depth is already segmented by ARKit and skips that copy.
3. For each landmark, it searches a local neighborhood, finds the nearest valid person depth, and averages samples within a configurable foreground band. LiDAR samples are gated by the separate mask; Person samples are used directly.
4. The selected depth is unprojected with the camera intrinsics and transformed into AR world space.

Application code should consume `ARHandVisionProvider.trackingUpdates`, which
publishes universal `ARHand` and `ARHandJoint` values while retaining 2D joints
whose spatial localization is unavailable. The provider-specific
`visionUpdates` stream remains available for diagnostic overlays.

There is currently no cross-frame smoothing, stable hand identity, chirality correction, palm-relative filtering, bone-length correction, or inferred-joint reconstruction. This keeps the result easy to inspect: every published stencil joint is a measurement derived from the current frame.

The included `ARHandKitDemo` can switch between supported depth sources and
display RGB, selected depth, available depth confidence, or the separate person
mask used by the LiDAR sources.
It also draws the reconstructed world-space skeleton in RealityKit. Hand
occlusion is an optional presentation feature and does not affect depth
processing.

The demo also contains the optional `ARHandMediaPipeProvider` reference adapter.
It caches the exact AR source frame for every asynchronous request and publishes
the same `ARHandTrackingResult` consumed by the RealityKit renderer. MediaPipe
is not linked into the core Swift Package product. See the
[MediaPipe setup guide](Documentation/MediaPipeSetup.md) and
[demo instructions](Examples/ARHandKitDemo/README.md).

## Requirements

- iOS 17 or later
- ARKit rear-camera world tracking
- Support for the selected depth source
- LiDAR for `.sceneDepth` and `.smoothedSceneDepth`; no LiDAR requirement for
  `.personSegmentationWithDepth`
- A camera usage description in the host app's Info.plist

## Adding the Package

In Xcode, choose **File → Add Package Dependencies** and enter:

```text
https://github.com/AdamYuzhenZhang/ARHandKit
```

While the API is under active development, select the `main` branch. Tagged semantic-version releases will be added once the public API stabilizes.

## Universal API

The host app owns the `ARSession` and forwards its frames to ARHandKit:

```swift
import ARHandKit
import ARKit

let configuration = ARHandVisionConfiguration(
    maximumHandCount: 2,
    depthSource: .personSegmentationWithDepth,
    humanStencil: .init(
        neighborhoodRadius: 5,
        foregroundDepthBand: 0.10
    )
)
let provider = ARHandVisionProvider(configuration: configuration)

let session = ARSession()
session.run(try configuration.makeARWorldTrackingConfiguration())

// From ARSessionDelegate:
provider.submit(
    frame,
    orientation: ARHandImageOrientation.backCamera(for: interfaceOrientation)
)

// From a task owned by your app:
for await result in provider.trackingUpdates {
    for hand in result.hands {
        guard let indexTip = hand[.indexTip]?.worldPosition else { continue }
        print("index tip in AR world:", indexTip)
    }
}
```

Both built-in and optional providers conform to `ARHandTrackingProvider`:

```swift
func consume(_ provider: any ARHandTrackingProvider) async {
    for await result in provider.trackingUpdates {
        print(result.mode, result.hands.count)
    }
}
```

Provider-specific controls remain strongly typed rather than being reduced to
an unvalidated dictionary:

```swift
let choice: ARHandTrackingProviderConfiguration = .mediaPipe(
    .init(
        maximumHandCount: 2,
        minimumDetectionConfidence: 0.55,
        minimumPresenceConfidence: 0.5,
        minimumTrackingConfidence: 0.6,
        depthSource: .personSegmentationWithDepth
    )
)
```

The app constructs the provider selected by `choice`. Vision is shipped by the
Swift Package; MediaPipe uses the optional CocoaPods-backed reference adapter.

`maximumHandCount` is clamped to `1...6`. The Human Stencil defaults use an 11×11 window and a 10 cm foreground band. Low ARKit depth confidence is preserved as metadata rather than rejected because valid fingertip samples are often marked low confidence.

ARHandKit exposes the three corresponding Apple depth choices:

| `ARHandDepthSource` | Best use |
| --- | --- |
| `.personSegmentationWithDepth` | Recommended default; provides already-segmented person depth on the broadest range of devices |
| `.sceneDepth` | Raw LiDAR depth when minimum sensor latency matters |
| `.smoothedSceneDepth` | Temporally smoothed LiDAR depth when stability matters more than latency |

Use `.sceneDepth` when lower temporal latency is more important:

```swift
let lowLatencyTracking = ARHandVisionConfiguration(
    depthSource: .sceneDepth
)
```

Person segmentation with depth is the default because ARKit has already
limited this depth product to person pixels:

```swift
let recommendedTracking = ARHandVisionConfiguration(
    depthSource: .personSegmentationWithDepth
)
```

This option enables Apple's `.personSegmentationWithDepth` frame semantic,
reads `ARFrame.estimatedDepthData`, and does not copy or reapply the redundant
`segmentationBuffer`. On a LiDAR-equipped device, ARKit automatically makes
its LiDAR scene-depth path available alongside this semantic and may reuse or
fuse that sensor depth for person pixels. On a supported device without LiDAR,
ARKit produces the person-depth estimate from the camera and Neural Engine.
ARKit chooses the implementation; there is no public switch that forces the
camera-only path on a LiDAR device.

Person segmentation with depth does not include an `ARDepthData` confidence
map. Check
`ARHandKitSupport.current.supports(.personSegmentationWithDepth)` before
starting a session. See Apple's
[people-occlusion documentation](https://developer.apple.com/documentation/arkit/arconfiguration/framesemantics-swift.struct/personsegmentationwithdepth)
and [ARKit 4 depth explanation](https://developer.apple.com/videos/play/wwdc2020/10611/).

Every `ARHandTrackingResult` contains package-owned values associated with one
matched source `ARFrame`. Depth, camera positions, model-local positions, and
world positions are measured in meters. There are no stable cross-frame hand
IDs and no inferred joint rotations in the current API.

The selected source is always explicit: read
`ARHandVisionConfiguration.depthSource` before starting, or
`ARHandTrackingResult.depthFrame?.source` on each published frame.

Alternative landmark providers can use `ARHandFrameSnapshot` and
`ARHandHumanStencilDepthSampler` to obtain synchronized metric camera points,
then pass local-to-camera correspondences to `ARHandSimilarityAligner`. The
aligner returns a positive uniform scale, a proper rotation, translation, and
fit residual diagnostics. It is renderer-independent and does not depend on
MediaPipe.

When paired local 3D and calibrated 2D landmarks are available,
`ARHandReprojectionAligner` can refine an initial camera-space pose by robustly
minimizing pixel error. Optional synchronized depth determines the otherwise
ambiguous shared scale of the hand and camera-relative translation. The solver
is explicitly seeded, allowing clients to swap in a different initializer or
pose method without changing their frame and sampling pipeline.

The demo validates that metric scale per joint against the synchronized Human
Stencil samples. It distinguishes aligned joints at similar depth, behind the
sampled foreground surface, or incorrectly in front, and exposes a closest-joint
scale candidate without applying a hidden correction.

## Method and Limitations

For `.sceneDepth` and `.smoothedSceneDepth`, the stencil sampler follows the
lightweight rule demonstrated by Olivier Goguel's
[realtimehand](https://github.com/ogoguel/realtimehand): gate a local depth
neighborhood with the human stencil, locate its nearest depth, then average
foreground samples within a small band. ARHandKit implements that rule natively
using `ARFrame.segmentationBuffer`. For `.personSegmentationWithDepth`, it runs
the same local depth selection directly on `ARFrame.estimatedDepthData` because
Apple has already limited that product to person pixels.

`personSegmentationWithDepth` describes visible person surfaces. Its underlying
depth implementation can differ by device, and ARKit does not expose which
inputs it fused for a particular frame. Like scene depth, it cannot reconstruct
an anatomical joint hidden behind another visible part of the hand.

Person segmentation distinguishes people from background, not individual
hands, fingers, or people. It therefore removes many background outliers but
cannot resolve finger self-occlusion or determine which foreground surface
owns an overlapping landmark. Vision chirality can also be inconsistent, and
the ordering of multiple observations is not a stable hand identity.

ARHandKit is an independent native implementation built directly on Vision and ARKit; it does not copy realtimehand's Unity code.

## License

ARHandKit is available under the MIT License. See [LICENSE](LICENSE) for details.

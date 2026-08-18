# ARHandKit

ARHandKit is a Swift package for LiDAR-assisted spatial hand tracking on iOS.

It exposes one renderer-independent `ARHandTrackingResult` format for Apple's
Vision + ARKit pipeline and optional landmark providers such as MediaPipe. All
providers describe the same hand, 21 joint names, coordinate conventions,
confidence evidence, and spatial-position provenance.

The native provider combines Vision's 2D hand points with ARKit scene depth and
person segmentation. The optional MediaPipe reference provider preserves a
coherent inferred hand shape through finger self-occlusion and aligns it into
AR space. ARHandKit is intended for LiDAR-capable iPhone and iPad devices
running iOS 17 or later.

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
2. ARHandKit copies the selected scene-depth map, depth confidence, and person-segmentation mask from that frame.
3. For each landmark, it searches a local masked neighborhood, finds the nearest human depth, and averages masked samples within a configurable foreground band.
4. The selected depth is unprojected with the camera intrinsics and transformed into AR world space.

Application code should consume `ARHandVisionProvider.trackingUpdates`, which
publishes universal `ARHand` and `ARHandJoint` values while retaining 2D joints
whose spatial localization is unavailable. The provider-specific
`visionUpdates` stream remains available for diagnostic overlays.

There is currently no cross-frame smoothing, stable hand identity, chirality correction, palm-relative filtering, bone-length correction, or inferred-joint reconstruction. This keeps the result easy to inspect: every published stencil joint is a measurement derived from the current frame.

The included `ARHandKitDemo` overlays Vision landmarks on the live camera and can display RGB, depth, depth confidence, or the person mask. It also draws the reconstructed world-space skeleton in RealityKit. Hand occlusion is an optional presentation feature and does not affect depth processing.

The demo also contains the optional `ARHandMediaPipeProvider` reference adapter.
It caches the exact AR source frame for every asynchronous request and publishes
the same `ARHandTrackingResult` consumed by the RealityKit renderer. MediaPipe
is not linked into the core Swift Package product. See the
[MediaPipe setup guide](Documentation/MediaPipeSetup.md) and
[demo instructions](Examples/ARHandKitDemo/README.md).

## Requirements

- iOS 17 or later
- A LiDAR-capable iPhone or iPad
- Support for ARKit scene depth and person segmentation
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
    depthSource: .smoothedSceneDepth,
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
        depthSource: .smoothedSceneDepth
    )
)
```

The app constructs the provider selected by `choice`. Vision is shipped by the
Swift Package; MediaPipe uses the optional CocoaPods-backed reference adapter.

`maximumHandCount` is clamped to `1...6`. The Human Stencil defaults use an 11×11 window and a 10 cm foreground band. Low ARKit depth confidence is preserved as metadata rather than rejected because valid fingertip samples are often marked low confidence.

`smoothedSceneDepth` is the default because it is generally steadier. Use `.sceneDepth` when lower temporal latency is more important:

```swift
let lowLatencyTracking = ARHandVisionConfiguration(
    depthSource: .sceneDepth
)
```

Every `ARHandTrackingResult` contains package-owned values associated with one
matched source `ARFrame`. Depth, camera positions, model-local positions, and
world positions are measured in meters. There are no stable cross-frame hand
IDs and no inferred joint rotations in the current API.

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

The stencil sampler follows the lightweight depth rule demonstrated by Olivier Goguel's [realtimehand](https://github.com/ogoguel/realtimehand): gate a local environment-depth neighborhood with the human stencil, locate its nearest depth, then average foreground samples within a small band. ARHandKit implements that rule natively using `ARFrame.segmentationBuffer`.

The person mask distinguishes people from background, not individual hands, fingers, or people. It therefore removes many background outliers but cannot resolve finger self-occlusion or determine which foreground surface owns an overlapping landmark. Vision chirality can also be inconsistent, and the ordering of multiple observations is not a stable hand identity.

ARHandKit is an independent native implementation built directly on Vision and ARKit; it does not copy realtimehand's Unity code.

## License

ARHandKit is available under the MIT License. See [LICENSE](LICENSE) for details.

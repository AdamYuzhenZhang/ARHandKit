# ARHandKitDemo

The demo can run either ARHandKit's native Vision provider or the optional
synchronized MediaPipe provider. Both can use LiDAR scene depth or ARKit's
person segmentation with depth and publish the same `ARHandTrackingResult`;
provider-specific frames remain available only for diagnostic overlays.

## Open and run

MediaPipe's iOS SDK is distributed through CocoaPods. From this directory:

```sh
brew install cocoapods
pod install
open ARHandKitDemo.xcworkspace
```

Download `hand_landmarker.task` from Google's
[Hand Landmarker guide for iOS](https://developers.google.com/edge/mediapipe/solutions/vision/hand_landmarker/ios)
and place it at `ARHandKitDemo/Models/hand_landmarker.task`. The model, Pods,
and generated workspace are intentionally not committed.

Always open `ARHandKitDemo.xcworkspace`, not the `.xcodeproj`, after installing
the pods. Choose a physical iPhone target, build the app, and select
**MediaPipe** in the Tracker control.

Use the **Depth source** control to select Apple's three relevant paths:
**Raw LiDAR** (`sceneDepth`), **Smooth LiDAR** (`smoothedSceneDepth`), or
**Person** (`personSegmentationWithDepth`). Changing this control recreates the
demo's immutable provider and restarts its AR session.

**Person** is the default and recommended choice for this hand-tracking
pipeline. It supplies already-segmented person depth, so ARHandKit samples it
directly without copying or reapplying a separate mask. On LiDAR phones, ARKit
automatically uses its scene-depth capability alongside
people occlusion; on supported non-LiDAR phones, it estimates person depth from
the camera. ARKit does not expose a switch to force either implementation.

In Vision mode, select **Depth** under Camera data to visualize the chosen map.
Person segmentation with depth has no confidence map, so the Confidence option
is hidden for that source. The Person-mask view is also hidden because that
source does not retain a redundant standalone mask.

The MediaPipe view displays:

- its 21 normalized image landmarks over the camera;
- its handedness classification and confidence;
- its hand-local 3D landmarks in a side-view inset; and
- a white ring around each landmark with valid Human Stencil depth from the
  matched AR source frame;
- a depth-colored cross for each aligned 3D joint: green is within 15 mm of
  its matched stencil depth, cyan is deeper, red is closer to the camera, and
  orange has no valid stencil sample;
- its complete local 3D geometry aligned and rendered in ARKit world space; and
- exact-frame matching, delivery delay, depth/mask availability, stencil
  sample counts, pixel/depth residuals, fitted scale and center, and inference
  round-trip time in the Details panel.

The local 3D result is a model prediction in meters around the hand's geometric
center. The demo registers it to ARKit by fitting one positive uniform scale,
proper rotation, and translation to the synchronized Human Stencil camera
points. That one transform moves all 21 model joints into AR world space; it
does not replace individual model joints with raw LiDAR positions.

The reprojection method first fits MediaPipe's local 3D geometry to
its native-camera 2D landmarks using the matched ARKit intrinsics, then uses
Human Stencil depth to recover metric scale. This avoids treating the visible
skin surface measured by scene depth as if it were the anatomical center of a
MediaPipe joint. A direct depth fit is used privately to initialize the solver;
it is not exposed as a second result. Colored crosses show the fitted 3D result
projected back into the camera image.

The Details panel also reports the signed depth difference for every aligned
hand, defined as `aligned depth - stencil depth`. A positive value is deeper
than the sampled foreground surface; a negative value is closer to the camera.
It identifies the closest measured stencil joint and reports the scale that
would place that same aligned joint at the measured depth while preserving all
2D reprojections. This closest-anchor scale is diagnostic only: the demo does
not apply it until physical-device results show that a systematic correction is
needed.

The provider does not yet use an explicit self-occlusion constraint, cross-frame
smoothing, stable hand IDs, or anatomical per-joint orientation transforms.

## Frame synchronization

MediaPipe live-stream results arrive asynchronously. For every accepted
MediaPipe input, the demo deep-copies the same AR frame's selected depth map,
optional confidence map, source-required person mask, intrinsics, camera
transform, and timestamp into a small bounded cache. Person depth needs no
separate mask. The callback looks up that exact
timestamp and samples Human Stencil depth from the matched snapshot—not from
the newest AR frame.

The Details panel distinguishes:

- source-to-delivery delay in AR frames and AR timestamp milliseconds; and
- wall-clock MediaPipe inference round-trip time.

ARHandKit's smoothed depth may itself contain temporal smoothing performed by
ARKit; that internal age is not included in the reported callback delay.

## Experiment boundary

The reference `ARHandMediaPipeProvider` uses `MediaPipeTasksVision` in
live-stream mode and accepts `ARHandMediaPipeConfiguration` for hand count,
detection/presence/tracking thresholds, depth sampling, and source
frame cache size. It conforms to the public `ARHandTrackingProvider` protocol.

The provider source and diagnostic overlays remain in the CocoaPods-backed demo
target; the public ARHandKit product has no MediaPipe dependency. The core
package owns the universal values, provider protocol, frame snapshot, Human
Stencil sampler, similarity solver, and reprojection solver used by the
adapter. See the repository's
[MediaPipe setup guide](../../Documentation/MediaPipeSetup.md) to reuse it.

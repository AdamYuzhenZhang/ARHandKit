# Optional MediaPipe provider

ARHandKit's core product remains a dependency-free Swift Package built on Apple
frameworks. Google's official iOS Hand Landmarker SDK is distributed through
CocoaPods, so the MediaPipe provider is an optional app-target integration
rather than a dependency of the `ARHandKit` product.

The reference implementation is
[`ARHandMediaPipeProvider`](../Examples/ARHandKitDemo/ARHandKitDemo/Integrations/MediaPipe/ARHandMediaPipeProvider.swift).
It conforms to `ARHandTrackingProvider`, caches the exact AR source frame for
each asynchronous request, and publishes `ARHandTrackingResult`.

## 1. Add the dependencies

Add ARHandKit through Xcode's **File → Add Package Dependencies** using:

```text
https://github.com/AdamYuzhenZhang/ARHandKit
```

Create a `Podfile` beside the app project:

```ruby
platform :ios, '17.0'

target 'YourApp' do
  use_frameworks!
  pod 'MediaPipeTasksVision'
end
```

Then run:

```sh
pod install
open YourApp.xcworkspace
```

Always open the generated workspace, not the project. Google documents
`MediaPipeTasksVision` as a CocoaPods dependency in its
[Hand Landmarker guide for iOS](https://developers.google.com/edge/mediapipe/solutions/vision/hand_landmarker/ios).

## 2. Add the model and provider

Download a compatible `hand_landmarker.task` model from Google's
[Hand Landmarker guide for iOS](https://developers.google.com/edge/mediapipe/solutions/vision/hand_landmarker/ios).
Add it to the app target and verify **Target Membership** so `Bundle.main` can
find it. ARHandKit does not redistribute this Google model.

Copy the reference provider source into the app target, or use the demo's
implementation as the template for a provider maintained by the app. It is
kept out of the Swift Package target because an SPM target cannot declare the
host application's CocoaPods dependency.

The provider accepts all MediaPipe-specific controls without leaking Google
types into application code:

```swift
let mediaPipeConfiguration = ARHandMediaPipeConfiguration(
    maximumHandCount: 2,
    minimumDetectionConfidence: 0.5,
    minimumPresenceConfidence: 0.5,
    minimumTrackingConfidence: 0.5,
    depthSource: .personSegmentationWithDepth,
    humanStencil: .init(
        neighborhoodRadius: 5,
        foregroundDepthBand: 0.10
    ),
    sourceFrameCacheCapacity: 8
)

let modelURL = Bundle.main.url(
    forResource: "hand_landmarker",
    withExtension: "task"
)!
let provider = try ARHandMediaPipeProvider(
    modelPath: modelURL.path,
    configuration: mediaPipeConfiguration
)
```

An app that exposes provider selection can keep the choice and its parameters
in one public value:

```swift
let choice: ARHandTrackingProviderConfiguration = useMediaPipe
    ? .mediaPipe(mediaPipeConfiguration)
    : .vision(
        .init(
            maximumHandCount: 2,
            depthSource: .personSegmentationWithDepth
        )
    )

let selectedProvider: any ARHandTrackingProvider
switch choice {
case .vision(let configuration):
    selectedProvider = ARHandVisionProvider(configuration: configuration)
case .mediaPipe(let configuration):
    selectedProvider = try ARHandMediaPipeProvider(
        modelPath: modelURL.path,
        configuration: configuration
    )
}
```

Use `choice.makeARWorldTrackingConfiguration()` for the AR session. This keeps
provider selection unified without hiding controls unique to either
implementation.

## 3. Run the AR session and consume universal results

Both providers require ARKit world tracking and the selected depth semantics.
LiDAR sources also enable person segmentation;
`.personSegmentationWithDepth` uses Apple's semantic of the same name, which
supplies already-segmented person depth without requiring a separate retained
mask:

```swift
let session = ARSession()
session.run(
    try mediaPipeConfiguration.makeARWorldTrackingConfiguration()
)

provider.setEnabled(true)

Task {
    for await result in provider.trackingUpdates {
        for hand in result.hands {
            if let tip = hand[.indexTip]?.worldPosition {
                print("index tip in AR world:", tip)
            }
        }
    }
}

// From ARSessionDelegate:
provider.submit(
    frame,
    orientation: ARHandImageOrientation.backCamera(
        for: interfaceOrientation
    )
)
```

Call `finish()` when the owning session ends.

For most applications, construct either provider configuration with
`depthSource: .personSegmentationWithDepth`. It is ARHandKit's default because
ARKit has already limited its depth product to person pixels, allowing
ARHandKit to skip a redundant mask copy and gate. ARKit uses its scene-depth
capability on LiDAR devices and its camera-based estimate on other supported
devices; the framework does not expose an implementation override. The
reference adapter receives the same `ARHandDepthFrame` shape and runs the same
sampler and reprojection code, but the frame's confidence map and separate
person mask are `nil`.

## Alignment

The reference provider preserves MediaPipe's coherent model geometry, fits it
to the calibrated camera image, and uses synchronized Human Stencil depth to
resolve metric scale. A direct depth similarity fit supplies only the private
initial pose for the reprojection solver; it is not published as a tracking
mode because visible skin depth does not represent anatomical joint centers.

MediaPipe live-stream inference is asynchronous and ignores new input while it
is busy. The reference provider uses monotonically increasing AR timestamps and
a bounded source-frame cache so every returned pose is paired with its own
camera intrinsics, depth, source-required person mask, and camera-to-world
transform. Person depth itself does not require a separate mask.

## Privacy and third-party components

MediaPipe is optional and is not downloaded, linked, or bundled by the
ARHandKit Swift Package. Apps that enable it are responsible for reviewing
Google's SDK and model terms, documenting the dependency, and obtaining any
consent appropriate for their use. Google's MediaPipe repository states that
image inputs are processed on-device while Tasks APIs may send performance and
utilization metrics; verify the current policy before shipping:
[MediaPipe privacy](https://github.com/google-ai-edge/mediapipe#privacy).

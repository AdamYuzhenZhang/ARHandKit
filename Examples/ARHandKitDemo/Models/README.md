# MediaPipe model

The MediaPipe model is intentionally not stored in this repository. Download
`hand_landmarker.task` from Google's official
[Hand Landmarker guide for iOS](https://developers.google.com/edge/mediapipe/solutions/vision/hand_landmarker/ios),
place it in this directory, and ensure it belongs to the `ARHandKitDemo` target.

Create the `Models` directory inside the app target and place the file at:

```text
ARHandKitDemo/Models/hand_landmarker.task
```

Model files with the `.task` extension are ignored by Git.

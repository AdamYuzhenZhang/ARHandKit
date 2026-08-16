# ARHandKit

ARHandKit is a native Swift package for LiDAR-assisted spatial localization of Vision hand landmarks on iOS.

The package combines the 2D hand landmarks detected by Apple Vision with ARKit scene depth to estimate hand-joint positions in AR world space. It is intended for LiDAR-capable iPhone and iPad devices running iOS 17 or later.

ARHandKit is in early development. Its API and tracking behavior are not yet stable or ready for production use.

## Acknowledgements

ARHandKit is inspired by Olivier Goguel's MIT-licensed [realtimehand](https://github.com/ogoguel/realtimehand) Unity package, which demonstrates combining Vision hand landmarks with AR depth to reconstruct hand joints in world space. ARHandKit is an independent native Swift implementation built directly on Vision and ARKit.

## License

ARHandKit is available under the MIT License. See [LICENSE](LICENSE) for details.

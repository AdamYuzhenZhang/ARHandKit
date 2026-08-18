import ImageIO
import UIKit

/// Utilities for describing the rear camera's pixel-buffer orientation to
/// Vision.
public enum ARHandImageOrientation {
    /// Returns the EXIF orientation for an unmirrored rear-camera image.
    public static func backCamera(
        for interfaceOrientation: UIInterfaceOrientation
    ) -> CGImagePropertyOrientation {
        switch interfaceOrientation {
        case .portrait:
            .right
        case .portraitUpsideDown:
            .left
        case .landscapeLeft:
            .up
        case .landscapeRight:
            .down
        default:
            .right
        }
    }
}

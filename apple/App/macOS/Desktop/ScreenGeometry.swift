import CoreGraphics
import Foundation

/// Pure geometry helpers for desktop windows (unit-tested, no AppKit).
enum ScreenGeometry {
    /// Rect that fills `container` with content of `contentSize`, cropping the overflow.
    static func aspectFill(_ contentSize: CGSize, in container: CGRect) -> CGRect {
        guard contentSize.width > 0, contentSize.height > 0, container.width > 0, container.height > 0 else {
            return container
        }
        let scale = max(container.width / contentSize.width, container.height / contentSize.height)
        let size = CGSize(width: contentSize.width * scale, height: contentSize.height * scale)
        return CGRect(
            x: container.midX - size.width / 2,
            y: container.midY - size.height / 2,
            width: size.width,
            height: size.height
        )
    }

    /// Rect that fits content inside `container`, letterboxing as needed.
    static func aspectFit(_ contentSize: CGSize, in container: CGRect) -> CGRect {
        guard contentSize.width > 0, contentSize.height > 0, container.width > 0, container.height > 0 else {
            return container
        }
        let scale = min(container.width / contentSize.width, container.height / contentSize.height)
        let size = CGSize(width: contentSize.width * scale, height: contentSize.height * scale)
        return CGRect(
            x: container.midX - size.width / 2,
            y: container.midY - size.height / 2,
            width: size.width,
            height: size.height
        )
    }

    /// Fraction of the content cropped away by aspect-fill (0 = none).
    static func cropFraction(_ contentSize: CGSize, in container: CGRect) -> Double {
        let filled = aspectFill(contentSize, in: container)
        guard filled.width > 0, filled.height > 0 else { return 0 }
        let visible = (container.width * container.height) / (filled.width * filled.height)
        return max(0, 1 - Double(visible))
    }

    /// Video size after applying a track's preferred transform (rotation).
    static func displaySize(naturalSize: CGSize, transform: CGAffineTransform) -> CGSize {
        let rect = CGRect(origin: .zero, size: naturalSize).applying(transform)
        return CGSize(width: abs(rect.width), height: abs(rect.height))
    }

    /// Diffs the display IDs that need a window against those that have one.
    static func windowChanges(current: Set<UInt32>, wanted: Set<UInt32>) -> (add: Set<UInt32>, remove: Set<UInt32>) {
        (wanted.subtracting(current), current.subtracting(wanted))
    }
}

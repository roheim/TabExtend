import CoreGraphics
import Foundation

/// What size to ask the host for.
public enum StreamSize {
    // H.264 level 5.2, which every iPad this app runs on decodes in hardware.
    private static let maxSide = 4096
    private static let maxBlocks = 36_864
    private static let maxBlocksPerSecond = 2_073_600.0
    private static let minSide = 320

    /// The largest even size with the screen's aspect ratio that H.264 allows
    /// at this frame rate.
    public static func forDisplay(width: Int, height: Int, fps: Double) -> (Int, Int) {
        let aspect = Double(height) / Double(width)
        var w = width & ~1
        while true {
            let h = Int(Double(w) * aspect) & ~1
            if w < minSide || h < minSide { return (width, height) }
            let blocks = ((w + 15) / 16) * ((h + 15) / 16)
            if max(w, h) <= maxSide, blocks <= maxBlocks, Double(blocks) * fps <= maxBlocksPerSecond {
                return (w, h)
            }
            w -= 16
        }
    }
}

/// Where a picture of `video` size sits in a view, keeping its shape.
public func contentRect(video: CGSize, view: CGSize) -> CGRect {
    guard video.width > 0, video.height > 0 else { return CGRect(origin: .zero, size: view) }
    let scale = min(view.width / video.width, view.height / video.height)
    let size = CGSize(width: video.width * scale, height: video.height * scale)
    return CGRect(
        x: (view.width - size.width) / 2, y: (view.height - size.height) / 2, width: size.width,
        height: size.height)
}

/// Space left around the picture, in points.
public struct PictureInsets: Equatable, Sendable {
    public var top, left, right: CGFloat

    public init(top: CGFloat = 0, left: CGFloat = 0, right: CGFloat = 0) {
        (self.top, self.left, self.right) = (top, left, right)
    }
}

/// An iPad shows the picture edge to edge. A phone keeps it clear of the
/// Dynamic Island or notch, which the safe area's top and sides describe; the
/// home indicator at the bottom is hidden and may be covered.
///
/// A top inset of 20 points or less is the status bar of a phone with a Home
/// button. It disappears while streaming, so honoring it would change the
/// size, restart the session, bring the bar back and loop.
public func pictureInsets(phone: Bool, top: CGFloat, left: CGFloat, right: CGFloat) -> PictureInsets {
    guard phone else { return PictureInsets() }
    return PictureInsets(top: top > 20 ? top : 0, left: left, right: right)
}

/// The density to report for the computer's monitor, so that it scales its
/// interface to about the size the device's own has.
public func densityDpi(phone: Bool, scale: CGFloat, streamWidth: Int, viewPixels: CGFloat) -> Double {
    // Points per inch: close enough across the models of each.
    let pointsPerInch = phone ? 153.0 : 132.0
    return (pointsPerInch * scale * Double(streamWidth) / viewPixels).rounded()
}

/// Whether a change of the view's size should reconnect with the new size.
/// Not while pairing: the computer holds that connection while it waits for
/// its user's answer, and turns away a second one.
public func needsNewStream(size: CGSize, streamed: CGSize, pairing: Bool) -> Bool {
    !pairing && size != streamed
}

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

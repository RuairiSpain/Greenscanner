import CoreGraphics
import UIKit

extension GrayFrame {
    /// Renders the frame as an image for display.
    func cgImage() -> CGImage? {
        var bytes = [UInt8](repeating: 0, count: pixels.count)
        for i in 0..<pixels.count { bytes[i] = UInt8(max(0, min(255, pixels[i]))) }
        let space = CGColorSpaceCreateDeviceGray()
        return bytes.withUnsafeMutableBytes { raw -> CGImage? in
            guard let ctx = CGContext(data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: width, space: space, bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
            return ctx.makeImage()
        }
    }

    func uiImage() -> UIImage? {
        cgImage().map { UIImage(cgImage: $0) }
    }
}

import AVFoundation
import CoreVideo
import Foundation

struct VideoClip {
    var frames: [GrayFrame]
    var fps: Double
}

enum VideoReadError: LocalizedError {
    case noVideoTrack
    case cannotRead(String)
    case tooShort

    var errorDescription: String? {
        switch self {
        case .noVideoTrack: return "The file has no video track."
        case .cannotRead(let why): return "Could not read the video: \(why)"
        case .tooShort: return "The video is too short to contain a putting stroke."
        }
    }
}

/// Decodes a video into small grayscale frames, rotated to the orientation the video is displayed in.
enum VideoFrameReader {
    static func read(url: URL, maxWidth: Int = 640, maxFrames: Int = 1500) async throws -> VideoClip {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw VideoReadError.noVideoTrack }
        let nominal = Double(try await track.load(.nominalFrameRate))
        let transform = try await track.load(.preferredTransform)
        let quarterTurns = Int((atan2(Double(transform.b), Double(transform.a)) / (.pi / 2)).rounded())

        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
        ])
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { throw VideoReadError.cannotRead("unsupported track") }
        reader.add(output)
        guard reader.startReading() else {
            throw VideoReadError.cannotRead(reader.error?.localizedDescription ?? "unknown error")
        }

        var frames: [GrayFrame] = []
        var firstPTS: Double?
        var lastPTS = 0.0
        while let sample = output.copyNextSampleBuffer(), frames.count < maxFrames {
            guard let buffer = CMSampleBufferGetImageBuffer(sample) else { continue }
            let pts = CMSampleBufferGetPresentationTimeStamp(sample).seconds
            if firstPTS == nil { firstPTS = pts }
            lastPTS = pts
            if let frame = grayFrame(from: buffer, maxWidth: maxWidth) {
                frames.append(rotate(frame, quarterTurns: quarterTurns))
            }
        }
        guard frames.count >= 8 else { throw VideoReadError.tooShort }
        var fps = nominal
        if let firstPTS, lastPTS > firstPTS {
            let measured = Double(frames.count - 1) / (lastPTS - firstPTS)
            if fps <= 0 || abs(measured - fps) / max(fps, 1) < 0.2 { fps = measured }
        }
        return VideoClip(frames: frames, fps: fps > 0 ? fps : 30)
    }

    /// Averages blocks of the luma plane down to at most `maxWidth` pixels across.
    private static func grayFrame(from buffer: CVPixelBuffer, maxWidth: Int) -> GrayFrame? {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard CVPixelBufferGetPlaneCount(buffer) > 0,
              let base = CVPixelBufferGetBaseAddressOfPlane(buffer, 0) else { return nil }
        let srcW = CVPixelBufferGetWidthOfPlane(buffer, 0)
        let srcH = CVPixelBufferGetHeightOfPlane(buffer, 0)
        let stride = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
        let factor = max(1, Int((Double(srcW) / Double(maxWidth)).rounded(.up)))
        let w = srcW / factor, h = srcH / factor
        let src = base.assumingMemoryBound(to: UInt8.self)
        var out = [Float](repeating: 0, count: w * h)
        let norm = 1 / Float(factor * factor)
        for y in 0..<h {
            for x in 0..<w {
                var sum = 0
                for dy in 0..<factor {
                    let row = (y * factor + dy) * stride + x * factor
                    for dx in 0..<factor { sum += Int(src[row + dx]) }
                }
                out[y * w + x] = Float(sum) * norm
            }
        }
        return GrayFrame(width: w, height: h, pixels: out)
    }

    /// Rotates by a number of clockwise quarter turns (negative = counter-clockwise).
    static func rotate(_ f: GrayFrame, quarterTurns: Int) -> GrayFrame {
        let q = ((quarterTurns % 4) + 4) % 4
        if q == 0 { return f }
        let w = f.width, h = f.height
        switch q {
        case 1:   // 90 degrees clockwise
            var out = GrayFrame(width: h, height: w)
            for y in 0..<h { for x in 0..<w { out[h - 1 - y, x] = f[x, y] } }
            return out
        case 2:
            var out = GrayFrame(width: w, height: h)
            for y in 0..<h { for x in 0..<w { out[w - 1 - x, h - 1 - y] = f[x, y] } }
            return out
        default:  // 270 degrees clockwise
            var out = GrayFrame(width: h, height: w)
            for y in 0..<h { for x in 0..<w { out[y, w - 1 - x] = f[x, y] } }
            return out
        }
    }
}

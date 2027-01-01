import AVFoundation
import CoreVideo
import Foundation

enum VideoExporter {
    static func exportMP4(
        rgbaFrames: Data,
        width: Int,
        height: Int,
        frameCount: Int,
        fps: Int32
    ) throws -> URL {
        let outputURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("ai_limits_\(UUID().uuidString.prefix(8)).mp4")
        if FileManager.default.fileExists(atPath: outputURL.path) {
            try FileManager.default.removeItem(at: outputURL)
        }

        let writer = try AVAssetWriter(outputURL: outputURL, fileType: .mp4)
        // High bitrate H.264 High Profile keeps crisp edges razor-sharp without macroblock blur.
        let targetBitrate = max(width * height * 16, 4_000_000)
        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: targetBitrate,
                AVVideoMaxKeyFrameIntervalKey: 12,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
            ],
        ]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        input.expectsMediaDataInRealTime = false

        let sourceAttrs: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32ARGB,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
        ]
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: sourceAttrs
        )

        writer.add(input)
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)

        let frameStride = width * height * 4
        let frameDuration = CMTime(value: 1, timescale: max(fps, 1))

        for f in 0..<frameCount {
            while !input.isReadyForMoreMediaData {
                Thread.sleep(forTimeInterval: 0.005)
            }
            guard let pool = adaptor.pixelBufferPool else { break }
            var pixelBufferOut: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pixelBufferOut)
            guard let pixelBuffer = pixelBufferOut else { continue }

            CVPixelBufferLockBaseAddress(pixelBuffer, [])
            if let base = CVPixelBufferGetBaseAddress(pixelBuffer) {
                let bytesPerRow = CVPixelBufferGetBytesPerRow(pixelBuffer)
                let dst = base.assumingMemoryBound(to: UInt8.self)
                let srcOffset = f * frameStride
                rgbaFrames.withUnsafeBytes { raw in
                    guard let srcBase = raw.bindMemory(to: UInt8.self).baseAddress else { return }
                    for y in 0..<height {
                        let dstRow = dst.advanced(by: y * bytesPerRow)
                        let srcRow = srcBase.advanced(by: srcOffset + y * width * 4)
                        for x in 0..<width {
                            dstRow[x * 4] = srcRow[x * 4 + 3]
                            dstRow[x * 4 + 1] = srcRow[x * 4]
                            dstRow[x * 4 + 2] = srcRow[x * 4 + 1]
                            dstRow[x * 4 + 3] = srcRow[x * 4 + 2]
                        }
                    }
                }
            }
            CVPixelBufferUnlockBaseAddress(pixelBuffer, [])

            let time = CMTimeMultiply(frameDuration, multiplier: Int32(f))
            adaptor.append(pixelBuffer, withPresentationTime: time)
        }

        input.markAsFinished()
        let semaphore = DispatchSemaphore(value: 0)
        writer.finishWriting {
            semaphore.signal()
        }
        semaphore.wait()

        if writer.status == .failed, let err = writer.error {
            throw err
        }
        return outputURL
    }
}

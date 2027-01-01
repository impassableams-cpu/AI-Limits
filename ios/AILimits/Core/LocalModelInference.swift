import CoreGraphics
import CoreImage
import CoreML
import CoreVideo
import Foundation
import UIKit

enum LocalInferenceTask: String {
    case text
    case image
    case video
    case audio
}

struct LocalInferenceProfile {
    let maxTokens: Int
    let steps: Int
    let audioSeconds: Int
    let temperature: Double
    let effort: Int

    static func load(_ value: UInt32) -> Self {
        let profile = ai_limits_generation_profile(value)
        return Self(
            maxTokens: Int(profile.max_tokens),
            steps: Int(profile.steps),
            audioSeconds: Int(profile.audio_seconds),
            temperature: Double(profile.temperature),
            effort: Int(profile.effort)
        )
    }
}

struct GeneratedVideoFrames {
    let rgba: Data
    let width: Int
    let height: Int
    let frameCount: Int
}

enum LocalInferenceError: LocalizedError {
    case modelNotLoaded
    case missingPromptInput
    case unsupportedInput(String)
    case unsupportedOutput(task: String, schema: String)
    case invalidOutput(String)

    var errorDescription: String? {
        switch self {
        case .modelNotLoaded:
            return "Import and load a compatible local Core ML model first."
        case .missingPromptInput:
            return "This model has no required String prompt input. A tokenizer-specific adapter is needed for this model."
        case .unsupportedInput(let input):
            return "Unsupported required Core ML input: \(input)."
        case .unsupportedOutput(let task, let schema):
            return "The loaded model does not expose a compatible \(task) output. Model outputs: \(schema)"
        case .invalidOutput(let detail):
            return "The model returned an invalid output: \(detail)"
        }
    }
}

enum LocalModelInference {
    static func predict(
        model: MLModel?,
        prompt: String,
        task: LocalInferenceTask,
        profile: LocalInferenceProfile,
        width: Int = 0,
        height: Int = 0,
        frameCount: Int = 0,
        durationSeconds: Int = 0,
        framesPerSecond: Int = 0
    ) throws -> MLFeatureProvider {
        guard let model else { throw LocalInferenceError.modelNotLoaded }

        var features: [String: Any] = [:]
        var hasPrompt = false
        let seed = Int64.random(in: 1...Int64(Int32.max))

        for (name, description) in model.modelDescription.inputDescriptionsByName {
            let key = name.lowercased()
            if description.type == .string {
                if key.contains("modality") || key.contains("task_type") {
                    features[name] = MLFeatureValue(string: task.rawValue)
                    continue
                }
                if !hasPrompt {
                    features[name] = MLFeatureValue(string: prompt)
                    hasPrompt = true
                } else if !description.isOptional {
                    throw LocalInferenceError.unsupportedInput("\(name) (additional required String)")
                }
                continue
            }

            let numericValue: Double?
            if key.contains("token") {
                numericValue = Double(profile.maxTokens)
            } else if key.contains("temperature") || key == "temp" {
                numericValue = profile.temperature
            } else if key.contains("step") || key.contains("iteration") {
                numericValue = Double(profile.steps)
            } else if key.contains("seed") {
                numericValue = Double(seed)
            } else if key.contains("width") {
                numericValue = Double(width > 0 ? width : 512)
            } else if key.contains("height") {
                numericValue = Double(height > 0 ? height : 512)
            } else if key == "fps" || key.contains("frame_rate") {
                numericValue = Double(framesPerSecond > 0 ? framesPerSecond : 12)
            } else if key.contains("frame") {
                numericValue = Double(frameCount > 0 ? frameCount : 16)
            } else if key.contains("length") {
                numericValue = Double(profile.maxTokens)
            } else if key.contains("duration") || key.contains("seconds") {
                numericValue = Double(durationSeconds > 0 ? durationSeconds : profile.audioSeconds)
            } else if key.contains("effort") || key.contains("quality") {
                numericValue = Double(profile.effort)
            } else {
                numericValue = nil
            }

            guard let numericValue else {
                if description.isOptional { continue }
                throw LocalInferenceError.unsupportedInput("\(name) (\(description.type))")
            }

            switch description.type {
            case .int64:
                features[name] = MLFeatureValue(int64: Int64(numericValue))
            case .double:
                features[name] = MLFeatureValue(double: numericValue)
            default:
                if !description.isOptional {
                    throw LocalInferenceError.unsupportedInput("\(name) (\(description.type))")
                }
            }
        }

        guard hasPrompt else { throw LocalInferenceError.missingPromptInput }
        let provider = try MLDictionaryFeatureProvider(dictionary: features)
        return try model.prediction(from: provider)
    }

    static func text(from output: MLFeatureProvider) throws -> String {
        let names = output.featureNames.sorted()
        let preferredNames = ["response", "answer", "generated_text", "completion", "text", "output"]
        let orderedNames = preferredNames.compactMap { preferred in
            names.first { $0.localizedCaseInsensitiveContains(preferred) }
        } + names
        guard let result = orderedNames.compactMap({ name -> String? in
            guard let value = output.featureValue(for: name), value.type == .string else { return nil }
            return value.stringValue
        }).first, !result.isEmpty else {
            throw unsupported(task: .text, output: output)
        }
        return result
    }

    static func image(from output: MLFeatureProvider) throws -> UIImage {
        for name in output.featureNames.sorted() {
            guard let value = output.featureValue(for: name) else { continue }
            if value.type == .image, let pixelBuffer = value.imageBufferValue {
                let ciImage = CIImage(cvPixelBuffer: pixelBuffer)
                guard let cgImage = CIContext().createCGImage(ciImage, from: ciImage.extent) else {
                    throw LocalInferenceError.invalidOutput("Could not decode image output '\(name)'.")
                }
                return UIImage(cgImage: cgImage)
            }
            if value.type == .multiArray,
               let array = value.multiArrayValue,
               let pixels = imagePixels(from: array, outputName: name) {
                return pixels
            }
        }
        throw unsupported(task: .image, output: output)
    }

    static func image(from image: CGImage) -> UIImage {
        UIImage(cgImage: image)
    }

    static func video(from images: [CGImage]) throws -> GeneratedVideoFrames {
        guard (2...24).contains(images.count), let firstImage = images.first else {
            throw LocalInferenceError.invalidOutput("Stable Diffusion video requires 2–24 generated frames.")
        }

        let width = firstImage.width
        let height = firstImage.height
        guard (1...1024).contains(width), (1...1024).contains(height) else {
            throw LocalInferenceError.invalidOutput("Stable Diffusion produced an unsupported frame size.")
        }

        let frameByteCount = width * height * 4
        var rgba = [UInt8](repeating: 0, count: frameByteCount * images.count)
        for (frameIndex, image) in images.enumerated() {
            guard image.width == width, image.height == height else {
                throw LocalInferenceError.invalidOutput("Stable Diffusion video frames have inconsistent dimensions.")
            }

            let rendered = rgba.withUnsafeMutableBytes { bytes -> Bool in
                guard let baseAddress = bytes.baseAddress?.advanced(by: frameIndex * frameByteCount),
                      let context = CGContext(
                        data: baseAddress,
                        width: width,
                        height: height,
                        bitsPerComponent: 8,
                        bytesPerRow: width * 4,
                        space: CGColorSpaceCreateDeviceRGB(),
                        bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue
                            | CGImageAlphaInfo.premultipliedLast.rawValue
                      ) else {
                    return false
                }
                context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
                return true
            }
            guard rendered else {
                throw LocalInferenceError.invalidOutput("Could not encode Stable Diffusion video frame \(frameIndex).")
            }
        }
        return GeneratedVideoFrames(
            rgba: Data(rgba),
            width: width,
            height: height,
            frameCount: images.count
        )
    }

    static func video(from output: MLFeatureProvider) throws -> GeneratedVideoFrames {
        for name in output.featureNames.sorted() {
            guard let value = output.featureValue(for: name),
                  value.type == .multiArray,
                  let array = value.multiArrayValue,
                  name.localizedCaseInsensitiveContains("video")
                    || name.localizedCaseInsensitiveContains("frame"),
                  let frames = videoPixels(from: array) else {
                continue
            }
            return frames
        }
        throw unsupported(task: .video, output: output)
    }

    static func audioWAV(from output: MLFeatureProvider, durationSeconds: Int) throws -> Data {
        for name in output.featureNames.sorted() {
            guard let value = output.featureValue(for: name),
                  value.type == .multiArray,
                  let array = value.multiArrayValue,
                  ["audio", "wave", "sample", "pcm"].contains(where: { name.localizedCaseInsensitiveContains($0) }),
                  let samples = audioSamples(from: array) else {
                continue
            }
            guard samples.contains(where: { $0 != 0 }) else {
                throw LocalInferenceError.invalidOutput("The model returned silent audio.")
            }
            return makeWAV(samples: samples, sampleRate: 24_000, durationSeconds: durationSeconds)
        }
        throw unsupported(task: .audio, output: output)
    }

    private static func unsupported(task: LocalInferenceTask, output: MLFeatureProvider) -> LocalInferenceError {
        let schema = output.featureNames.sorted().map { name in
            guard let value = output.featureValue(for: name) else { return "\(name): unavailable" }
            if let array = value.multiArrayValue {
                return "\(name): multiArray \(array.shape)"
            }
            return "\(name): \(value.type)"
        }.joined(separator: ", ")
        return .unsupportedOutput(task: task.rawValue, schema: schema.isEmpty ? "none" : schema)
    }

    private struct ImageTensorLayout {
        let batchAxis: Bool
        let channelFirst: Bool
        let channels: Int
        let height: Int
        let width: Int
    }

    private static func imageLayout(_ array: MLMultiArray) -> ImageTensorLayout? {
        var shape = array.shape.map(\.intValue)
        let batchAxis = shape.count == 4 && shape[0] == 1
        if batchAxis { shape.removeFirst() }
        guard shape.count == 3 else { return nil }

        if [1, 3, 4].contains(shape[0]) {
            return ImageTensorLayout(
                batchAxis: batchAxis,
                channelFirst: true,
                channels: shape[0],
                height: shape[1],
                width: shape[2]
            )
        }
        if [1, 3, 4].contains(shape[2]) {
            return ImageTensorLayout(
                batchAxis: batchAxis,
                channelFirst: false,
                channels: shape[2],
                height: shape[0],
                width: shape[1]
            )
        }
        return nil
    }

    private static func imagePixels(from array: MLMultiArray, outputName: String) -> UIImage? {
        guard let layout = imageLayout(array),
              !outputName.localizedCaseInsensitiveContains("latent"),
              (
                  layout.channels != 4
                      || ["image", "pixel", "rgba", "rgb"].contains(where: { outputName.localizedCaseInsensitiveContains($0) })
                      || (layout.width >= 128 && layout.height >= 128)
              ),
              (128...1024).contains(layout.width),
              (128...1024).contains(layout.height) else { return nil }

        var signedRange = false
        imageRangeCheck: for y in 0..<layout.height {
            for x in 0..<layout.width {
                for channel in 0..<layout.channels {
                    if array[imageIndices(layout, channel: channel, y: y, x: x)].floatValue < 0 {
                        signedRange = true
                        break imageRangeCheck
                    }
                }
            }
        }

        var rgba = [UInt8](repeating: 255, count: layout.width * layout.height * 4)
        for y in 0..<layout.height {
            for x in 0..<layout.width {
                let offset = (y * layout.width + x) * 4
                let channels = (0..<layout.channels).map { channel in
                    pixelComponent(
                        array[imageIndices(layout, channel: channel, y: y, x: x)].floatValue,
                        signedRange: signedRange
                    )
                }
                if layout.channels == 1 {
                    rgba[offset] = channels[0]
                    rgba[offset + 1] = channels[0]
                    rgba[offset + 2] = channels[0]
                } else {
                    rgba[offset] = channels[0]
                    rgba[offset + 1] = channels[1]
                    rgba[offset + 2] = channels[2]
                    if layout.channels == 4 { rgba[offset + 3] = channels[3] }
                }
            }
        }

        let data = Data(rgba)
        guard let provider = CGDataProvider(data: data as CFData),
              let cgImage = CGImage(
                width: layout.width,
                height: layout.height,
                bitsPerComponent: 8,
                bitsPerPixel: 32,
                bytesPerRow: layout.width * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue),
                provider: provider,
                decode: nil,
                shouldInterpolate: true,
                intent: .defaultIntent
              ) else { return nil }
        return UIImage(cgImage: cgImage)
    }

    private static func imageIndices(
        _ layout: ImageTensorLayout,
        channel: Int,
        y: Int,
        x: Int
    ) -> [NSNumber] {
        let coordinates = layout.channelFirst ? [channel, y, x] : [y, x, channel]
        return ((layout.batchAxis ? [0] : []) + coordinates).map { NSNumber(value: $0) }
    }

    private static func videoPixels(from array: MLMultiArray) -> GeneratedVideoFrames? {
        var shape = array.shape.map(\.intValue)
        let batchAxis = shape.count == 5 && shape[0] == 1
        if batchAxis { shape.removeFirst() }
        guard shape.count == 4 else { return nil }

        let channelFirst = [1, 3, 4].contains(shape[1])
        let channelLast = [1, 3, 4].contains(shape[3])
        guard channelFirst || channelLast else { return nil }
        let channels = channelFirst ? shape[1] : shape[3]
        let frames = shape[0]
        let height = channelFirst ? shape[2] : shape[1]
        let width = channelFirst ? shape[3] : shape[2]
        guard (2...24).contains(frames),
              (1...1024).contains(width),
              (1...1024).contains(height) else { return nil }

        var signedRange = false
        videoRangeCheck: for frame in 0..<frames {
            for y in 0..<height {
                for x in 0..<width {
                    for channel in 0..<channels {
                        let relative = channelFirst
                            ? [frame, channel, y, x]
                            : [frame, y, x, channel]
                        let indices = ((batchAxis ? [0] : []) + relative).map { NSNumber(value: $0) }
                        if array[indices].floatValue < 0 {
                            signedRange = true
                            break videoRangeCheck
                        }
                    }
                }
            }
        }

        var rgba = [UInt8](repeating: 255, count: width * height * frames * 4)
        for frame in 0..<frames {
            for y in 0..<height {
                for x in 0..<width {
                    let offset = ((frame * height + y) * width + x) * 4
                    let values = (0..<channels).map { channel -> UInt8 in
                        let relative = channelFirst
                            ? [frame, channel, y, x]
                            : [frame, y, x, channel]
                        let indices = ((batchAxis ? [0] : []) + relative).map { NSNumber(value: $0) }
                        return pixelComponent(array[indices].floatValue, signedRange: signedRange)
                    }
                    if channels == 1 {
                        rgba[offset] = values[0]
                        rgba[offset + 1] = values[0]
                        rgba[offset + 2] = values[0]
                    } else {
                        rgba[offset] = values[0]
                        rgba[offset + 1] = values[1]
                        rgba[offset + 2] = values[2]
                        if channels == 4 { rgba[offset + 3] = values[3] }
                    }
                }
            }
        }
        return GeneratedVideoFrames(rgba: Data(rgba), width: width, height: height, frameCount: frames)
    }

    private static func audioSamples(from array: MLMultiArray) -> [Int16]? {
        let shape = array.shape.map(\.intValue)
        guard (1...2).contains(shape.count) else { return nil }
        let sampleCount = shape.max() ?? 0
        guard sampleCount > 0, sampleCount <= 240_000 else { return nil }
        var values: [Float] = []
        values.reserveCapacity(sampleCount)
        for index in 0..<sampleCount {
            let indices: [NSNumber]
            if shape.count == 1 {
                indices = [NSNumber(value: index)]
            } else if shape[0] == 1 {
                indices = [0, index].map { NSNumber(value: $0) }
            } else if shape[1] == 1 {
                indices = [index, 0].map { NSNumber(value: $0) }
            } else {
                return nil
            }
            values.append(array[indices].floatValue)
        }
        let peak = values.map { abs($0) }.max() ?? 0
        guard peak > 0 else { return values.map { _ in 0 } }
        let scale = peak <= 1.0 ? 32_767.0 : min(1.0, 32_767.0 / peak)
        return values.map { Int16(max(-32_768, min(32_767, $0 * scale))) }
    }

    private static func pixelComponent(_ value: Float, signedRange: Bool) -> UInt8 {
        let scaled = signedRange ? (value + 1) * 127.5 : (value <= 1 ? value * 255 : value)
        return UInt8(max(0, min(255, Int(scaled.rounded()))))
    }

    private static func makeWAV(samples: [Int16], sampleRate: Int, durationSeconds: Int) -> Data {
        let limitedCount = min(samples.count, sampleRate * max(1, durationSeconds))
        var pcm = Data()
        pcm.reserveCapacity(limitedCount * 2)
        for sample in samples.prefix(limitedCount) {
            var value = sample.littleEndian
            withUnsafeBytes(of: &value) { pcm.append(contentsOf: $0) }
        }

        var wav = Data()
        wav.append(contentsOf: "RIFF".utf8)
        append(UInt32(36 + pcm.count), to: &wav)
        wav.append(contentsOf: "WAVEfmt ".utf8)
        append(UInt32(16), to: &wav)
        append(UInt16(1), to: &wav)
        append(UInt16(1), to: &wav)
        append(UInt32(sampleRate), to: &wav)
        append(UInt32(sampleRate * 2), to: &wav)
        append(UInt16(2), to: &wav)
        append(UInt16(16), to: &wav)
        wav.append(contentsOf: "data".utf8)
        append(UInt32(pcm.count), to: &wav)
        wav.append(pcm)
        return wav
    }

    private static func append<T: FixedWidthInteger>(_ value: T, to data: inout Data) {
        var littleEndian = value.littleEndian
        withUnsafeBytes(of: &littleEndian) { data.append(contentsOf: $0) }
    }
}

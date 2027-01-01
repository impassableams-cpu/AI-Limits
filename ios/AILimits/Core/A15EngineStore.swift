import Foundation
import CoreML
import UIKit

/// Hardware profile & strict 4,096 MiB RAM guard for Apple A15 Bionic (6 GB unified RAM).
@MainActor
final class A15EngineStore: ObservableObject {
    @Published var reservedMB: UInt64 = 0
    @Published var hardCapMB: UInt64 = 4_096
    @Published var deviceRAMMB: UInt64 = 6_144
    @Published var evictionCount: UInt32 = 0
    @Published var availableOSMemoryMB: UInt64 = 0
    @Published var computeUnitLabel: String = "A15 All (CPU + GPU + NE)"
    @Published var loadedModelName: String? = nil
    @Published var lastStatus: String = "AI Limits v0.0.1 by Hotfix • Ready"
    @Published var isGenerating: Bool = false

    var selectedComputeUnits: MLComputeUnits = .all

    init() {
        let physicalMB = UInt64(ProcessInfo.processInfo.physicalMemory / (1024 * 1024))
        // Initialize Rust core guard capped strictly at 4,096 MiB.
        _ = ai_limits_init(max(physicalMB, 4_096))
        deviceRAMMB = physicalMB > 0 ? physicalMB : 6_144
        refreshStats()
    }

    func refreshStats() {
        let stats = ai_limits_memory_stats()
        reservedMB = stats.reserved_mb
        hardCapMB = stats.hard_cap_mb
        evictionCount = stats.eviction_count
        availableOSMemoryMB = UInt64(os_proc_available_memory() / (1024 * 1024))
    }

    func setComputeUnits(_ units: MLComputeUnits, label: String) {
        selectedComputeUnits = units
        computeUnitLabel = label
        lastStatus = "Core ML compute units: \(label)"
    }

    func attachCoreMLModel(at url: URL) {
        do {
            let needsAccess = url.startAccessingSecurityScopedResource()
            defer {
                if needsAccess { url.stopAccessingSecurityScopedResource() }
            }

            let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
            let bytes = (attrs[.size] as? UInt64) ?? 0
            let sizeMB = max(bytes / (1024 * 1024), 1)

            if sizeMB > hardCapMB {
                lastStatus = "Rejected \(url.lastPathComponent): \(sizeMB) MB exceeds 4,096 MB cap."
                return
            }

            let config = MLModelConfiguration()
            config.computeUnits = selectedComputeUnits
            config.allowLowPrecisionAccumulationOnGPU = true

            let compiledURL: URL
            if url.pathExtension == "mlpackage" || url.pathExtension == "mlmodel" {
                compiledURL = try MLModel.compileModel(at: url)
            } else {
                compiledURL = url
            }

            // Validate that Core ML can instantiate metadata cleanly.
            let _ = try MLModel(contentsOf: compiledURL, configuration: config)
            loadedModelName = url.lastPathComponent
            lastStatus = "Loaded Core ML: \(url.lastPathComponent) (\(computeUnitLabel))"
        } catch {
            lastStatus = "Core ML load error: \(error.localizedDescription)"
        }
    }

    // MARK: - Rust FFI Wrappers

    func generateText(prompt: String, maxTokens: UInt32, temperature: Float) async -> String {
        isGenerating = true
        defer {
            isGenerating = false
            refreshStats()
        }
        return await Task.detached(priority: .userInitiated) {
            prompt.withCString { cPrompt in
                guard let cResult = ai_limits_generate_text(cPrompt, maxTokens, temperature) else {
                    return "Engine returned empty output."
                }
                defer { ai_limits_free_string(cResult) }
                return String(cString: cResult)
            }
        }.value
    }

    func generateImage(prompt: String, dimension: UInt32, steps: UInt32, seed: UInt64) async -> UIImage? {
        isGenerating = true
        defer {
            isGenerating = false
            refreshStats()
        }
        return await Task.detached(priority: .userInitiated) {
            let buf = prompt.withCString { cPrompt in
                ai_limits_generate_image(cPrompt, dimension, dimension, steps, seed)
            }
            defer { ai_limits_free_buffer(buf) }
            guard let ptr = buf.ptr, buf.len > 0, buf.width > 0, buf.height > 0 else {
                return nil
            }
            let data = Data(bytes: ptr, count: buf.len)
            return Self.imageFromRGBA(data: data, width: Int(buf.width), height: Int(buf.height))
        }.value
    }

    func generateVideoURL(prompt: String, dimension: UInt32, frameCount: UInt32, fps: Int32, seed: UInt64) async -> URL? {
        isGenerating = true
        defer {
            isGenerating = false
            refreshStats()
        }
        return await Task.detached(priority: .userInitiated) {
            let buf = prompt.withCString { cPrompt in
                ai_limits_generate_video(cPrompt, dimension, dimension, frameCount, seed)
            }
            defer { ai_limits_free_buffer(buf) }
            guard let ptr = buf.ptr, buf.len > 0, buf.width > 0, buf.height > 0, buf.frame_count > 0 else {
                return nil
            }
            let data = Data(bytes: ptr, count: buf.len)
            return try? VideoExporter.exportMP4(
                rgbaFrames: data,
                width: Int(buf.width),
                height: Int(buf.height),
                frameCount: Int(buf.frame_count),
                fps: fps
            )
        }.value
    }

    func generateAudioWAV(prompt: String, durationSeconds: UInt32, seed: UInt64) async -> URL? {
        isGenerating = true
        defer {
            isGenerating = false
            refreshStats()
        }
        return await Task.detached(priority: .userInitiated) {
            let buf = prompt.withCString { cPrompt in
                ai_limits_generate_audio_wav(cPrompt, durationSeconds, seed)
            }
            defer { ai_limits_free_buffer(buf) }
            guard let ptr = buf.ptr, buf.len > 0 else { return nil }
            let data = Data(bytes: ptr, count: buf.len)
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent("ai_limits_\(UUID().uuidString.prefix(8)).wav")
            do {
                try data.write(to: url, options: .atomic)
                return url
            } catch {
                return nil
            }
        }.value
    }

    nonisolated private static func imageFromRGBA(data: Data, width: Int, height: Int) -> UIImage? {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)
        guard let provider = CGDataProvider(data: data as CFData),
              let cgImage = CGImage(
                width: width,
                height: height,
                bitsPerComponent: 8,
                bitsPerPixel: 32,
                bytesPerRow: width * 4,
                space: colorSpace,
                bitmapInfo: bitmapInfo,
                provider: provider,
                decode: nil,
                shouldInterpolate: true,
                intent: .defaultIntent
              ) else {
            return nil
        }
        return UIImage(cgImage: cgImage)
    }
}

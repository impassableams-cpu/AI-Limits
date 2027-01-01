import Foundation
import CoreML
import UIKit

struct SavedCoreMLModel: Identifiable, Equatable {
    let id: String
    let name: String
    let url: URL
    let sizeMB: UInt64
    let isPipelineFolder: Bool
    let componentCount: Int
}

/// Hardware profile, strict 4,096 MiB RAM guard, and persistent Core ML model manager
/// for Apple A15 Bionic (6 GB unified RAM). Supports single `.mlmodelc`/`.mlpackage`/`.mlmodel`
/// files as well as full compiled Stable Diffusion split-einsum folders (e.g.
/// `coreml-stable-diffusion-v1-5-palettized_split_einsum_v2_compiled`, ~1.7 GB).
@MainActor
final class A15EngineStore: ObservableObject {
    @Published var reservedMB: UInt64 = 0
    @Published var hardCapMB: UInt64 = 4_096
    @Published var deviceRAMMB: UInt64 = 6_144
    @Published var evictionCount: UInt32 = 0
    @Published var availableOSMemoryMB: UInt64 = 0
    @Published var computeUnitLabel: String = "A15 All (CPU + GPU + NE)"
    @Published var savedModels: [SavedCoreMLModel] = []
    @Published var loadedModelName: String? = nil
    @Published var loadedModelInputs: [String] = []
    @Published var loadedModelOutputs: [String] = []
    @Published var loadedPipelineComponents: [String] = []
    @Published var lastStatus: String = "AI Limits v0.0.7 by Hotfix • Ready"
    @Published var isGenerating: Bool = false
    @Published var generationCounter: UInt64 = 0

    var selectedComputeUnits: MLComputeUnits = .all
    private var activeMLModel: MLModel? = nil

    var documentsDirectory: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
    }

    var modelsDirectory: URL {
        let dir = documentsDirectory.appendingPathComponent("Models", isDirectory: true)
        if !FileManager.default.fileExists(atPath: dir.path) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir
    }

    init() {
        let physicalMB = UInt64(ProcessInfo.processInfo.physicalMemory / (1024 * 1024))
        _ = ai_limits_init(max(physicalMB, 4_096))
        deviceRAMMB = physicalMB > 0 ? physicalMB : 6_144
        refreshStats()
        refreshSavedModels()
    }

    func refreshStats() {
        let stats = ai_limits_memory_stats()
        reservedMB = stats.reserved_mb
        hardCapMB = stats.hard_cap_mb
        evictionCount = stats.eviction_count
        availableOSMemoryMB = UInt64(os_proc_available_memory() / (1024 * 1024))
    }

    func nextFreshSeed() -> UInt64 {
        generationCounter &+= 1
        let now = UInt64(Date().timeIntervalSince1970 * 1_000_000)
        return UInt64.random(in: 1...UInt64.max) ^ now ^ (generationCounter &* 0x9E37_79B9_7F4A_7C15)
    }

    func setComputeUnits(_ units: MLComputeUnits, label: String) {
        selectedComputeUnits = units
        computeUnitLabel = label
        lastStatus = "Core ML compute units: \(label)"
        if let name = loadedModelName, let saved = savedModels.first(where: { $0.name == name }) {
            loadCoreMLModel(from: saved.url, displayName: saved.name)
        }
    }

    // MARK: - Persistent Core ML Model & Pipeline Folder Discovery

    /// Scans both `Documents/` and `Documents/Models/` so folders placed directly in Files app
    /// (like `coreml-stable-diffusion-v1-5-palettized_split_einsum_v2_compiled`) are discovered automatically.
    func refreshSavedModels() {
        let fm = FileManager.default
        let validExts = Set(["mlmodelc", "mlpackage", "mlmodel"])
        var discovered: [SavedCoreMLModel] = []
        var seenPaths = Set<String>()

        let roots = [modelsDirectory, documentsDirectory]
        for root in roots {
            guard let items = try? fm.contentsOfDirectory(
                at: root,
                includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey],
                options: [.skipsHiddenFiles]
            ) else { continue }

            for url in items {
                let path = url.standardizedFileURL.path
                if seenPaths.contains(path) || url.lastPathComponent == "Models" {
                    continue
                }
                let ext = url.pathExtension.lowercased()
                if validExts.contains(ext) {
                    let bytes = Self.directorySize(at: url)
                    let mb = max(bytes / (1024 * 1024), 1)
                    discovered.append(SavedCoreMLModel(
                        id: path,
                        name: url.lastPathComponent,
                        url: url,
                        sizeMB: mb,
                        isPipelineFolder: false,
                        componentCount: 1
                    ))
                    seenPaths.insert(path)
                } else {
                    var isDir: ObjCBool = false
                    if fm.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue {
                        let components = Self.findCompiledComponents(inside: url)
                        if !components.isEmpty {
                            let bytes = Self.directorySize(at: url)
                            let mb = max(bytes / (1024 * 1024), 1)
                            discovered.append(SavedCoreMLModel(
                                id: path,
                                name: url.lastPathComponent,
                                url: url,
                                sizeMB: mb,
                                isPipelineFolder: true,
                                componentCount: components.count
                            ))
                            seenPaths.insert(path)
                        }
                    }
                }
            }
        }

        savedModels = discovered.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    func importCoreMLModel(at url: URL) {
        do {
            let needsAccess = url.startAccessingSecurityScopedResource()
            defer {
                if needsAccess { url.stopAccessingSecurityScopedResource() }
            }

            let fm = FileManager.default
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else {
                lastStatus = "File or folder not found: \(url.lastPathComponent)"
                return
            }

            let ext = url.pathExtension.lowercased()
            let validExts = Set(["mlmodelc", "mlpackage", "mlmodel"])
            let isFolderBundle = isDir.boolValue && !validExts.contains(ext)

            if isFolderBundle {
                let components = Self.findCompiledComponents(inside: url)
                guard !components.isEmpty else {
                    lastStatus = "No .mlmodelc / .mlpackage found inside \(url.lastPathComponent)."
                    return
                }
            } else if !validExts.contains(ext) {
                lastStatus = "Unsupported item (.\(ext)). Import a Core ML model or compiled SD folder."
                return
            }

            let sizeMB = max(Self.directorySize(at: url) / (1024 * 1024), 1)
            if sizeMB > hardCapMB {
                lastStatus = "Rejected \(url.lastPathComponent): \(sizeMB) MB exceeds 4,096 MB A15 cap."
                return
            }

            let destination = modelsDirectory.appendingPathComponent(url.lastPathComponent)
            if fm.fileExists(atPath: destination.path) {
                try fm.removeItem(at: destination)
            }
            try fm.copyItem(at: url, to: destination)

            refreshSavedModels()
            loadCoreMLModel(from: destination, displayName: destination.lastPathComponent)
        } catch {
            lastStatus = "Import failed: \(error.localizedDescription)"
        }
    }

    func loadCoreMLModel(from url: URL, displayName: String) {
        let fm = FileManager.default
        let ext = url.pathExtension.lowercased()
        let validExts = Set(["mlmodelc", "mlpackage", "mlmodel"])
        var isDir: ObjCBool = false
        let isPipeline = fm.fileExists(atPath: url.path, isDirectory: &isDir) && isDir.boolValue && !validExts.contains(ext)

        if isPipeline {
            let components = Self.findCompiledComponents(inside: url)
            loadedModelName = displayName
            loadedPipelineComponents = components.map { $0.lastPathComponent }.sorted()
            loadedModelInputs = ["prompt (String)"]
            loadedModelOutputs = ["image / latent (MLMultiArray)"]
            activeMLModel = nil
            lastStatus = "Pipeline active: \(displayName) (\(components.count) Core ML components • \(computeUnitLabel))"
            return
        }

        do {
            let config = MLModelConfiguration()
            config.computeUnits = selectedComputeUnits
            config.allowLowPrecisionAccumulationOnGPU = true

            let compiledURL: URL
            if ext == "mlpackage" || ext == "mlmodel" {
                lastStatus = "Compiling \(displayName) for A15..."
                let tempCompiled = try MLModel.compileModel(at: url)
                let savedCompiled = modelsDirectory.appendingPathComponent(
                    url.deletingPathExtension().lastPathComponent + ".mlmodelc"
                )
                if fm.fileExists(atPath: savedCompiled.path) {
                    try fm.removeItem(at: savedCompiled)
                }
                try fm.copyItem(at: tempCompiled, to: savedCompiled)
                compiledURL = savedCompiled
                refreshSavedModels()
            } else {
                compiledURL = url
            }

            let model = try MLModel(contentsOf: compiledURL, configuration: config)
            activeMLModel = model
            loadedPipelineComponents = []
            loadedModelName = compiledURL.lastPathComponent
            loadedModelInputs = model.modelDescription.inputDescriptionsByName.map { "\($0.key) (\($0.value.type.rawValue))" }.sorted()
            loadedModelOutputs = model.modelDescription.outputDescriptionsByName.map { "\($0.key) (\($0.value.type.rawValue))" }.sorted()
            lastStatus = "Active Core ML: \(compiledURL.lastPathComponent) • \(computeUnitLabel)"
        } catch {
            lastStatus = "Core ML load error: \(error.localizedDescription)"
        }
    }

    func unloadModel() {
        activeMLModel = nil
        loadedModelName = nil
        loadedModelInputs = []
        loadedModelOutputs = []
        loadedPipelineComponents = []
        lastStatus = "Unloaded Core ML model • Using Rust local engine"
    }

    func deleteModel(_ model: SavedCoreMLModel) {
        if loadedModelName == model.name {
            unloadModel()
        }
        try? FileManager.default.removeItem(at: model.url)
        refreshSavedModels()
        lastStatus = "Deleted \(model.name)"
    }

    private func runCoreMLTextIfCompatible(prompt: String) -> String? {
        guard let model = activeMLModel else { return nil }
        let inputs = model.modelDescription.inputDescriptionsByName
        if let stringInput = inputs.first(where: { $0.value.type == .string }) {
            do {
                let provider = try MLDictionaryFeatureProvider(dictionary: [stringInput.key: prompt])
                let out = try model.prediction(from: provider)
                var lines: [String] = ["Core ML (\(loadedModelName ?? "model")) inference succeeded:"]
                for name in out.featureNames.sorted() {
                    if let val = out.featureValue(for: name) {
                        switch val.type {
                        case .string:
                            lines.append("• \(name): \(val.stringValue)")
                        case .int64:
                            lines.append("• \(name): \(val.int64Value)")
                        case .double:
                            lines.append(String(format: "• %@: %.4f", name, val.doubleValue))
                        case .dictionary:
                            let top = val.dictionaryValue
                                .sorted { ($0.value.doubleValue) > ($1.value.doubleValue) }
                                .prefix(5)
                                .map { "\($0.key): \(String(format: "%.3f", $0.value.doubleValue))" }
                                .joined(separator: ", ")
                            lines.append("• \(name): {\(top)}")
                        default:
                            lines.append("• \(name): \(val.description)")
                        }
                    }
                }
                return lines.joined(separator: "\n")
            } catch {
                return "Core ML prediction error on \(loadedModelName ?? "model"): \(error.localizedDescription)"
            }
        }
        return nil
    }

    // MARK: - Rust FFI Wrappers

    func generateText(prompt: String, maxTokens: UInt32, temperature: Float) async -> String {
        isGenerating = true
        let runSeed = nextFreshSeed()
        defer {
            isGenerating = false
            refreshStats()
        }
        if let mlResult = runCoreMLTextIfCompatible(prompt: prompt), activeMLModel != nil {
            return mlResult
        }

        let tag = String(format: "%06X", runSeed & 0xFF_FFFF)
        return await Task.detached(priority: .userInitiated) {
            prompt.withCString { cPrompt in
                guard let cResult = ai_limits_generate_text(cPrompt, maxTokens, temperature) else {
                    return "Engine returned empty output."
                }
                defer { ai_limits_free_string(cResult) }
                let body = String(cString: cResult)
                return "\(body) • Run #\(tag)"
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

    func generateAudioWAV(prompt: String, durationSeconds: UInt32, seed: UInt64) async -> (URL, [CGFloat])? {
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
            guard let ptr = buf.ptr, buf.len > 44 else { return nil }
            let data = Data(bytes: ptr, count: buf.len)
            let bars = Self.extractWaveformBars(fromWAV: data, barCount: 28)
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent("ai_limits_\(UUID().uuidString.prefix(8)).wav")
            do {
                try data.write(to: url, options: .atomic)
                return (url, bars)
            } catch {
                return nil
            }
        }.value
    }

    nonisolated private static func findCompiledComponents(inside folder: URL) -> [URL] {
        let fm = FileManager.default
        let validExts = Set(["mlmodelc", "mlpackage", "mlmodel"])
        guard let items = try? fm.contentsOfDirectory(
            at: folder,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else { return [] }
        return items.filter { validExts.contains($0.pathExtension.lowercased()) }
    }

    nonisolated private static func extractWaveformBars(fromWAV data: Data, barCount: Int) -> [CGFloat] {
        guard data.count > 46, barCount > 0 else { return Array(repeating: 0.2, count: barCount) }
        let pcmBytes = data.count - 44
        let totalSamples = pcmBytes / 2
        guard totalSamples > barCount else { return Array(repeating: 0.3, count: barCount) }

        let chunk = totalSamples / barCount
        var bars: [CGFloat] = []
        bars.reserveCapacity(barCount)

        data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress?.advanced(by: 44) else { return }
            let samples = base.assumingMemoryBound(to: Int16.self)
            for b in 0..<barCount {
                var peak: Int32 = 0
                let start = b * chunk
                let end = min(start + chunk, totalSamples)
                var i = start
                while i < end {
                    let s = abs(Int32(Int16(littleEndian: samples[i])))
                    if s > peak { peak = s }
                    i += max(1, chunk / 32)
                }
                let norm = CGFloat(peak) / CGFloat(Int16.max)
                bars.append(max(0.12, min(1.0, norm)))
            }
        }
        return bars
    }

    nonisolated private static func directorySize(at url: URL) -> UInt64 {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { return 0 }
        if !isDir.boolValue {
            return (try? fm.attributesOfItem(atPath: url.path)[.size] as? UInt64) ?? 0
        }
        guard let enumerator = fm.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey]) else {
            return 0
        }
        var total: UInt64 = 0
        for case let fileURL as URL in enumerator {
            total += (try? fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize).map { UInt64($0) } ?? 0
        }
        return total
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

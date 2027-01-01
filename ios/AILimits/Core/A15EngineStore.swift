import Foundation
import CoreML
import UIKit

/// Hardware profile, strict 4,096 MiB RAM guard, and local Core ML inference engine.
@MainActor
final class A15EngineStore: ObservableObject {
    @Published var reservedMB: UInt64 = 0
    @Published var hardCapMB: UInt64 = 4_096
    @Published var deviceRAMMB: UInt64 = 6_144
    @Published var evictionCount: UInt32 = 0
    @Published var availableOSMemoryMB: UInt64 = 0
    @Published var loadedModelName: String? = nil
    @Published var activeModelSizeMB: UInt64 = 0
    @Published var loadedModelInputs: [String] = []
    @Published var loadedModelOutputs: [String] = []
    @Published var profileControlsAvailable = false
    @Published var lastStatus: String = "AI Limits v0.13.5 • Set up the default image model or add an optional local model"
    @Published var isGenerating: Bool = false
    @Published var selectedProfileIndex: Int = UserDefaults.standard.object(forKey: "generationProfile") == nil
        ? 2
        : UserDefaults.standard.integer(forKey: "generationProfile")
    @Published var showsDiagnosticsHUD: Bool = UserDefaults.standard.bool(forKey: "showsDiagnosticsHUD")
    @Published var lastGenerationSeconds: Double?
    @Published var activeTaskLabel: String = "Idle"
    @Published var thermalStateLabel: String = "Unknown"
    @Published var generationStartedAt: Date?
    @Published var isCheckingDefaultModelSize = false
    @Published var isDownloadingDefaultModel = false
    @Published var defaultModelStatus = ""

    @Published var computeChoice = ComputeChoice(
        rawValue: UserDefaults.standard.string(forKey: "computeChoice") ?? ""
    ) ?? .auto
    var selectedComputeUnits: MLComputeUnits { computeChoice.units }
    var computeUnitLabel: String { computeChoice.label }
    var hasInferenceModel: Bool { activeMLModel != nil || diffusionFolder != nil }
    private var activeMLModel: MLModel? = nil
    private var diffusionFolder: URL? = nil
    private static let persistedModelNameKey = "activeCoreMLModelName"

    var hasStableDiffusionModel: Bool { diffusionFolder != nil }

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
        refreshThermalState()
        DiagnosticLogger.shared.recordAppLaunch()
        restorePersistedModel()
    }

    func refreshStats() {
        let stats = ai_limits_memory_stats()
        reservedMB = stats.reserved_mb
        hardCapMB = stats.hard_cap_mb
        evictionCount = stats.eviction_count
        availableOSMemoryMB = UInt64(os_proc_available_memory() / (1024 * 1024))
        refreshThermalState()
    }

    func setGenerationProfile(_ index: Int) {
        selectedProfileIndex = min(max(index, 0), 3)
        UserDefaults.standard.set(selectedProfileIndex, forKey: "generationProfile")
    }

    func setComputeChoice(_ choice: ComputeChoice) {
        guard !isGenerating, choice != computeChoice else { return }
        computeChoice = choice
        UserDefaults.standard.set(choice.rawValue, forKey: "computeChoice")
        if activeMLModel != nil, let name = loadedModelName {
            loadCoreMLModel(from: modelsDirectory.appendingPathComponent(name), displayName: name)
        }
    }

    func setDiagnosticsHUDVisible(_ visible: Bool) {
        showsDiagnosticsHUD = visible
        UserDefaults.standard.set(visible, forKey: "showsDiagnosticsHUD")
    }

    func checkDefaultModelDownloadSize() async -> Int64? {
        guard !isCheckingDefaultModelSize, !isDownloadingDefaultModel else { return nil }
        isCheckingDefaultModelSize = true
        defaultModelStatus = "Checking the official model archive size..."
        defer { isCheckingDefaultModelSize = false }
        do {
            let size = try await DefaultStableDiffusionInstaller.archiveSize()
            defaultModelStatus = "Download size: \(ByteCountFormatter.string(fromByteCount: size, countStyle: .file))"
            return size
        } catch {
            defaultModelStatus = "Model size check failed: \(error.localizedDescription)"
            DiagnosticLogger.shared.recordError(context: "Default model size check", error: error)
            return nil
        }
    }

    func downloadDefaultModel(expectedArchiveSize: Int64) async {
        guard !isDownloadingDefaultModel, !isCheckingDefaultModelSize else { return }
        isDownloadingDefaultModel = true
        defaultModelStatus = "Downloading the Stable Diffusion 1.5 model. This may take a while..."
        defer { isDownloadingDefaultModel = false }
        do {
            let folder = try await DefaultStableDiffusionInstaller.install(
                expectedArchiveSize: expectedArchiveSize,
                in: modelsDirectory
            )
            loadDiffusion(from: folder)
            defaultModelStatus = "Built-in Stable Diffusion model is ready."
        } catch {
            defaultModelStatus = "Model download failed: \(error.localizedDescription)"
            DiagnosticLogger.shared.recordError(context: "Default model download", error: error)
        }
    }

    private func refreshThermalState() {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: thermalStateLabel = "Nominal"
        case .fair: thermalStateLabel = "Fair"
        case .serious: thermalStateLabel = "Serious"
        case .critical: thermalStateLabel = "Critical"
        @unknown default: thermalStateLabel = "Unknown"
        }
    }

    private func restorePersistedModel() {
        let validExtensions = Set(["mlmodelc", "mlpackage", "mlmodel"])
        if let modelName = UserDefaults.standard.string(forKey: Self.persistedModelNameKey) {
            let savedModelURL = modelsDirectory.appendingPathComponent(modelName, isDirectory: true)
            if Self.isDiffusionFolder(savedModelURL) {
                loadDiffusion(from: savedModelURL)
                return
            }
            if FileManager.default.fileExists(atPath: savedModelURL.path),
               validExtensions.contains(savedModelURL.pathExtension.lowercased()) {
                loadCoreMLModel(from: savedModelURL, displayName: modelName)
                return
            }
            UserDefaults.standard.removeObject(forKey: Self.persistedModelNameKey)
            lastStatus = "Previously loaded model \(modelName) was not found or is unsupported. Import it again."
            DiagnosticLogger.shared.recordError(context: "Model restore", message: lastStatus)
        }

        let savedItems = (try? FileManager.default.contentsOfDirectory(
            at: modelsDirectory,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        )) ?? []
        let diffusionFolders = savedItems.filter(Self.isDiffusionFolder)
        if diffusionFolders.count == 1, let folder = diffusionFolders.first {
            loadDiffusion(from: folder)
            return
        }
        if diffusionFolders.count > 1 {
            lastStatus = "Multiple Stable Diffusion folders found. Import one folder to select it."
            DiagnosticLogger.shared.recordError(context: "Stable Diffusion restore", message: lastStatus)
            return
        }

        let savedModels = savedItems.filter { validExtensions.contains($0.pathExtension.lowercased()) }
        let compiledModels = savedModels.filter { $0.pathExtension.lowercased() == "mlmodelc" }
        let candidates = compiledModels.isEmpty ? savedModels : compiledModels

        guard candidates.count == 1, let candidate = candidates.first else {
            if candidates.count > 1 {
                lastStatus = "Multiple saved Core ML models found. Import one model to select it."
                DiagnosticLogger.shared.recordError(context: "Core ML restore", message: lastStatus)
            }
            return
        }

        loadCoreMLModel(from: candidate, displayName: candidate.lastPathComponent)
    }

    func importCoreMLModel(at url: URL) {
        do {
            let needsAccess = url.startAccessingSecurityScopedResource()
            defer {
                if needsAccess { url.stopAccessingSecurityScopedResource() }
            }

            let cleanURL = url.standardizedFileURL
            let fm = FileManager.default
            var isDirectory: ObjCBool = false
            guard fm.fileExists(atPath: cleanURL.path, isDirectory: &isDirectory) else {
                lastStatus = "File or folder not found: \(cleanURL.lastPathComponent)"
                DiagnosticLogger.shared.recordError(context: "Model import", message: lastStatus)
                return
            }

            let ext = cleanURL.pathExtension.lowercased()
            let validExts = Set(["mlmodelc", "mlpackage", "mlmodel"])
            if Self.isDiffusionFolder(cleanURL) {
                let sizeMB = Self.directorySize(at: cleanURL) / (1024 * 1024)
                guard sizeMB <= hardCapMB else {
                    lastStatus = "Rejected \(cleanURL.lastPathComponent): \(sizeMB) MB exceeds the cap."
                    DiagnosticLogger.shared.recordError(context: "Model import", message: lastStatus)
                    return
                }
                let destination = modelsDirectory.appendingPathComponent(cleanURL.lastPathComponent, isDirectory: true)
                if destination.standardizedFileURL.path != cleanURL.path {
                    if fm.fileExists(atPath: destination.path) { try fm.removeItem(at: destination) }
                    try fm.copyItem(at: cleanURL, to: destination)
                }
                loadDiffusion(from: destination)
                return
            }
            let sourceURL: URL
            if isDirectory.boolValue && !validExts.contains(ext) {
                let components = Self.findCompiledComponents(inside: cleanURL)
                guard !components.isEmpty else {
                    lastStatus = "No Core ML model found inside \(cleanURL.lastPathComponent)."
                    DiagnosticLogger.shared.recordError(context: "Model import", message: lastStatus)
                    return
                }
                guard components.count == 1, let component = components.first else {
                    let names = components.map(\.lastPathComponent).sorted().joined(separator: ", ")
                    lastStatus = "Multiple Core ML models found inside \(cleanURL.lastPathComponent): \(names). Select one model."
                    DiagnosticLogger.shared.recordError(context: "Model import", message: lastStatus)
                    return
                }
                sourceURL = component
            } else if validExts.contains(ext) {
                sourceURL = cleanURL
            } else {
                let shownExt = ext.isEmpty ? cleanURL.lastPathComponent : ".\(ext)"
                lastStatus = "Unsupported item (\(shownExt)). Import a single .mlmodelc, .mlpackage, or .mlmodel file."
                DiagnosticLogger.shared.recordError(context: "Model import", message: lastStatus)
                return
            }

            let sizeMB = max(Self.directorySize(at: sourceURL) / (1024 * 1024), 1)
            if sizeMB > hardCapMB {
                lastStatus = "Rejected \(sourceURL.lastPathComponent): \(sizeMB) MB exceeds 4,096 MB A15 cap."
                DiagnosticLogger.shared.recordError(context: "Model import", message: lastStatus)
                return
            }

            let destination = modelsDirectory.appendingPathComponent(sourceURL.lastPathComponent)
            if fm.fileExists(atPath: destination.path) {
                try fm.removeItem(at: destination)
            }
            try fm.copyItem(at: sourceURL, to: destination)

            loadCoreMLModel(from: destination, displayName: destination.lastPathComponent)
        } catch {
            lastStatus = "Import failed: \(error.localizedDescription)"
            DiagnosticLogger.shared.recordError(context: "Model import", error: error)
        }
    }

    func loadCoreMLModel(from url: URL, displayName: String) {
        UserDefaults.standard.removeObject(forKey: Self.persistedModelNameKey)
        ai_limits_release_modality(AI_MODALITY_TEXT)
        activeMLModel = nil
        diffusionFolder = nil
        loadedModelName = nil
        loadedModelInputs = []
        loadedModelOutputs = []
        profileControlsAvailable = false
        activeModelSizeMB = 0

        let ext = url.pathExtension.lowercased()
        let validExts = Set(["mlmodelc", "mlpackage", "mlmodel"])
        guard validExts.contains(ext) else {
            lastStatus = "Unsupported model item: import a single .mlmodelc, .mlpackage, or .mlmodel file."
            DiagnosticLogger.shared.recordError(context: "Core ML load", message: lastStatus)
            return
        }
        let fm = FileManager.default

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
            } else {
                compiledURL = url
            }

            let modelSizeMB = max(Self.directorySize(at: compiledURL) / (1024 * 1024), 1)
            guard modelSizeMB <= hardCapMB,
                  ai_limits_reserve_modality(AI_MODALITY_TEXT, modelSizeMB) else {
                lastStatus = "Rejected \(displayName): estimated model size exceeds the A15 memory guard."
                DiagnosticLogger.shared.recordError(context: "Core ML load", message: lastStatus)
                refreshStats()
                return
            }
            let model = try MLModel(contentsOf: compiledURL, configuration: config)
            activeMLModel = model
            loadedModelName = compiledURL.lastPathComponent
            UserDefaults.standard.set(compiledURL.lastPathComponent, forKey: Self.persistedModelNameKey)
            activeModelSizeMB = modelSizeMB
            loadedModelInputs = model.modelDescription.inputDescriptionsByName.map {
                "\($0.key) (\($0.value.type.rawValue)\($0.value.isOptional ? ", optional" : ""))"
            }.sorted()
            loadedModelOutputs = model.modelDescription.outputDescriptionsByName.map { name, description in
                if let constraint = description.multiArrayConstraint {
                    return "\(name) (multiArray \(constraint.shape))"
                }
                return "\(name) (\(description.type.rawValue))"
            }.sorted()
            profileControlsAvailable = Self.hasProfileInputs(model)
            let profileStatus = profileControlsAvailable
                ? "Low–Ultra controls available"
                : "Model has no matching effort inputs"
            lastStatus = "Active Core ML: \(compiledURL.lastPathComponent) • \(computeUnitLabel) • \(profileStatus)"
            refreshStats()
        } catch {
            ai_limits_release_modality(AI_MODALITY_TEXT)
            lastStatus = "Core ML load error: \(error.localizedDescription)"
            DiagnosticLogger.shared.recordError(context: "Core ML load", error: error)
            refreshStats()
        }
    }

    private func loadDiffusion(from folder: URL) {
        ai_limits_release_modality(AI_MODALITY_TEXT)
        activeMLModel = nil
        diffusionFolder = folder
        loadedModelName = folder.lastPathComponent
        loadedModelInputs = []
        loadedModelOutputs = []
        profileControlsAvailable = false
        activeModelSizeMB = max(Self.directorySize(at: folder) / (1024 * 1024), 1)
        UserDefaults.standard.set(folder.lastPathComponent, forKey: Self.persistedModelNameKey)
        lastStatus = "Active Stable Diffusion: \(folder.lastPathComponent) (CPU + Neural Engine)"
        refreshStats()
    }

    nonisolated private static func isDiffusionFolder(_ url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory),
              isDirectory.boolValue else { return false }
        let hasTextEncoder = FileManager.default.fileExists(
            atPath: url.appendingPathComponent("TextEncoder.mlmodelc").path
        )
        let hasUnet = FileManager.default.fileExists(atPath: url.appendingPathComponent("Unet.mlmodelc").path)
            || FileManager.default.fileExists(atPath: url.appendingPathComponent("UnetChunk1.mlmodelc").path)
        let hasDecoder = FileManager.default.fileExists(
            atPath: url.appendingPathComponent("VAEDecoder.mlmodelc").path
        )
        return hasTextEncoder && hasUnet && hasDecoder
    }

    func generateText(prompt: String) async throws -> String {
        try await runGeneration(task: .text) {
            let output = try await self.predict(prompt: prompt, task: .text)
            return try LocalModelInference.text(from: output)
        }
    }

    func generateImage(prompt: String, dimension: UInt32) async throws -> UIImage {
        try await runGeneration(task: .image) {
            if let folder = self.diffusionFolder {
                let images = try await self.generateDiffusionImages(prompt: prompt, folder: folder, count: 1)
                guard let image = images.first else {
                    throw LocalInferenceError.invalidOutput("Stable Diffusion produced no image.")
                }
                return LocalModelInference.image(from: image)
            }
            let output = try await self.predict(
                prompt: prompt,
                task: .image,
                width: Int(dimension),
                height: Int(dimension)
            )
            return try LocalModelInference.image(from: output)
        }
    }

    func generateVideoURL(
        prompt: String,
        dimension: UInt32,
        frameCount: UInt32,
        fps: Int32
    ) async throws -> URL {
        try await runGeneration(task: .video) {
            if let folder = self.diffusionFolder {
                let images = try await self.generateDiffusionImages(
                    prompt: prompt,
                    folder: folder,
                    count: Int(frameCount)
                )
                let frames = try LocalModelInference.video(from: images)
                return try VideoExporter.exportMP4(
                    rgbaFrames: frames.rgba,
                    width: frames.width,
                    height: frames.height,
                    frameCount: frames.frameCount,
                    fps: fps
                )
            }
            let output = try await self.predict(
                prompt: prompt,
                task: .video,
                width: Int(dimension),
                height: Int(dimension),
                frameCount: Int(frameCount),
                framesPerSecond: Int(fps)
            )
            let frames = try LocalModelInference.video(from: output)
            return try VideoExporter.exportMP4(
                rgbaFrames: frames.rgba,
                width: frames.width,
                height: frames.height,
                frameCount: frames.frameCount,
                fps: fps
            )
        }
    }

    func generateAudioWAV(prompt: String, durationSeconds: UInt32) async throws -> (URL, [CGFloat]) {
        try await runGeneration(task: .audio) {
            let output = try await self.predict(
                prompt: prompt,
                task: .audio,
                durationSeconds: Int(durationSeconds)
            )
            let data = try LocalModelInference.audioWAV(from: output, durationSeconds: Int(durationSeconds))
            let bars = Self.extractWaveformBars(fromWAV: data, barCount: 28)
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent("ai_limits_\(UUID().uuidString.prefix(8)).wav")
            try data.write(to: url, options: .atomic)
            return (url, bars)
        }
    }

    private func predict(
        prompt: String,
        task: LocalInferenceTask,
        width: Int = 0,
        height: Int = 0,
        frameCount: Int = 0,
        durationSeconds: Int = 0,
        framesPerSecond: Int = 0
    ) async throws -> MLFeatureProvider {
        guard let model = activeMLModel else { throw LocalInferenceError.modelNotLoaded }
        let profile = LocalInferenceProfile.load(UInt32(min(max(selectedProfileIndex, 0), 3)))
        guard !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw LocalInferenceError.invalidOutput("Enter a prompt before generating.")
        }
        return try await Task.detached(priority: .userInitiated) {
            try LocalModelInference.predict(
                model: model,
                prompt: prompt,
                task: task,
                profile: profile,
                width: width,
                height: height,
                frameCount: frameCount,
                durationSeconds: durationSeconds,
                framesPerSecond: framesPerSecond
            )
        }.value
    }

    private func generateDiffusionImages(
        prompt: String,
        folder: URL,
        count: Int
    ) async throws -> [CGImage] {
        guard (1...24).contains(count) else {
            throw LocalInferenceError.invalidOutput("Stable Diffusion supports 1–24 images per generation.")
        }
        guard !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw LocalInferenceError.invalidOutput("Enter a prompt before generating.")
        }
        let profile = LocalInferenceProfile.load(UInt32(min(max(selectedProfileIndex, 0), 3)))
        return try await Task.detached(priority: .userInitiated) {
            try DiffusionImage.generate(
                prompt: prompt,
                folder: folder,
                imageCount: count,
                stepCount: profile.steps
            )
        }.value
    }

    private func runGeneration<Result>(
        task: LocalInferenceTask,
        operation: () async throws -> Result
    ) async throws -> Result {
        guard !isGenerating else {
            let error = LocalInferenceError.invalidOutput("Another generation is already running.")
            lastStatus = error.localizedDescription
            DiagnosticLogger.shared.recordError(context: "\(task.rawValue) generation", error: error)
            throw error
        }
        guard activeMLModel != nil || (diffusionFolder != nil && (task == .image || task == .video)) else {
            let error = LocalInferenceError.modelNotLoaded
            lastStatus = error.localizedDescription
            DiagnosticLogger.shared.recordError(context: "\(task.rawValue) generation", error: error)
            throw error
        }
        let taskBudgetMB: UInt64
        switch task {
        case .text: taskBudgetMB = 2_200
        case .image: taskBudgetMB = 1_850
        case .video: taskBudgetMB = 2_600
        case .audio: taskBudgetMB = 420
        }
        let requestedBudgetMB = max(activeModelSizeMB, taskBudgetMB)
        guard ai_limits_reserve_modality(AI_MODALITY_TEXT, requestedBudgetMB) else {
            let error = LocalInferenceError.invalidOutput("Estimated model and inference budget exceeds the 4,096 MiB guard.")
            lastStatus = error.localizedDescription
            DiagnosticLogger.shared.recordError(context: "\(task.rawValue) generation", error: error)
            refreshStats()
            throw error
        }
        isGenerating = true
        activeTaskLabel = task.rawValue.capitalized
        generationStartedAt = Date()
        let startedAt = DispatchTime.now().uptimeNanoseconds
        defer {
            isGenerating = false
            activeTaskLabel = "Idle"
            generationStartedAt = nil
            refreshStats()
        }
        do {
            let result = try await operation()
            lastGenerationSeconds = Double(DispatchTime.now().uptimeNanoseconds - startedAt) / 1_000_000_000
            let duration = generationDurationText(lastGenerationSeconds ?? 0)
            lastStatus = "\(task.rawValue.capitalized) complete • \(duration) • \(loadedModelName ?? "Core ML")"
            return result
        } catch {
            lastGenerationSeconds = Double(DispatchTime.now().uptimeNanoseconds - startedAt) / 1_000_000_000
            lastStatus = "\(task.rawValue.capitalized) failed • \(error.localizedDescription)"
            DiagnosticLogger.shared.recordError(context: "\(task.rawValue) generation", error: error)
            throw error
        }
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

    nonisolated private static func findCompiledComponents(inside folder: URL) -> [URL] {
        let fm = FileManager.default
        let validExtensions = Set(["mlmodelc", "mlpackage", "mlmodel"])
        guard let enumerator = fm.enumerator(
            at: folder,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        var found: [URL] = []
        for case let url as URL in enumerator {
            let ext = url.pathExtension.lowercased()
            if validExtensions.contains(ext) {
                found.append(url)
                enumerator.skipDescendants()
            }
        }
        return found
    }

    private static func hasProfileInputs(_ model: MLModel) -> Bool {
        model.modelDescription.inputDescriptionsByName.keys.contains { name in
            let key = name.lowercased()
            guard let description = model.modelDescription.inputDescriptionsByName[name],
                  description.type == .int64 || description.type == .double else { return false }
            return key.contains("token")
                || key == "max_length"
                || key == "sequence_length"
                || key.contains("step")
                || key.contains("iteration")
                || key.contains("effort")
                || key.contains("quality")
        }
    }

}

import Foundation
import CoreML
import UIKit

struct SavedCoreMLModel: Identifiable, Equatable, Sendable {
    let id: String
    let name: String
    let url: URL
    let sizeMB: UInt64
}

/// Hardware profile, strict 4,096 MiB RAM guard, and local Core ML model manager.
@MainActor
final class A15EngineStore: ObservableObject {
    @Published var reservedMB: UInt64 = 0
    @Published var hardCapMB: UInt64 = 4_096
    @Published var deviceRAMMB: UInt64 = 6_144
    @Published var evictionCount: UInt32 = 0
    @Published var availableOSMemoryMB: UInt64 = 0
    @Published var computeUnitLabel: String = "A15 All (CPU + GPU + NE)"
    @Published var savedModels: [SavedCoreMLModel] = []
    @Published var isRefreshingModels = false
    @Published var loadedModelName: String? = nil
    @Published var activeModelSizeMB: UInt64 = 0
    @Published var loadedModelInputs: [String] = []
    @Published var loadedModelOutputs: [String] = []
    @Published var profileControlsAvailable = false
    @Published var lastStatus: String = "AI Limits v0.1.1 • Import a local Core ML model"
    @Published var isGenerating: Bool = false
    @Published var selectedProfileIndex: Int = UserDefaults.standard.object(forKey: "generationProfile") == nil
        ? 2
        : UserDefaults.standard.integer(forKey: "generationProfile")
    @Published var showsDiagnosticsHUD: Bool = UserDefaults.standard.bool(forKey: "showsDiagnosticsHUD")
    @Published var lastGenerationSeconds: Double?
    @Published var activeTaskLabel: String = "Idle"
    @Published var thermalStateLabel: String = "Unknown"
    @Published var generationStartedAt: Date?

    var selectedComputeUnits: MLComputeUnits = .all
    private var activeMLModel: MLModel? = nil
    private var modelRefreshTask: Task<[SavedCoreMLModel], Never>?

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
        refreshThermalState()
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

    func setDiagnosticsHUDVisible(_ visible: Bool) {
        showsDiagnosticsHUD = visible
        UserDefaults.standard.set(visible, forKey: "showsDiagnosticsHUD")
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

    func setComputeUnits(_ units: MLComputeUnits, label: String) {
        selectedComputeUnits = units
        computeUnitLabel = label
        lastStatus = "Core ML compute units: \(label)"
        if let name = loadedModelName, let saved = savedModels.first(where: { $0.name == name }) {
            loadCoreMLModel(from: saved.url, displayName: saved.name)
        }
    }

    // MARK: - Persistent Core ML Model Discovery

    func refreshSavedModels() {
        guard modelRefreshTask == nil else { return }

        isRefreshingModels = true
        let roots = [modelsDirectory, documentsDirectory]
        let task = Task.detached(priority: .utility) {
            Self.discoverSavedModels(in: roots)
        }
        modelRefreshTask = task

        Task { @MainActor [weak self] in
            let discovered = await task.value
            guard let self else { return }
            self.savedModels = discovered
            self.isRefreshingModels = false
            self.modelRefreshTask = nil
        }
    }

    func importCoreMLModel(at url: URL) {
        do {
            let needsAccess = url.startAccessingSecurityScopedResource()
            defer {
                if needsAccess { url.stopAccessingSecurityScopedResource() }
            }

            let fm = FileManager.default
            guard fm.fileExists(atPath: url.path) else {
                lastStatus = "File or folder not found: \(url.lastPathComponent)"
                return
            }

            let ext = url.pathExtension.lowercased()
            let validExts = Set(["mlmodelc", "mlpackage", "mlmodel"])
            if !validExts.contains(ext) {
                lastStatus = "Unsupported item (.\(ext)). Import a single .mlmodelc, .mlpackage, or .mlmodel file."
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
        ai_limits_release_modality(AI_MODALITY_TEXT)
        activeMLModel = nil
        loadedModelName = nil
        loadedModelInputs = []
        loadedModelOutputs = []
        profileControlsAvailable = false
        activeModelSizeMB = 0

        let ext = url.pathExtension.lowercased()
        let validExts = Set(["mlmodelc", "mlpackage", "mlmodel"])
        guard validExts.contains(ext) else {
            lastStatus = "Unsupported model item: import a single .mlmodelc, .mlpackage, or .mlmodel file."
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
                refreshSavedModels()
            } else {
                compiledURL = url
            }

            let modelSizeMB = max(Self.directorySize(at: compiledURL) / (1024 * 1024), 1)
            guard modelSizeMB <= hardCapMB,
                  ai_limits_reserve_modality(AI_MODALITY_TEXT, modelSizeMB) else {
                lastStatus = "Rejected \(displayName): estimated model size exceeds the A15 memory guard."
                refreshStats()
                return
            }
            let model = try MLModel(contentsOf: compiledURL, configuration: config)
            activeMLModel = model
            loadedModelName = compiledURL.lastPathComponent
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
            refreshStats()
        }
    }

    func unloadModel() {
        ai_limits_release_modality(AI_MODALITY_TEXT)
        activeMLModel = nil
        loadedModelName = nil
        loadedModelInputs = []
        loadedModelOutputs = []
        profileControlsAvailable = false
        activeModelSizeMB = 0
        lastStatus = "No active model • Import a compatible local Core ML model"
        refreshStats()
    }

    func deleteModel(_ model: SavedCoreMLModel) {
        if loadedModelName == model.name {
            unloadModel()
        }
        do {
            try FileManager.default.removeItem(at: model.url)
            refreshSavedModels()
            lastStatus = "Deleted \(model.name)"
        } catch {
            lastStatus = "Delete failed: \(error.localizedDescription)"
        }
    }

    func generateText(prompt: String) async throws -> String {
        try await runGeneration(task: .text) {
            let output = try await self.predict(prompt: prompt, task: .text)
            return try LocalModelInference.text(from: output)
        }
    }

    func generateImage(prompt: String, dimension: UInt32) async throws -> UIImage {
        try await runGeneration(task: .image) {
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

    private func runGeneration<Result>(
        task: LocalInferenceTask,
        operation: () async throws -> Result
    ) async throws -> Result {
        guard !isGenerating else {
            let error = LocalInferenceError.invalidOutput("Another generation is already running.")
            lastStatus = error.localizedDescription
            throw error
        }
        guard activeMLModel != nil else {
            lastStatus = LocalInferenceError.modelNotLoaded.localizedDescription
            throw LocalInferenceError.modelNotLoaded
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

    nonisolated private static func discoverSavedModels(in roots: [URL]) -> [SavedCoreMLModel] {
        let fm = FileManager.default
        let validExtensions = Set(["mlmodelc", "mlpackage", "mlmodel"])
        var discovered: [SavedCoreMLModel] = []
        var seenPaths = Set<String>()

        for root in roots {
            guard let items = try? fm.contentsOfDirectory(
                at: root,
                includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey],
                options: [.skipsHiddenFiles]
            ) else { continue }

            for url in items {
                let path = url.standardizedFileURL.path
                let fileExtension = url.pathExtension.lowercased()
                guard !seenPaths.contains(path),
                      url.lastPathComponent != "Models",
                      validExtensions.contains(fileExtension) else {
                    continue
                }

                let sizeMB = max(directorySize(at: url) / (1024 * 1024), 1)
                discovered.append(SavedCoreMLModel(
                    id: path,
                    name: url.lastPathComponent,
                    url: url,
                    sizeMB: sizeMB
                ))
                seenPaths.insert(path)
            }
        }

        return discovered.sorted {
            $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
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

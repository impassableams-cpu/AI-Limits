import SwiftUI
import UniformTypeIdentifiers
import CoreML

struct CoreMLModelsSheet: View {
    @EnvironmentObject private var engine: A15EngineStore
    @Environment(\.dismiss) private var dismiss
    @State private var showImporter = false

    var body: some View {
        NavigationStack {
            List {
                Section("Import Your Own Core ML Model or Folder") {
                    Button {
                        showImporter = true
                    } label: {
                        Label("Import Model or Compiled SD Folder", systemImage: "folder.badge.plus")
                    }

                    Text("Supports single .mlmodelc / .mlpackage / .mlmodel files AND full compiled folders dropped in Files app (like coreml-stable-diffusion-v1-5-palettized_split_einsum_v2_compiled, ~1.7 GB). Scans both AI Limits/ and AI Limits/Models/.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section("A15 Compute Units") {
                    Picker("Hardware", selection: Binding(
                        get: { engine.computeUnitLabel },
                        set: { newVal in
                            switch newVal {
                            case "A15 CPU + GPU":
                                engine.setComputeUnits(.cpuAndGPU, label: newVal)
                            case "A15 CPU + NE":
                                engine.setComputeUnits(.cpuAndNeuralEngine, label: newVal)
                            default:
                                engine.setComputeUnits(.all, label: "A15 All (CPU + GPU + NE)")
                            }
                        }
                    )) {
                        Text("All (CPU + GPU + NE)").tag("A15 All (CPU + GPU + NE)")
                        Text("CPU + GPU").tag("A15 CPU + GPU")
                        Text("CPU + Neural Engine").tag("A15 CPU + NE")
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                }

                Section("Saved Models & Folders (\(engine.savedModels.count))") {
                    if engine.savedModels.isEmpty {
                        Text("No Core ML models found yet. Tap Import above or drop your folder into AI Limits/ or AI Limits/Models/ in the Files app.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(engine.savedModels) { model in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(model.name)
                                        .font(.subheadline.weight(.semibold))
                                        .lineLimit(2)
                                    let kind = model.isPipelineFolder ? "SD Folder (\(model.componentCount) parts)" : "Core ML Model"
                                    Text("\(model.sizeMB) MB • \(kind) • \(engine.loadedModelName == model.name ? "Active" : "Tap Load")")
                                        .font(.caption)
                                        .foregroundStyle(engine.loadedModelName == model.name ? .green : .secondary)
                                }
                                Spacer()
                                if engine.loadedModelName == model.name {
                                    Button("Unload") {
                                        engine.unloadModel()
                                    }
                                    .font(.caption.weight(.semibold))
                                } else {
                                    Button("Load") {
                                        engine.loadCoreMLModel(from: model.url, displayName: model.name)
                                    }
                                    .font(.caption.weight(.semibold))
                                }
                            }
                            .swipeActions(edge: .trailing) {
                                Button(role: .destructive) {
                                    engine.deleteModel(model)
                                } label: {
                                    Label("Delete", systemImage: "trash")
                                }
                            }
                        }
                    }
                }

                if let active = engine.loadedModelName {
                    Section("Active Model Schema") {
                        Text(active)
                            .font(.subheadline.weight(.semibold))
                        if !engine.loadedPipelineComponents.isEmpty {
                            Text("Components: \(engine.loadedPipelineComponents.joined(separator: ", "))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        if !engine.loadedModelInputs.isEmpty {
                            Text("Inputs: \(engine.loadedModelInputs.joined(separator: ", "))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        if !engine.loadedModelOutputs.isEmpty {
                            Text("Outputs: \(engine.loadedModelOutputs.joined(separator: ", "))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                Section("Status") {
                    Text(engine.lastStatus)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Core ML Models")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
            .onAppear {
                engine.refreshSavedModels()
            }
            .fileImporter(
                isPresented: $showImporter,
                allowedContentTypes: [.folder, .data, .item],
                allowsMultipleSelection: false
            ) { result in
                if case .success(let urls) = result, let first = urls.first {
                    engine.importCoreMLModel(at: first)
                }
            }
        }
    }
}

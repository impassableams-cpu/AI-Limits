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
                Section("Import Your Own Core ML Model") {
                    Button {
                        showImporter = true
                    } label: {
                        Label("Import .mlmodelc / .mlpackage / .mlmodel", systemImage: "plus.circle.fill")
                    }

                    Text("Models are copied into Documents/Models/ and stay available offline across launches. Files under 4,096 MB are accepted for A15 Bionic.")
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

                Section("Saved Models (\(engine.savedModels.count))") {
                    if engine.savedModels.isEmpty {
                        Text("No Core ML models imported yet. Tap Import above or drop files into AI Limits/Models via Files app.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(engine.savedModels) { model in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(model.name)
                                        .font(.subheadline.weight(.semibold))
                                    Text("\(model.sizeMB) MB • \(engine.loadedModelName == model.name ? "Active" : "Tap to load")")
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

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
                Section("Import One Local Model") {
                    Button {
                        showImporter = true
                    } label: {
                        Label("Import All-in-One Model", systemImage: "folder.badge.plus")
                    }

                    Text("Choose one .mlmodelc, .mlpackage, or .mlmodel file from Files. The app inspects its schema and only runs tasks it can support locally.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section("Developer Options") {
                    Toggle(
                        "Show Diagnostics HUD",
                        isOn: Binding(
                            get: { engine.showsDiagnosticsHUD },
                            set: { engine.setDiagnosticsHUDVisible($0) }
                        )
                    )

                    Picker("Speed / Quality", selection: Binding(
                        get: { engine.selectedProfileIndex },
                        set: { engine.setGenerationProfile($0) }
                    )) {
                        Text("Low").tag(0)
                        Text("Medium").tag(1)
                        Text("High").tag(2)
                        Text("Ultra").tag(3)
                    }
                    .pickerStyle(.segmented)
                    Text("Low uses the least inference effort; Ultra uses the most. Elapsed time is measured, not guaranteed.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if engine.loadedModelName != nil && !engine.profileControlsAvailable {
                        Text("The loaded model exposes no matching effort inputs, so these profile choices will not change its inference settings.")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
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
                    if engine.isRefreshingModels {
                        Label("Scanning local models...", systemImage: "ellipsis")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else if engine.savedModels.isEmpty {
                        Text("No Core ML models found. Tap Import above to select a model from Files.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(engine.savedModels) { model in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(model.name)
                                        .font(.subheadline.weight(.semibold))
                                        .lineLimit(2)
                                    Text("\(model.sizeMB) MB • Core ML Model • \(engine.loadedModelName == model.name ? "Active" : "Tap Load")")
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

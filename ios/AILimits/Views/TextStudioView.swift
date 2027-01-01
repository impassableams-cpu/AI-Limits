import SwiftUI
import UniformTypeIdentifiers
import CoreML

struct TextStudioView: View {
    @EnvironmentObject private var engine: A15EngineStore
    @State private var prompt: String = "Explain A15 Bionic RAM limits and Core ML"
    @State private var output: String = ""
    @State private var maxTokens: Double = 512
    @State private var temperature: Double = 0.7
    @State private var showImporter = false

    var body: some View {
        NavigationStack {
            ZStack {
                LiquidBackdrop()
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        headerCard

                        VStack(alignment: .leading, spacing: 10) {
                            Label("Prompt", systemImage: "text.bubble.fill")
                                .font(.headline)
                            TextEditor(text: $prompt)
                                .scrollContentBackground(.hidden)
                                .frame(minHeight: 92)
                                .padding(10)
                                .background(.black.opacity(0.22), in: RoundedRectangle(cornerRadius: 14))
                                .foregroundStyle(.white)

                            HStack {
                                Text("Tokens: \(Int(maxTokens))")
                                    .font(.caption.monospacedDigit())
                                Slider(value: $maxTokens, in: 64...2048, step: 64)
                            }
                            HStack {
                                Text(String(format: "Temp: %.2f", temperature))
                                    .font(.caption.monospacedDigit())
                                Slider(value: $temperature, in: 0.0...1.5, step: 0.05)
                            }

                            HStack(spacing: 12) {
                                Button {
                                    Task {
                                        output = await engine.generateText(
                                            prompt: prompt,
                                            maxTokens: UInt32(maxTokens),
                                            temperature: Float(temperature)
                                        )
                                    }
                                } label: {
                                    Label(engine.isGenerating ? "Generating..." : "Generate", systemImage: "sparkles")
                                        .font(.subheadline.weight(.semibold))
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 12)
                                }
                                .liquidGlass(in: Capsule(), tint: .cyan, interactive: true)
                                .disabled(engine.isGenerating)

                                Button {
                                    showImporter = true
                                } label: {
                                    Image(systemName: "square.and.arrow.down")
                                        .font(.subheadline.weight(.semibold))
                                        .padding(12)
                                }
                                .liquidGlass(in: Circle(), interactive: true)
                                .accessibilityLabel("Import Core ML Model")
                            }
                        }
                        .padding(16)
                        .liquidGlass(in: RoundedRectangle(cornerRadius: 24, style: .continuous))

                        if !output.isEmpty {
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    Label("Local Output", systemImage: "cpu.fill")
                                        .font(.headline)
                                    Spacer()
                                    Button("Copy") {
                                        UIPasteboard.general.string = output
                                    }
                                    .font(.caption.weight(.semibold))
                                }
                                Text(output)
                                    .font(.body)
                                    .textSelection(.enabled)
                                    .foregroundStyle(.white.opacity(0.92))
                            }
                            .padding(16)
                            .liquidGlass(in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                        }

                        Color.clear.frame(height: 110)
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                }
            }
            .navigationTitle("Text")
            .fileImporter(
                isPresented: $showImporter,
                allowedContentTypes: [.folder, .item],
                allowsMultipleSelection: false
            ) { result in
                if case .success(let urls) = result, let first = urls.first {
                    engine.attachCoreMLModel(at: first)
                }
            }
        }
    }

    private var headerCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Core ML • Rust Engine")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.cyan)
                Spacer()
                Text(engine.computeUnitLabel)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Text(engine.loadedModelName ?? "Local Preview Mode (Attach .mlmodelc / .mlpackage)")
                .font(.caption)
                .foregroundStyle(.white.opacity(0.85))
            Menu("Switch A15 Compute Units") {
                Button("All (CPU + GPU + Neural Engine)") {
                    engine.setComputeUnits(.all, label: "A15 All (CPU + GPU + NE)")
                }
                Button("CPU + GPU Only") {
                    engine.setComputeUnits(.cpuAndGPU, label: "A15 CPU + GPU")
                }
                Button("CPU + Neural Engine") {
                    engine.setComputeUnits(.cpuAndNeuralEngine, label: "A15 CPU + NE")
                }
            }
            .font(.caption.weight(.semibold))
        }
        .padding(14)
        .liquidGlass(in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}

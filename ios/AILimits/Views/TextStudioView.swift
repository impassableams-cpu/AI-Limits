import SwiftUI
import CoreML

struct TextStudioView: View {
    @EnvironmentObject private var engine: A15EngineStore
    @State private var prompt: String = "Explain A15 Bionic RAM limits and Core ML"
    @State private var output: String = ""
    @State private var maxTokens: Double = 512
    @State private var temperature: Double = 0.7
    @State private var showModels = false
    @FocusState private var isPromptFocused: Bool

    var body: some View {
        NavigationStack {
            ZStack {
                LiquidBackdrop()
                    .onTapGesture {
                        isPromptFocused = false
                        hideKeyboard()
                    }
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        headerCard

                        VStack(alignment: .leading, spacing: 10) {
                            Label("Prompt", systemImage: "text.bubble.fill")
                                .font(.headline)
                            TextEditor(text: $prompt)
                                .focused($isPromptFocused)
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
                                    isPromptFocused = false
                                    hideKeyboard()
                                    output = ""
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
                                    isPromptFocused = false
                                    hideKeyboard()
                                    showModels = true
                                } label: {
                                    Image(systemName: "cpu")
                                        .font(.subheadline.weight(.semibold))
                                        .padding(12)
                                }
                                .liquidGlass(in: Circle(), interactive: true)
                                .accessibilityLabel("Manage Core ML Models")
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
                .scrollDismissesKeyboard(.interactively)
            }
            .navigationTitle("Text")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showModels = true
                    } label: {
                        Label("Models", systemImage: "cpu")
                    }
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") {
                        isPromptFocused = false
                        hideKeyboard()
                    }
                    .fontWeight(.semibold)
                }
            }
            .sheet(isPresented: $showModels) {
                CoreMLModelsSheet()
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
            Text(engine.loadedModelName ?? "Local Preview Mode (Tap Models to import .mlmodelc / .mlpackage)")
                .font(.caption)
                .foregroundStyle(.white.opacity(0.85))
            Button("Open Core ML Model Manager (\(engine.savedModels.count) saved)") {
                showModels = true
            }
            .font(.caption.weight(.semibold))
        }
        .padding(14)
        .liquidGlass(in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}

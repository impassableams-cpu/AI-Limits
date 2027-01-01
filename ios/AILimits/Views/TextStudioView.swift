import SwiftUI

struct TextStudioView: View {
    @EnvironmentObject private var engine: A15EngineStore
    @State private var prompt: String = ""
    @State private var output: String = ""
    @State private var conversation: [String] = []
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
                            Label("Message", systemImage: "text.bubble.fill")
                                .font(.headline)
                            TextEditor(text: $prompt)
                                .focused($isPromptFocused)
                                .scrollContentBackground(.hidden)
                                .frame(minHeight: 92)
                                .padding(10)
                                .background(.black.opacity(0.22), in: RoundedRectangle(cornerRadius: 14))
                                .foregroundStyle(.white)

                            InferenceProfilePicker()

                            HStack(spacing: 12) {
                                Button {
                                    isPromptFocused = false
                                    hideKeyboard()
                                    let message = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
                                    guard !message.isEmpty else { return }
                                    let context = (conversation + ["User: \(message)", "Assistant:"])
                                        .joined(separator: "\n")
                                    Task {
                                        do {
                                            let answer = try await engine.generateText(prompt: context)
                                            conversation.append("User: \(message)")
                                            conversation.append("Assistant: \(answer)")
                                            output = conversation.joined(separator: "\n\n")
                                            prompt = ""
                                        } catch {
                                            output = conversation.joined(separator: "\n\n")
                                        }
                                    }
                                } label: {
                                    Label(engine.isGenerating ? "Thinking..." : "Send", systemImage: "paperplane.fill")
                                        .font(.subheadline.weight(.semibold))
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 12)
                                }
                                .liquidGlass(in: Capsule(), tint: .cyan, interactive: true)
                                .disabled(engine.isGenerating)

                                Button {
                                    conversation = []
                                    output = ""
                                    prompt = ""
                                } label: {
                                    Image(systemName: "trash")
                                        .font(.subheadline.weight(.semibold))
                                        .padding(12)
                                }
                                .liquidGlass(in: Circle(), interactive: true)
                                .accessibilityLabel("Clear conversation")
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
                Text("Local Core ML • Rust profiles")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.cyan)
                Spacer()
                Text(engine.computeUnitLabel)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Text(engine.loadedModelName ?? "Import a compatible all-in-one local Core ML model")
                .font(.caption)
                .foregroundStyle(.white.opacity(0.85))
            Button("Open Core ML Model Manager (\(engine.savedModels.count) saved)") {
                showModels = true
            }
            .font(.caption.weight(.semibold))
            Text(engine.lastStatus)
                .font(.caption2)
                .foregroundStyle(engine.lastStatus.localizedCaseInsensitiveContains("failed")
                    ? Color.red
                    : Color.secondary)
        }
        .padding(14)
        .liquidGlass(in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}

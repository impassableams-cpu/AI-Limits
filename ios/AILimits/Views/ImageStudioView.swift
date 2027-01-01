import SwiftUI

struct ImageStudioView: View {
    @EnvironmentObject private var engine: A15EngineStore
    @State private var prompt: String = "Will Smith eating spaghetti"
    @State private var dimension: Int = 512
    @State private var generatedImage: UIImage? = nil
    @FocusState private var isPromptFocused: Bool

    private let allowedDims = [384, 512, 768, 1024]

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
                        DefaultStableDiffusionSetupCard()

                        VStack(alignment: .leading, spacing: 12) {
                            Label("Image Prompt", systemImage: "photo.fill")
                                .font(.headline)
                            TextField("Describe the image to generate...", text: $prompt, axis: .vertical)
                                .focused($isPromptFocused)
                                .submitLabel(.done)
                                .onSubmit {
                                    isPromptFocused = false
                                    hideKeyboard()
                                }
                                .lineLimit(2...4)
                                .padding(12)
                                .background(.black.opacity(0.22), in: RoundedRectangle(cornerRadius: 14))
                                .foregroundStyle(.white)

                            Picker("Resolution", selection: $dimension) {
                                ForEach(allowedDims, id: \.self) { dim in
                                    Text("\(dim)p").tag(dim)
                                }
                            }
                            .pickerStyle(.segmented)

                            InferenceProfilePicker()

                            Button {
                                isPromptFocused = false
                                hideKeyboard()
                                generatedImage = nil
                                Task {
                                    do {
                                        generatedImage = try await engine.generateImage(
                                            prompt: prompt,
                                            dimension: UInt32(dimension)
                                        )
                                    } catch {
                                        generatedImage = nil
                                    }
                                }
                            } label: {
                                Label(engine.isGenerating ? "Generating Image..." : "Generate Image", systemImage: "wand.and.stars")
                                    .font(.subheadline.weight(.semibold))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 12)
                            }
                            .liquidGlass(in: Capsule(), tint: .purple, interactive: true)
                            .disabled(engine.isGenerating || !engine.hasInferenceModel)

                            EngineStatusLine()
                        }
                        .padding(16)
                        .liquidGlass(in: RoundedRectangle(cornerRadius: 24, style: .continuous))

                        if let img = generatedImage {
                            VStack(spacing: 12) {
                                Image(uiImage: img)
                                    .resizable()
                                    .interpolation(.high)
                                    .antialiased(true)
                                    .scaledToFit()
                                    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))

                                HStack {
                                    Text("\(dimension)×\(dimension) • \(engine.lastGenerationSeconds.map(generationDurationText) ?? "")")
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                    Spacer()
                                    ShareLink(
                                        item: Image(uiImage: img),
                                        preview: SharePreview("AI Limits Image", image: Image(uiImage: img))
                                    ) {
                                        Label("Share", systemImage: "square.and.arrow.up")
                                            .font(.caption.weight(.semibold))
                                    }
                                }
                            }
                            .padding(14)
                            .liquidGlass(in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                        }

                        Color.clear.frame(height: 110)
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                }
                .scrollDismissesKeyboard(.interactively)
            }
            .navigationTitle("Image")
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    CoreMLImportButton()
                    DiagnosticLogExportButton()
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
        }
    }
}

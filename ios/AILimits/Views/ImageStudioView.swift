import SwiftUI

struct ImageStudioView: View {
    @EnvironmentObject private var engine: A15EngineStore
    @State private var prompt: String = "Iridescent liquid glass ocean wave"
    @State private var dimension: Int = 384
    @State private var steps: Double = 14
    @State private var seed: Int = 42
    @State private var generatedImage: UIImage? = nil

    private let allowedDims = [256, 384, 512]

    var body: some View {
        NavigationStack {
            ZStack {
                LiquidBackdrop()
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        VStack(alignment: .leading, spacing: 12) {
                            Label("Image Prompt (Max 512×512)", systemImage: "photo.fill")
                                .font(.headline)
                            TextField("Describe an image...", text: $prompt, axis: .vertical)
                                .lineLimit(2...4)
                                .padding(12)
                                .background(.black.opacity(0.22), in: RoundedRectangle(cornerRadius: 14))
                                .foregroundStyle(.white)

                            Picker("Resolution", selection: $dimension) {
                                ForEach(allowedDims, id: \.self) { dim in
                                    Text("\(dim)×\(dim)").tag(dim)
                                }
                            }
                            .pickerStyle(.segmented)

                            HStack {
                                Text("Steps: \(Int(steps))")
                                    .font(.caption.monospacedDigit())
                                Slider(value: $steps, in: 4...30, step: 1)
                            }

                            HStack(spacing: 12) {
                                Button {
                                    seed = Int.random(in: 1...99_999)
                                    Task {
                                        generatedImage = await engine.generateImage(
                                            prompt: prompt,
                                            dimension: UInt32(dimension),
                                            steps: UInt32(steps),
                                            seed: UInt64(seed)
                                        )
                                    }
                                } label: {
                                    Label(engine.isGenerating ? "Rendering..." : "Generate Image", systemImage: "wand.and.stars")
                                        .font(.subheadline.weight(.semibold))
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 12)
                                }
                                .liquidGlass(in: Capsule(), tint: .purple, interactive: true)
                                .disabled(engine.isGenerating)
                            }
                        }
                        .padding(16)
                        .liquidGlass(in: RoundedRectangle(cornerRadius: 24, style: .continuous))

                        if let img = generatedImage {
                            VStack(spacing: 12) {
                                Image(uiImage: img)
                                    .resizable()
                                    .interpolation(.high)
                                    .scaledToFit()
                                    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))

                                HStack {
                                    Text("\(dimension)×\(dimension) • Seed #\(seed) • Rust RGBA")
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
            }
            .navigationTitle("Image")
        }
    }
}

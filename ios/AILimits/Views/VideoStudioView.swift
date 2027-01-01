import SwiftUI
import AVKit

struct VideoStudioView: View {
    @EnvironmentObject private var engine: A15EngineStore
    @State private var prompt: String = "Will Smith eating spaghetti"
    @State private var frameCount: Double = 18
    @State private var fps: Double = 12
    @State private var dimension: Int = 384
    @State private var videoURL: URL? = nil
    @State private var player: AVPlayer? = nil
    @State private var showModels = false
    @FocusState private var isPromptFocused: Bool

    private let allowedDims = [256, 384, 512]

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
                        VStack(alignment: .leading, spacing: 12) {
                            Label("Video Prompt (up to 512×512)", systemImage: "video.fill")
                                .font(.headline)
                            TextField("Describe the video to generate...", text: $prompt, axis: .vertical)
                                .focused($isPromptFocused)
                                .submitLabel(.done)
                                .onSubmit {
                                    isPromptFocused = false
                                    hideKeyboard()
                                }
                                .lineLimit(2...3)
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

                            HStack {
                                Text("Frames: \(Int(frameCount))")
                                    .font(.caption.monospacedDigit())
                                Slider(value: $frameCount, in: 8...24, step: 2)
                            }
                            HStack {
                                Text("FPS: \(Int(fps))")
                                    .font(.caption.monospacedDigit())
                                Slider(value: $fps, in: 8...16, step: 2)
                            }

                            Button {
                                isPromptFocused = false
                                hideKeyboard()
                                player?.pause()
                                player = nil
                                videoURL = nil
                                Task {
                                    do {
                                        let url = try await engine.generateVideoURL(
                                            prompt: prompt,
                                            dimension: UInt32(dimension),
                                            frameCount: UInt32(frameCount),
                                            fps: Int32(fps)
                                        )
                                        videoURL = url
                                        let p = AVPlayer(url: url)
                                        player = p
                                        p.play()
                                    } catch {
                                        videoURL = nil
                                        player = nil
                                    }
                                }
                            } label: {
                                Label(engine.isGenerating ? "Encoding High-Bitrate MP4..." : "Generate Video", systemImage: "film.stack")
                                    .font(.subheadline.weight(.semibold))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 12)
                            }
                            .liquidGlass(in: Capsule(), tint: .orange, interactive: true)
                            .disabled(engine.isGenerating)

                            EngineStatusLine()
                        }
                        .padding(16)
                        .liquidGlass(in: RoundedRectangle(cornerRadius: 24, style: .continuous))

                        if let player, let url = videoURL {
                            VStack(spacing: 12) {
                                VideoPlayer(player: player)
                                    .frame(height: 300)
                                    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))

                                HStack {
                                    Text("\(dimension)×\(dimension) • H.264 • \(Int(frameCount))f • \(engine.lastGenerationSeconds.map(generationDurationText) ?? "")")
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                    Spacer()
                                    ShareLink(item: url) {
                                        Label("Export MP4", systemImage: "square.and.arrow.up")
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
            .navigationTitle("Video")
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
}

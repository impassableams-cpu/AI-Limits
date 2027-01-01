import SwiftUI
import AVKit

struct VideoStudioView: View {
    @EnvironmentObject private var engine: A15EngineStore
    @State private var prompt: String = "Sunset liquid ripple motion loop"
    @State private var frameCount: Double = 16
    @State private var fps: Double = 12
    @State private var dimension: Int = 256
    @State private var videoURL: URL? = nil
    @State private var player: AVPlayer? = nil

    private let allowedDims = [192, 256, 384]

    var body: some View {
        NavigationStack {
            ZStack {
                LiquidBackdrop()
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        VStack(alignment: .leading, spacing: 12) {
                            Label("Video Prompt (Max 384×384)", systemImage: "video.fill")
                                .font(.headline)
                            TextField("Describe a motion loop...", text: $prompt, axis: .vertical)
                                .lineLimit(2...3)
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
                                Task {
                                    let url = await engine.generateVideoURL(
                                        prompt: prompt,
                                        dimension: UInt32(dimension),
                                        frameCount: UInt32(frameCount),
                                        fps: Int32(fps),
                                        seed: UInt64.random(in: 1...99_999)
                                    )
                                    videoURL = url
                                    if let url {
                                        let p = AVPlayer(url: url)
                                        player = p
                                        p.play()
                                    }
                                }
                            } label: {
                                Label(engine.isGenerating ? "Encoding MP4..." : "Generate Video", systemImage: "film.stack")
                                    .font(.subheadline.weight(.semibold))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 12)
                            }
                            .liquidGlass(in: Capsule(), tint: .orange, interactive: true)
                            .disabled(engine.isGenerating)
                        }
                        .padding(16)
                        .liquidGlass(in: RoundedRectangle(cornerRadius: 24, style: .continuous))

                        if let player, let url = videoURL {
                            VStack(spacing: 12) {
                                VideoPlayer(player: player)
                                    .frame(height: 280)
                                    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))

                                HStack {
                                    Text("\(dimension)×\(dimension) • \(Int(frameCount))f @ \(Int(fps))fps")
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
            }
            .navigationTitle("Video")
        }
    }
}

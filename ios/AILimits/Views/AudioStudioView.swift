import SwiftUI
import AVFoundation

struct AudioStudioView: View {
    @EnvironmentObject private var engine: A15EngineStore
    @State private var prompt: String = "Calm ambient glass chime"
    @State private var duration: Double = 4
    @State private var wavURL: URL? = nil
    @State private var audioPlayer: AVAudioPlayer? = nil
    @State private var isPlaying: Bool = false

    var body: some View {
        NavigationStack {
            ZStack {
                LiquidBackdrop()
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        VStack(alignment: .leading, spacing: 12) {
                            Label("Audio Prompt (24 kHz WAV)", systemImage: "waveform")
                                .font(.headline)
                            TextField("Describe sound or mood...", text: $prompt, axis: .vertical)
                                .lineLimit(2...3)
                                .padding(12)
                                .background(.black.opacity(0.22), in: RoundedRectangle(cornerRadius: 14))
                                .foregroundStyle(.white)

                            HStack {
                                Text("Duration: \(Int(duration))s")
                                    .font(.caption.monospacedDigit())
                                Slider(value: $duration, in: 1...8, step: 1)
                            }

                            Button {
                                Task {
                                    stopPlayback()
                                    if let url = await engine.generateAudioWAV(
                                        prompt: prompt,
                                        durationSeconds: UInt32(duration),
                                        seed: UInt64.random(in: 1...99_999)
                                    ) {
                                        wavURL = url
                                        playAudio(url: url)
                                    }
                                }
                            } label: {
                                Label(engine.isGenerating ? "Synthesizing..." : "Generate Audio", systemImage: "music.note")
                                    .font(.subheadline.weight(.semibold))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 12)
                            }
                            .liquidGlass(in: Capsule(), tint: .mint, interactive: true)
                            .disabled(engine.isGenerating)
                        }
                        .padding(16)
                        .liquidGlass(in: RoundedRectangle(cornerRadius: 24, style: .continuous))

                        if let url = wavURL {
                            VStack(spacing: 14) {
                                HStack(spacing: 6) {
                                    ForEach(0..<18, id: \.self) { i in
                                        Capsule()
                                            .fill(Color.mint.opacity(isPlaying ? 0.9 : 0.45))
                                            .frame(width: 6, height: CGFloat(14 + ((i * 19) % 34)))
                                    }
                                }
                                .frame(height: 54)

                                HStack {
                                    Button {
                                        if isPlaying {
                                            stopPlayback()
                                        } else {
                                            playAudio(url: url)
                                        }
                                    } label: {
                                        Label(isPlaying ? "Stop" : "Play WAV", systemImage: isPlaying ? "stop.fill" : "play.fill")
                                            .font(.subheadline.weight(.semibold))
                                            .padding(.horizontal, 18)
                                            .padding(.vertical, 8)
                                    }
                                    .liquidGlass(in: Capsule(), tint: .mint, interactive: true)

                                    Spacer()

                                    ShareLink(item: url) {
                                        Label("Share", systemImage: "square.and.arrow.up")
                                            .font(.caption.weight(.semibold))
                                    }
                                }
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
            .navigationTitle("Audio")
            .onDisappear {
                stopPlayback()
            }
        }
    }

    private func playAudio(url: URL) {
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
            try AVAudioSession.sharedInstance().setActive(true)
            let p = try AVAudioPlayer(contentsOf: url)
            p.numberOfLoops = 0
            p.prepareToPlay()
            p.play()
            audioPlayer = p
            isPlaying = true
        } catch {
            isPlaying = false
        }
    }

    private func stopPlayback() {
        audioPlayer?.stop()
        isPlaying = false
    }
}

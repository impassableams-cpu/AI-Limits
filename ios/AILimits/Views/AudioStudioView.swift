import SwiftUI
import AVFoundation

private final class AudioPlaybackDelegate: NSObject, AVAudioPlayerDelegate {
    let onFinish: () -> Void
    init(onFinish: @escaping () -> Void) {
        self.onFinish = onFinish
    }
    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        DispatchQueue.main.async {
            self.onFinish()
        }
    }
}

struct AudioStudioView: View {
    @EnvironmentObject private var engine: A15EngineStore
    @State private var prompt: String = "Trap drum beat with heavy kick"
    @State private var duration: Double = 4
    @State private var wavURL: URL? = nil
    @State private var waveformBars: [CGFloat] = []
    @State private var audioPlayer: AVAudioPlayer? = nil
    @State private var playbackDelegate: AudioPlaybackDelegate? = nil
    @State private var isPlaying: Bool = false
    @State private var showModels = false
    @FocusState private var isPromptFocused: Bool

    private let stylePresets = [
        "Trap drum beat",
        "Rain storm ocean",
        "Lofi piano melody",
        "808 bass wobble",
        "Retro synth game",
        "Acoustic guitar pluck",
    ]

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
                            Label("Audio Prompt (24 kHz WAV)", systemImage: "waveform")
                                .font(.headline)
                            TextField("Describe drums, rain, piano, bass, synth, guitar...", text: $prompt, axis: .vertical)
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

                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 8) {
                                    ForEach(stylePresets, id: \.self) { preset in
                                        Button(preset) {
                                            prompt = preset
                                            isPromptFocused = false
                                            hideKeyboard()
                                        }
                                        .font(.caption.weight(.semibold))
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 6)
                                        .background(
                                            prompt.lowercased() == preset.lowercased()
                                                ? Color.mint.opacity(0.38)
                                                : Color.white.opacity(0.10),
                                            in: Capsule()
                                        )
                                        .foregroundStyle(.white)
                                    }
                                }
                            }

                            HStack {
                                Text("Duration: \(Int(duration))s")
                                    .font(.caption.monospacedDigit())
                                Slider(value: $duration, in: 2...8, step: 1)
                            }

                            Button {
                                isPromptFocused = false
                                hideKeyboard()
                                stopPlayback()
                                wavURL = nil
                                waveformBars = []
                                let freshSeed = engine.nextFreshSeed()
                                Task {
                                    if let (url, bars) = await engine.generateAudioWAV(
                                        prompt: prompt,
                                        durationSeconds: UInt32(duration),
                                        seed: freshSeed
                                    ) {
                                        wavURL = url
                                        waveformBars = bars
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
                                HStack(alignment: .center, spacing: 4) {
                                    ForEach(Array(waveformBars.enumerated()), id: \.offset) { _, amp in
                                        Capsule()
                                            .fill(Color.mint.opacity(isPlaying ? 0.95 : 0.55))
                                            .frame(maxWidth: .infinity)
                                            .frame(height: max(8, amp * 58))
                                    }
                                }
                                .frame(height: 62)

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
                .scrollDismissesKeyboard(.interactively)
            }
            .navigationTitle("Audio")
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
            let delegate = AudioPlaybackDelegate {
                isPlaying = false
            }
            playbackDelegate = delegate
            p.delegate = delegate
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

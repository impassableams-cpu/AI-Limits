import SwiftUI

enum StudioTab: String, CaseIterable, Identifiable {
    case text = "Text"
    case image = "Image"
    case video = "Video"
    case audio = "Audio"

    var id: String { rawValue }

    var systemImage: String {
        switch self {
        case .text: return "text.bubble.fill"
        case .image: return "photo.fill"
        case .video: return "video.fill"
        case .audio: return "waveform"
        }
    }
}

struct ContentView: View {
    @EnvironmentObject private var engine: A15EngineStore
    @State private var selectedTab: StudioTab = .text

    var body: some View {
        ZStack(alignment: .topTrailing) {
            if #available(iOS 26.0, *) {
                TabView(selection: $selectedTab) {
                    Tab(StudioTab.text.rawValue, systemImage: StudioTab.text.systemImage, value: .text) {
                        TextStudioView()
                    }
                    Tab(StudioTab.image.rawValue, systemImage: StudioTab.image.systemImage, value: .image) {
                        ImageStudioView()
                    }
                    Tab(StudioTab.video.rawValue, systemImage: StudioTab.video.systemImage, value: .video) {
                        VideoStudioView()
                    }
                    Tab(StudioTab.audio.rawValue, systemImage: StudioTab.audio.systemImage, value: .audio) {
                        AudioStudioView()
                    }
                }
                .tabBarMinimizeBehavior(.onScrollDown)
                .tabViewBottomAccessory {
                    MemoryGuardPill()
                }
            } else {
                ZStack(alignment: .bottom) {
                    Group {
                        switch selectedTab {
                        case .text: TextStudioView()
                        case .image: ImageStudioView()
                        case .video: VideoStudioView()
                        case .audio: AudioStudioView()
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                    VStack(spacing: 8) {
                        MemoryGuardPill()
                            .liquidGlass(in: Capsule())
                            .padding(.horizontal, 28)

                        HStack(spacing: 6) {
                            ForEach(StudioTab.allCases) { tab in
                                Button {
                                    withAnimation(.spring(response: 0.32, dampingFraction: 0.78)) {
                                        selectedTab = tab
                                    }
                                } label: {
                                    VStack(spacing: 3) {
                                        Image(systemName: tab.systemImage)
                                            .font(.system(size: 16, weight: .semibold))
                                        Text(tab.rawValue)
                                            .font(.caption2.weight(.semibold))
                                    }
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 10)
                                    .foregroundStyle(selectedTab == tab ? .white : .white.opacity(0.62))
                                    .background {
                                        if selectedTab == tab {
                                            Capsule().fill(.white.opacity(0.18))
                                        }
                                    }
                                }
                            }
                        }
                        .padding(6)
                        .liquidGlass(in: Capsule())
                        .padding(.horizontal, 18)
                    }
                    .padding(.bottom, 8)
                }
            }

            if engine.showsDiagnosticsHUD {
                GameDiagnosticsHUD()
                    .padding(.top, 56)
                    .padding(.trailing, 10)
                    .transition(.opacity)
                    .allowsHitTesting(false)
            }
        }
        .preferredColorScheme(.dark)
        .animation(.easeInOut(duration: 0.2), value: engine.showsDiagnosticsHUD)
    }
}

private struct GameDiagnosticsHUD: View {
    @EnvironmentObject private var engine: A15EngineStore

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { timeline in
            VStack(alignment: .leading, spacing: 4) {
                Text("A15 // LOCAL DIAGNOSTICS")
                    .fontWeight(.bold)
                    .foregroundStyle(.green)
                metric("TASK", engine.isGenerating ? engine.activeTaskLabel : "Idle")
                metric("TIME", elapsed(at: timeline.date))
                metric("GUARDED", "\(engine.reservedMB)/\(engine.hardCapMB) MiB")
                metric("MODEL", "\(engine.activeModelSizeMB) MiB")
                metric("OS FREE", "\(engine.availableOSMemoryMB) MiB")
                metric("THERMAL", engine.thermalStateLabel)
                metric("PROFILE", profileName)
                metric("MODEL ID", engine.loadedModelName ?? "none")
            }
            .font(.system(size: 10, design: .monospaced))
            .padding(9)
            .background(.black.opacity(0.86), in: RoundedRectangle(cornerRadius: 10))
            .overlay {
                RoundedRectangle(cornerRadius: 10)
                    .stroke(.green.opacity(0.65), lineWidth: 1)
            }
            .foregroundStyle(.white)
            .frame(maxWidth: 250, alignment: .leading)
            .onChange(of: timeline.date) { _, _ in
                engine.refreshStats()
            }
        }
    }

    private func metric(_ label: String, _ value: String) -> some View {
        HStack(alignment: .top, spacing: 5) {
            Text(label).foregroundStyle(.green.opacity(0.8))
            Text(value).lineLimit(1)
        }
    }

    private func elapsed(at date: Date) -> String {
        let seconds = engine.isGenerating
            ? date.timeIntervalSince(engine.generationStartedAt ?? date)
            : engine.lastGenerationSeconds ?? 0
        return generationDurationText(seconds)
    }

    private var profileName: String {
        let profiles = ["Low", "Medium", "High", "Ultra"]
        guard profiles.indices.contains(engine.selectedProfileIndex) else { return "Medium" }
        return profiles[engine.selectedProfileIndex]
    }
}

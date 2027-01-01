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
    @State private var selectedTab: StudioTab = .text

    var body: some View {
        if #available(iOS 26.0, *) {
            // Native Apple Liquid Glass floating bottom TabView (iOS 26 SDK)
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
            .preferredColorScheme(.dark)
        } else {
            // Custom floating glass capsule bar fallback for iOS 17–18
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
            .preferredColorScheme(.dark)
        }
    }
}

import SwiftUI

struct DefaultStableDiffusionSetupCard: View {
    @EnvironmentObject private var engine: A15EngineStore
    @AppStorage("acceptedStableDiffusion15License") private var acceptedLicense = false
    @State private var archiveSize: Int64?
    @State private var isConfirmationPresented = false

    private let licenseURL = URL(string: "https://huggingface.co/runwayml/stable-diffusion-v1-5")!

    var body: some View {
        if !engine.hasStableDiffusionModel {
            VStack(alignment: .leading, spacing: 10) {
                Label("No model import needed", systemImage: "sparkles")
                    .font(.headline)
                Text("Download Apple's precompiled Stable Diffusion 1.5 model once to generate images and video offline. The download size is checked before it starts; allow extra free storage for installation.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Link("Review the Stable Diffusion 1.5 license", destination: licenseURL)
                    .font(.caption.weight(.medium))
                Toggle("I have reviewed and accept the model terms", isOn: $acceptedLicense)
                    .font(.caption)
                    .tint(.purple)
                Button {
                    Task {
                        if let size = await engine.checkDefaultModelDownloadSize() {
                            archiveSize = size
                            isConfirmationPresented = true
                        }
                    }
                } label: {
                    Label(
                        engine.isCheckingDefaultModelSize ? "Checking Download Size..." : "Set Up Image & Video",
                        systemImage: "arrow.down.circle"
                    )
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                }
                .liquidGlass(in: Capsule(), tint: .purple, interactive: true)
                .disabled(!acceptedLicense || engine.isCheckingDefaultModelSize || engine.isDownloadingDefaultModel)

                if engine.isDownloadingDefaultModel {
                    ProgressView()
                    Text(engine.defaultModelStatus)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                } else if !engine.defaultModelStatus.isEmpty {
                    Text(engine.defaultModelStatus)
                        .font(.caption2)
                        .foregroundStyle(engine.defaultModelStatus.contains("failed") ? Color.red : Color.secondary)
                }
            }
            .padding(16)
            .liquidGlass(in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .alert("Download the Stable Diffusion model?", isPresented: $isConfirmationPresented) {
                Button("Download \(formattedSize)") {
                    guard let archiveSize else { return }
                    Task { await engine.downloadDefaultModel(expectedArchiveSize: archiveSize) }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("The model archive is \(formattedSize). Download and installation also need additional free storage. The model runs locally through Apple's Core ML runtime; it is not included in the IPA.")
            }
        }
    }

    private var formattedSize: String {
        guard let archiveSize else { return "model" }
        return ByteCountFormatter.string(fromByteCount: archiveSize, countStyle: .file)
    }
}

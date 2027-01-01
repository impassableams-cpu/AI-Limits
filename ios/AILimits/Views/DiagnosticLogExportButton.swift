import SwiftUI

struct DiagnosticLogExportButton: View {
    var body: some View {
        ShareLink(
            item: DiagnosticLogger.shared.logFileURL,
            preview: SharePreview("AI Limits diagnostic log")
        ) {
            Label("Export Log", systemImage: "square.and.arrow.up")
        }
    }
}

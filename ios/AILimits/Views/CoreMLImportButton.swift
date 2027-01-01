import SwiftUI
import UniformTypeIdentifiers

struct CoreMLImportButton: View {
    @EnvironmentObject private var engine: A15EngineStore
    @State private var isImporterPresented = false

    var body: some View {
        Button {
            isImporterPresented = true
        } label: {
            Label("Optional Model", systemImage: "plus")
        }
        .fileImporter(
            isPresented: $isImporterPresented,
            allowedContentTypes: [.folder, .data, .item],
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                if let url = urls.first {
                    engine.importCoreMLModel(at: url)
                }
            case .failure(let error):
                if (error as? CocoaError)?.code != .userCancelled {
                    engine.lastStatus = "Optional model picker failed: \(error.localizedDescription)"
                    DiagnosticLogger.shared.recordError(context: "Optional model picker", error: error)
                }
            }
        }
    }
}

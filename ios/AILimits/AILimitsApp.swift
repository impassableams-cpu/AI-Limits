import SwiftUI

@main
struct AILimitsApp: App {
    @StateObject private var engine = A15EngineStore()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(engine)
                .onOpenURL { url in
                    engine.importCoreMLModel(at: url)
                }
        }
    }
}

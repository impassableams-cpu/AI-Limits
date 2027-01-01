import Foundation

final class DiagnosticLogger: Sendable {
    static let shared = DiagnosticLogger()

    let logFileURL: URL

    private let queue = DispatchQueue(label: "com.hotfix.ailimits.diagnostic-log")
    private let maximumFileSize = 1_048_576

    private init() {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let directory = documents.appendingPathComponent("Logs", isDirectory: true)
        logFileURL = directory.appendingPathComponent("AI-Limits.log")

        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            if !FileManager.default.fileExists(atPath: logFileURL.path) {
                try Data().write(to: logFileURL, options: .atomic)
            }
        } catch {
            NSLog("AI Limits could not initialize its diagnostic log: %@", error.localizedDescription)
        }
    }

    func recordAppLaunch() {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "unknown"
        append("INFO [App] Launched version \(version)")
    }

    func recordError(context: String, error: Error) {
        let nsError = error as NSError
        recordError(
            context: context,
            message: "domain=\(nsError.domain) code=\(nsError.code) \(nsError.localizedDescription)"
        )
    }

    func recordError(context: String, message: String) {
        append("ERROR [\(context)] \(message)")
    }

    private func append(_ message: String) {
        let sanitizedMessage = String(message.prefix(2_000))
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\n", with: " ")

        queue.sync {
            do {
                let timestamp = ISO8601DateFormatter().string(from: Date())
                var data = Data()
                if FileManager.default.fileExists(atPath: logFileURL.path) {
                    data = try Data(contentsOf: logFileURL)
                }
                data.append(contentsOf: "\(timestamp) \(sanitizedMessage)\n".utf8)

                if data.count > maximumFileSize {
                    let tail = Data(data.suffix(maximumFileSize))
                    let firstCompleteLine = tail.firstIndex(of: 0x0A).map { tail.index(after: $0) } ?? tail.startIndex
                    data = Data(tail[firstCompleteLine..<tail.endIndex])
                }

                try data.write(to: logFileURL, options: .atomic)
            } catch {
                NSLog("AI Limits could not append to its diagnostic log: %@", error.localizedDescription)
            }
        }
    }
}

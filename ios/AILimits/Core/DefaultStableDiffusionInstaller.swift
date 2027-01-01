import Foundation
import ZIPFoundation

enum DefaultStableDiffusionInstaller {
    private static let archiveURL = URL(
        string: "https://huggingface.co/apple/coreml-stable-diffusion-v1-5-palettized/resolve/main/coreml-stable-diffusion-v1-5-palettized_split_einsum_v2_compiled.zip"
    )!
    private static let maximumExpandedSize: UInt64 = 4_096 * 1_024 * 1_024
    private static let requiredFreeSpace: Int64 = 256 * 1_024 * 1_024
    static let installedFolderName = "StableDiffusion-v1-5-Palettized"

    static func archiveSize() async throws -> Int64 {
        var request = URLRequest(url: archiveURL)
        request.httpMethod = "HEAD"
        let (_, response) = try await URLSession.shared.data(for: request)
        guard let response = response as? HTTPURLResponse else {
            throw InstallerError.invalidResponse
        }
        guard response.statusCode == 200 else {
            throw InstallerError.httpStatus(response.statusCode)
        }
        guard response.expectedContentLength > 0,
              UInt64(response.expectedContentLength) <= maximumExpandedSize else {
            throw InstallerError.unknownArchiveSize
        }
        return response.expectedContentLength
    }

    static func install(expectedArchiveSize: Int64, in modelsDirectory: URL) async throws -> URL {
        guard expectedArchiveSize > 0,
              UInt64(expectedArchiveSize) <= maximumExpandedSize else {
            throw InstallerError.archiveTooLarge
        }
        let fileManager = FileManager.default
        let destination = modelsDirectory.appendingPathComponent(installedFolderName, isDirectory: true)
        if isResourceFolder(destination) {
            return destination
        }

        try ensureFreeSpace(at: modelsDirectory, for: expectedArchiveSize + requiredFreeSpace)
        let workDirectory = modelsDirectory.appendingPathComponent(
            ".stable-diffusion-install-\(UUID().uuidString)",
            isDirectory: true
        )
        try fileManager.createDirectory(at: workDirectory, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: workDirectory) }

        let (downloadURL, response) = try await URLSession.shared.download(from: archiveURL)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw InstallerError.invalidResponse
        }
        guard httpResponse.statusCode == 200 else {
            throw InstallerError.httpStatus(httpResponse.statusCode)
        }

        let archivePath = workDirectory.appendingPathComponent("model.zip")
        try fileManager.moveItem(at: downloadURL, to: archivePath)
        let archiveFileSize = try fileManager.attributesOfItem(atPath: archivePath.path)[.size] as? NSNumber
        guard archiveFileSize?.int64Value == expectedArchiveSize else {
            throw InstallerError.archiveSizeMismatch
        }

        let archive = try Archive(url: archivePath, accessMode: .read)
        let extractionDirectory = workDirectory.appendingPathComponent("extracted", isDirectory: true)
        try fileManager.createDirectory(at: extractionDirectory, withIntermediateDirectories: true)

        var expandedSize: UInt64 = 0
        var entryCount = 0
        for entry in archive {
            entryCount += 1
            guard entryCount <= 20_000,
                  entry.uncompressedSize <= maximumExpandedSize - expandedSize else {
                throw InstallerError.archiveTooLarge
            }
            expandedSize += entry.uncompressedSize
            _ = try safeTarget(for: entry.path, in: extractionDirectory)
            if entry.type == .symlink {
                throw InstallerError.unsupportedArchiveEntry
            }
        }

        guard expandedSize <= UInt64(Int64.max) else {
            throw InstallerError.archiveTooLarge
        }
        try ensureFreeSpace(at: modelsDirectory, for: Int64(expandedSize) + requiredFreeSpace)
        for entry in archive {
            let target = try safeTarget(for: entry.path, in: extractionDirectory)
            switch entry.type {
            case .directory:
                try fileManager.createDirectory(at: target, withIntermediateDirectories: true)
            case .file:
                try archive.extract(entry, to: target)
            case .symlink:
                throw InstallerError.unsupportedArchiveEntry
            }
        }

        guard let resources = findResourceFolder(in: extractionDirectory) else {
            throw InstallerError.missingModelResources
        }

        if fileManager.fileExists(atPath: destination.path) {
            try fileManager.removeItem(at: destination)
        }
        try fileManager.moveItem(at: resources, to: destination)
        return destination
    }

    static func isResourceFolder(_ url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory),
              isDirectory.boolValue else { return false }
        let fileManager = FileManager.default
        let hasTextEncoder = fileManager.fileExists(
            atPath: url.appendingPathComponent("TextEncoder.mlmodelc").path
        )
        let hasUnet = fileManager.fileExists(atPath: url.appendingPathComponent("Unet.mlmodelc").path)
            || fileManager.fileExists(atPath: url.appendingPathComponent("UnetChunk1.mlmodelc").path)
        let hasDecoder = fileManager.fileExists(
            atPath: url.appendingPathComponent("VAEDecoder.mlmodelc").path
        )
        let hasTokenizer = fileManager.fileExists(atPath: url.appendingPathComponent("vocab.json").path)
            && fileManager.fileExists(atPath: url.appendingPathComponent("merges.txt").path)
        return hasTextEncoder && hasUnet && hasDecoder && hasTokenizer
    }

    private static func safeTarget(for entryPath: String, in root: URL) throws -> URL {
        let components = entryPath.split(separator: "/", omittingEmptySubsequences: true)
        guard !entryPath.hasPrefix("/"),
              !entryPath.contains("\\"),
              !components.isEmpty,
              !components.contains(".."),
              !components.contains(".") else {
            throw InstallerError.invalidArchivePath
        }
        let target = root.appendingPathComponent(entryPath).standardizedFileURL
        guard target.path.hasPrefix(root.standardizedFileURL.path + "/") else {
            throw InstallerError.invalidArchivePath
        }
        return target
    }

    private static func findResourceFolder(in root: URL) -> URL? {
        guard let enumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return nil
        }
        for case let url as URL in enumerator where url.lastPathComponent == "TextEncoder.mlmodelc" {
            let candidate = url.deletingLastPathComponent()
            if isResourceFolder(candidate) {
                return candidate
            }
        }
        return nil
    }

    private static func ensureFreeSpace(at url: URL, for requiredBytes: Int64) throws {
        let fileSystem = try FileManager.default.attributesOfFileSystem(forPath: url.path)
        guard let freeBytes = (fileSystem[.systemFreeSize] as? NSNumber)?.int64Value,
              freeBytes >= requiredBytes else {
            throw InstallerError.insufficientDiskSpace
        }
    }

    private enum InstallerError: LocalizedError {
        case invalidResponse
        case httpStatus(Int)
        case unknownArchiveSize
        case archiveSizeMismatch
        case archiveTooLarge
        case unsupportedArchiveEntry
        case invalidArchivePath
        case insufficientDiskSpace
        case missingModelResources

        var errorDescription: String? {
            switch self {
            case .invalidResponse:
                return "The model host returned an invalid response."
            case .httpStatus(let code) where code == 401 || code == 403:
                return "The model download was denied. Review and accept the model terms on Hugging Face, then try again."
            case .httpStatus(let code):
                return "The model download failed with HTTP status \(code)."
            case .unknownArchiveSize:
                return "The model host did not provide a download size, so the download was not started."
            case .archiveSizeMismatch:
                return "The downloaded model archive size did not match the advertised size."
            case .archiveTooLarge:
                return "The model archive exceeds the app's safe extraction limit."
            case .unsupportedArchiveEntry:
                return "The model archive contains an unsupported symbolic link."
            case .invalidArchivePath:
                return "The model archive contains an unsafe file path."
            case .insufficientDiskSpace:
                return "There is not enough free storage to download and install the model."
            case .missingModelResources:
                return "The downloaded archive did not contain a complete Stable Diffusion model."
            }
        }
    }
}

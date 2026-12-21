import CoreTransferable
import Foundation
import UniformTypeIdentifiers

nonisolated struct Script: Identifiable, Sendable {
    let url: URL
    let imported: Date
    let title: String

    var id: String { url.lastPathComponent }
    var format: String { url.pathExtension.uppercased() }

    init(url: URL, imported: Date, title: String? = nil) {
        self.url = url
        self.imported = imported
        self.title = title ?? url.deletingPathExtension().lastPathComponent
    }

    static let formats: [UTType] = [.pdf, .plainText, .rtf]
}

// Serialize imports so that two files with the same name never overwrite each other.
actor ScriptStore {
    private let directory: URL
    private let files = FileManager.default

    init(directory: URL = URL.applicationSupportDirectory.appending(path: "Scripts")) {
        self.directory = directory
    }

    func list() throws -> [Script] {
        try files.createDirectory(at: directory, withIntermediateDirectories: true)
        // Discard artwork cached by earlier builds when the library next opens.
        let obsolete = directory.appending(path: ".covers", directoryHint: .isDirectory)
        if files.fileExists(atPath: obsolete.path) { try? files.removeItem(at: obsolete) }
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .contentModificationDateKey]
        let urls = try files.contentsOfDirectory(at: directory, includingPropertiesForKeys: Array(keys))
        return try urls.compactMap { url -> Script? in
            let values = try url.resourceValues(forKeys: keys)
            guard values.isRegularFile == true else { return nil }
            let title = try? String(contentsOf: titleURL(url.lastPathComponent), encoding: .utf8)
            return Script(url: url, imported: values.contentModificationDate ?? .distantPast, title: title)
        }
        .sorted { $0.imported > $1.imported }
    }

    func importFile(_ file: ScriptImport) throws -> Script {
        let source = file.url
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }

        let values = try source.resourceValues(forKeys: [.isRegularFileKey, .contentTypeKey])
        guard values.isRegularFile == true, let type = values.contentType,
              Script.formats.contains(where: { type.conforms(to: $0) }) else {
            throw CocoaError(.fileReadUnknown)
        }

        try files.createDirectory(at: directory, withIntermediateDirectories: true)
        var destination = directory.appending(component: source.lastPathComponent)
        var suffix = 2
        while files.fileExists(atPath: destination.path) {
            let title = source.deletingPathExtension().lastPathComponent
            destination = directory.appending(component: "\(title) \(suffix).\(source.pathExtension)")
            suffix += 1
        }

        // Stage the copy before making it visible to the library.
        let staging = file.isStaged ? source : files.temporaryDirectory.appending(component: UUID().uuidString)
        defer { if !file.isStaged { try? files.removeItem(at: staging) } }
        if !file.isStaged { try files.copyItem(at: source, to: staging) }
        let imported = Date()
        try files.setAttributes([.modificationDate: imported], ofItemAtPath: staging.path)
        try files.moveItem(at: staging, to: destination)
        return Script(url: destination, imported: imported)
    }

    private func titleURL(_ id: String) -> URL {
        directory.appending(path: ".titles", directoryHint: .isDirectory).appending(component: id)
    }

    // The original filename is also the key for pins, voices and progress.
    func rename(_ script: Script, to proposed: String) throws -> Script {
        let title = proposed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { throw CocoaError(.fileWriteInvalidFileName) }
        guard files.fileExists(atPath: script.url.path) else { throw CocoaError(.fileNoSuchFile) }
        let path = titleURL(script.id)
        try files.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
        try title.write(to: path, atomically: true, encoding: .utf8)
        return Script(url: script.url, imported: script.imported, title: title)
    }

    func remove(_ script: Script) throws {
        let title = titleURL(script.id)
        if files.fileExists(atPath: title.path) { try files.removeItem(at: title) }
        let voices = directory.appending(path: ".voices", directoryHint: .isDirectory)
            .appending(component: script.id, directoryHint: .isDirectory)
        if files.fileExists(atPath: voices.path) { try files.removeItem(at: voices) }
        let progress = directory.appending(path: ".rehearsals", directoryHint: .isDirectory)
            .appending(component: script.id, directoryHint: .isDirectory)
        if files.fileExists(atPath: progress.path) { try files.removeItem(at: progress) }
        let breakdown = breakdownURL(script)
        if files.fileExists(atPath: breakdown.path) { try files.removeItem(at: breakdown) }
        try files.removeItem(at: directory.appending(component: script.id))
    }

    private func breakdownURL(_ script: Script) -> URL {
        directory.appending(path: ".breakdowns", directoryHint: .isDirectory).appending(component: script.id)
    }

    func breakdown(for script: Script) throws -> ScriptBreakdown? {
        let url = breakdownURL(script)
        guard files.fileExists(atPath: url.path) else { return nil }
        return try JSONDecoder().decode(ScriptBreakdown.self, from: Data(contentsOf: url))
    }

    func save(_ breakdown: ScriptBreakdown, for script: Script) throws {
        guard files.fileExists(atPath: script.url.path) else { throw CocoaError(.fileNoSuchFile) }
        let url = breakdownURL(script)
        try files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(breakdown).write(to: url, options: .atomic)
    }
}

nonisolated final class ScriptImport: Transferable {
    let url: URL
    private let temporaryFolder: URL?
    var isStaged: Bool { temporaryFolder != nil }

    init(selected url: URL) {
        self.url = url
        temporaryFolder = nil
    }

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .pdf) { try ScriptImport(dropped: $0) }
        FileRepresentation(importedContentType: .plainText) { try ScriptImport(dropped: $0) }
        FileRepresentation(importedContentType: .rtf) { try ScriptImport(dropped: $0) }
    }

    // The provider's dropped file is valid only inside the transfer callback.
    private init(dropped file: ReceivedTransferredFile) throws {
        let folder = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
        temporaryFolder = folder
        url = folder.appending(component: file.file.lastPathComponent)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: file.file, to: url)
    }

    deinit {
        if let temporaryFolder { try? FileManager.default.removeItem(at: temporaryFolder) }
    }
}

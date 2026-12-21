import CryptoKit
import Foundation

// Keep the original scene/row coordinates. A direction belongs to the
// following cue and never becomes a turn for the microphone.
nonisolated struct RehearsalTrack: Sendable {
    struct Cue: Identifiable, Sendable {
        let id: Int
        let scene: Int
        let row: Int
        let number: Int
        let title: String
        let line: ScriptBreakdown.Line
        let direction: String
        let mine: Bool
        let audio: [URL]

        var shared: Bool { mine && line.speakers.count > 1 }
        var uncertain: Bool { line.needsReview == true }
        var identity: String {
            fingerprint(([title] + line.speakers + [line.text]).joined(separator: "\u{1f}"))
        }

        func hint(_ level: Int) -> String? {
            guard level > 0 else { return nil }
            let text = line.text
            let words = text.split(whereSeparator: \.isWhitespace)
            if level > 1 || text.count < 5 { return text }
            if words.count < 2 { return String(text.prefix(2)) + "…" }
            return words.prefix(words.count > 6 ? 3 : 1).joined(separator: " ") + "…"
        }
    }

    let role: String
    let language: String?
    let cues: [Cue]
    let starts: [Int]

    init(script: ScriptBreakdown, clips: [VoiceClip]) {
        let grouped = Dictionary(grouping: clips) { $0.scene }
            .mapValues { Dictionary(grouping: $0, by: \.line) }
        let name = script.role ?? ""
        var cues: [Cue] = []
        var starts: [Int] = []
        var actions: [String] = []
        for (sceneIndex, scene) in script.scenes.enumerated() {
            var number = 0
            for (index, line) in scene.lines.enumerated() {
                guard !line.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
                if line.speaker == nil && line.needsReview != true {
                    actions.append(line.text)
                    continue
                }
                // Don't silently skip a line that still needs attribution.
                if number == 0 { starts.append(cues.count) }
                number += 1
                let audio = grouped[sceneIndex]?[index]?.filter {
                    $0.speaker != name && line.speakers.contains($0.speaker)
                }.map(\.url) ?? []
                cues.append(Cue(id: cues.count, scene: sceneIndex, row: index, number: number,
                                title: scene.title, line: line, direction: actions.joined(separator: "\n"),
                                mine: line.speakers.contains(name), audio: audio))
                actions.removeAll()
            }
        }
        self.role = name
        self.language = script.languageCode
        self.cues = cues
        self.starts = starts
    }

    func resume(_ bookmark: RehearsalBookmark?) -> Int? {
        guard let bookmark, bookmark.index >= 0, !bookmark.finished, !cues.isEmpty else { return nil }
        if cues.indices.contains(bookmark.index), cues[bookmark.index].identity == bookmark.identity {
            return bookmark.index
        }
        // A correction may have inserted or removed a line since the last run.
        return cues.filter { $0.identity == bookmark.identity }.min {
            abs($0.id - bookmark.index) < abs($1.id - bookmark.index)
        }?.id
    }
}

private nonisolated func fingerprint(_ text: String) -> String {
    SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
}

nonisolated struct RehearsalBookmark: Codable, Equatable, Sendable {
    let index: Int
    let identity: String
    let hidden: Bool
    let automatic: Bool
    let finished: Bool
}

nonisolated struct PracticeRecord: Codable, Sendable {
    let count: Int
    let lastPracticed: Date
}

nonisolated struct PracticeHistory: Sendable {
    struct Entry: Identifiable, Sendable {
        let script: Script
        let record: PracticeRecord
        var id: String { script.id }
    }

    var entries: [Entry] = []
    var incomplete = false
}

// A small per-role sidecar, separate from the full script. Never persist the
// microphone transcript. Serial writes prevent old positions winning a race.
actor RehearsalJournal {
    static let shared = RehearsalJournal()

    private func directory(_ file: Script) -> URL {
        file.url.deletingLastPathComponent().appending(path: ".rehearsals", directoryHint: .isDirectory)
            .appending(component: file.id, directoryHint: .isDirectory)
    }

    private func url(_ file: Script, role: String) -> URL {
        directory(file).appending(component: fingerprint(role) + ".json")
    }

    // One total across all roles. Keeping it beside bookmarks ties its lifetime
    // to the imported script, even when the display title changes.
    private func record(for file: Script) throws -> PracticeRecord? {
        let path = directory(file).appending(component: "practice.json")
        do {
            return try JSONDecoder().decode(PracticeRecord.self, from: Data(contentsOf: path))
        } catch CocoaError.fileReadNoSuchFile {
            return nil
        }
    }

    func history(for scripts: [Script]) -> PracticeHistory {
        var history = PracticeHistory()
        for script in scripts {
            do {
                if let record = try record(for: script) {
                    history.entries.append(.init(script: script, record: record))
                }
            } catch {
                history.incomplete = true
            }
        }
        history.entries.sort { $0.record.lastPracticed > $1.record.lastPracticed }
        return history
    }

    func load(_ file: Script, role: String) -> RehearsalBookmark? {
        guard let data = try? Data(contentsOf: url(file, role: role)) else { return nil }
        return try? JSONDecoder().decode(RehearsalBookmark.self, from: data)
    }

    func save(_ mark: RehearsalBookmark, file: Script, role: String, practice: Date? = nil) throws {
        guard FileManager.default.fileExists(atPath: file.url.path) else { return }
        let path = url(file, role: role)
        try FileManager.default.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(mark).write(to: path, options: .atomic)
        if let practice {
            let previous = try record(for: file)
            let record = PracticeRecord(count: (previous?.count ?? 0) + 1, lastPracticed: practice)
            try JSONEncoder().encode(record).write(to: directory(file).appending(component: "practice.json"), options: .atomic)
        }
    }
}

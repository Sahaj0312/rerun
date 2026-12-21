import AVFAudio
import AudioToolbox
import CryptoKit
import Foundation

nonisolated struct VoiceClip: Sendable {
    let scene: Int
    let line: Int
    let speaker: String
    let url: URL
}

nonisolated enum VoiceIssue: LocalizedError {
    case role, scene, access, quota, busy, failed, invalid, running, oversized

    var errorDescription: String? {
        switch self {
        case .role: "Choose your role before preparing voices."
        case .scene: "We couldn’t find that scene."
        case .access: "A valid Rerun access code is required to prepare voices."
        case .quota: "The voice service is out of credits. Your completed lines are saved."
        case .busy: "The voice service is busy. Wait a minute and try again."
        case .failed: "The voice service is unavailable. Try again to resume."
        case .invalid: "A voice response couldn’t be read. Try again to resume."
        case .running: "Voices are already being prepared."
        case .oversized: "A speaker or passage is too long. Check the script before preparing voices."
        }
    }
}

actor VoiceGeneration {
    typealias Progress = @MainActor @Sendable (String) -> Void
    private let session: URLSession
    private let access: String?
    private let endpoint = URL(string: "https://rerun-analysis.sahaj0091.workers.dev/v1")!
    private var active = false
    private var pauseRequested = false

    // Explicit pause lets a paid request finish and reach disk before stopping.
    func pause() { pauseRequested = true }

    private func checkRunning() throws {
        try Task.checkCancellation()
        if pauseRequested { throw CancellationError() }
    }
    private var requests: [Budget: [ContinuousClock.Instant]] = [:]

    init(session: URLSession = URLSession(configuration: .ephemeral), access: String? = nil) {
        self.session = session
        self.access = access ?? Bundle.main.url(forResource: "AnalysisAccess", withExtension: "plist")
            .flatMap { try? Data(contentsOf: $0) }
            .flatMap { try? PropertyListDecoder().decode([String: String].self, from: $0) }?["Access"]
    }

    nonisolated static func directory(for script: Script) -> URL {
        script.url.deletingLastPathComponent().appending(path: ".voices", directoryHint: .isDirectory)
            .appending(component: script.id, directoryHint: .isDirectory)
    }

    nonisolated static func partners(for line: ScriptBreakdown.Line, role: String) -> [String] {
        guard line.needsReview != true, !line.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return []
        }
        var seen: Set<String> = [role]
        return line.speakers.filter {
            !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && seen.insert($0).inserted
        }
    }

    // A cache lookup must work offline, even on a device without a beta token.
    func cached(_ script: Script, breakdown: ScriptBreakdown, preferences: VoicePreferences,
                scene: Int?) throws -> [VoiceClip]? {
        let plan = try VoicePlan(breakdown, preferences: preferences, scene: scene)
        if plan.batches.isEmpty { return [] }
        let cache = try VoiceCache(script, plan: plan, create: false)
        var clips: [VoiceClip] = []
        for batch in plan.batches {
            try Task.checkCancellation()
            guard let tags = cache.tags(for: batch) else { return nil }
            for part in batch.parts {
                guard let voice = cache.cast[part.speaker] else { return nil }
                let request = try batch.speech(part, voice: voice, tags: tags)
                guard let url = cache.audio(for: request) else { return nil }
                clips.append(part.clip(url))
            }
        }
        return clips
    }

    func generate(_ script: Script, breakdown: ScriptBreakdown, preferences: VoicePreferences,
                  progress: Progress) async throws -> [VoiceClip] {
        guard !active else { throw VoiceIssue.running }
        active = true
        defer { active = false; pauseRequested = false }
        try checkRunning()
        let plan = try VoicePlan(breakdown, preferences: preferences, scene: nil)
        if plan.batches.isEmpty { return [] }
        var cache = try VoiceCache(script, plan: plan, create: true)
        let names = plan.characters.map(\.name)
        let missing = plan.characters.filter { cache.cast[$0.name] == nil }
        var questions: [CastingQuestion] = []
        let context = try Self.castingContext(for: missing, in: breakdown)
        for offset in stride(from: 0, to: missing.count, by: 20) {
            try checkRunning()
            await progress("Casting the other characters…")
            let group = missing.dropFirst(offset).prefix(20).map { character in
                var role = character
                role.context = context[role.name] ?? []
                role.answer = preferences.answers?[role.name]
                return role
            }
            let body = Casting(language: plan.language, characters: group, used: names.compactMap { cache.cast[$0] })
            let data = try await send("cast", body: encode(body), progress: progress)
            let result = try JSONDecoder().decode(Assignments.self, from: data)
            let pending = result.questions ?? []
            let returned = result.cast.map(\.name) + pending.map(\.name)
            guard returned.count == group.count, Set(returned) == Set(group.map(\.name)),
                  pending.allSatisfy({ preferences.answers?[$0.name] == nil }),
                  result.cast.allSatisfy({ !$0.voiceId.isEmpty && $0.voiceId.count <= 100 }) else {
                throw VoiceIssue.invalid
            }
            questions += pending
            for entry in result.cast { cache.cast[entry.name] = entry.voiceId }
            try cache.saveCast()
        }
        if !questions.isEmpty { throw CastingQuestions(items: questions) }

        var clips: [VoiceClip] = []
        let total = plan.batches.reduce(0) { $0 + $1.parts.count }
        for batch in plan.batches {
            try checkRunning()
            let tags: [String]
            if let saved = cache.tags(for: batch) {
                tags = saved
            } else {
                await progress("Reading the scene for delivery…")
                // Reuse legacy tags when available, but let Luna direct new passages.
                let automatic = Direction(language: batch.direction.language, style: "auto",
                                          scene: batch.direction.scene, rows: batch.direction.rows)
                let data = try await send("direct", body: encode(automatic), progress: progress)
                guard let valid = batch.tags(from: data) else { throw VoiceIssue.invalid }
                tags = valid
                try cache.saveTags(data, for: batch)
            }
            for part in batch.parts {
                try checkRunning()
                guard let voice = cache.cast[part.speaker] else { throw VoiceIssue.invalid }
                let request = try batch.speech(part, voice: voice, tags: tags)
                await progress("Preparing voices · \(clips.count + 1) of \(total)")
                let url: URL
                if let saved = cache.audio(for: request) {
                    url = saved
                } else {
                    // One paid synthesis in flight. Persist it before starting another.
                    let data = try await send("speech", body: request, progress: progress)
                    url = try cache.saveAudio(data, for: request)
                }
                clips.append(part.clip(url))
            }
        }
        try Task.checkCancellation()
        return clips
    }

    // A character's own lines rarely identify them. Prefer stage directions
    // mentioning them and lines where someone else describes or addresses them.
    private static func castingContext(for missing: [Casting.Character], in script: ScriptBreakdown) throws
        -> [String: [String]] {
        guard !missing.isEmpty else { return [:] }
        var mentions: [String: [String]] = [:]
        var nearby: [String: [String]] = [:]
        let names = Set(missing.map(\.name))
        // Index roles by the first word to avoid scanning the play once per role.
        func tokens(_ value: String) -> [String] {
            value.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
        }
        let index = Dictionary(grouping: names) { tokens($0).first ?? "" }
        for scene in script.scenes {
            var lastAction: String?
            for line in scene.lines where line.needsReview != true {
                try Task.checkCancellation()
                if let lastAction {
                    for name in line.speakers where names.contains(name) && nearby[name, default: []].count < 2 {
                        nearby[name, default: []].append(lastAction)
                    }
                }
                let prefix = line.speakers.isEmpty ? "" : line.speakers.joined(separator: " & ") + ": "
                let excerpt = (prefix + line.text).limited(to: 300)
                lastAction = line.speaker == nil ? excerpt : nil
                for word in Set(tokens(excerpt)) {
                    guard let candidates = index[word] else { continue }
                    for name in candidates where !line.speakers.contains(name) {
                        guard mentions[name, default: []].count < 3,
                              excerpt.localizedCaseInsensitiveContains(name) else { continue }
                        mentions[name, default: []].append(excerpt)
                    }
                }
            }
        }
        for name in names {
            var seen = Set<String>()
            let all = (mentions[name] ?? []) + (nearby[name] ?? [])
            mentions[name] = Array(all.filter { seen.insert($0).inserted && !$0.isEmpty }.prefix(3))
        }
        return mentions
    }

    private enum Budget { case direction, synthesis }

    private func send(_ path: String, body: Data, progress: Progress,
                      retry: Bool = true) async throws -> Data {
        guard let access, !access.isEmpty else { throw VoiceIssue.access }
        let budget: Budget = path == "speech" ? .synthesis : .direction
        let limit = budget == .synthesis ? 85 : 28
        requests[budget, default: []].removeAll { $0.duration(to: .now) >= .seconds(60) }
        if let times = requests[budget], times.count >= limit, let oldest = times.first {
            await progress("Waiting for the voice service…")
            try await Task.sleep(until: oldest.advanced(by: .seconds(61)), clock: .continuous)
        }
        try checkRunning()
        requests[budget, default: []].append(.now)
        var request = URLRequest(url: endpoint.appending(path: path), timeoutInterval: 100)
        request.httpMethod = "POST"
        request.setValue("Bearer " + access, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        let (data, response) = try await session.data(for: request)
        guard let status = (response as? HTTPURLResponse)?.statusCode else { throw VoiceIssue.failed }
        // A failed planning request can be repeated once. Never automatically
        // repeat synthesis, which may already have consumed speech credits.
        if retry, path == "cast" || path == "direct", status == 422 || (500...599).contains(status) {
            await progress("Retrying voice preparation…")
            try await Task.sleep(for: .seconds(1))
            return try await send(path, body: body, progress: progress, retry: false)
        }
        switch status {
        case 200:
            if path == "speech" && (response.mimeType != "audio/mpeg" || data.count > 8_000_000) {
                throw VoiceIssue.invalid
            }
            return data
        case 401, 403: throw VoiceIssue.access
        case 402: throw VoiceIssue.quota
        case 413: throw VoiceIssue.oversized
        case 429: throw VoiceIssue.busy
        default: throw VoiceIssue.failed
        }
    }
}

private nonisolated struct Casting: Encodable {
    struct Character: Encodable {
        let name: String
        let samples: [String]
        var context: [String] = []
        var answer: CastingAnswer?
    }
    let language: String
    let accent = "auto"
    let style = "auto"
    let clarify = true
    let characters: [Character]
    let used: [String]
}

private nonisolated struct Assignments: Decodable {
    struct Entry: Decodable { let name, voiceId: String }
    let cast: [Entry]
    let questions: [CastingQuestion]?
}

private nonisolated struct Direction: Encodable {
    struct Row: Encodable {
        let speaker, text: String
        let perform: Bool
    }
    let language, style, scene: String
    let rows: [Row]
}

private nonisolated struct Batch {
    struct Part {
        let scene, line, row: Int
        let speaker: String
        func clip(_ url: URL) -> VoiceClip {
            VoiceClip(scene: scene, line: line, speaker: speaker, url: url)
        }
    }
    private struct Delivery: Decodable { let tags: [String] }
    private struct Speech: Encodable { let voiceId, language, tag, text: String }

    let direction: Direction
    let parts: [Part]
    let body: Data

    func tags(from data: Data) -> [String]? {
        guard let delivery = try? JSONDecoder().decode(Delivery.self, from: data),
              delivery.tags.count == direction.rows.count,
              delivery.tags.allSatisfy({ $0.utf16.count <= 64 }) else { return nil }
        return delivery.tags
    }

    func speech(_ part: Part, voice: String, tags: [String]) throws -> Data {
        try encode(Speech(voiceId: voice, language: direction.language, tag: tags[part.row],
                          text: direction.rows[part.row].text))
    }
}

private nonisolated struct VoicePlan {
    let language: String
    let castKey: String
    var characters: [Casting.Character] = []
    var batches: [Batch] = []

    init(_ script: ScriptBreakdown, preferences: VoicePreferences, scene selected: Int?) throws {
        guard let role = script.role, !role.isEmpty, script.cast.contains(where: { $0.name == role }) else {
            throw VoiceIssue.role
        }
        if let selected, !script.scenes.indices.contains(selected) { throw VoiceIssue.scene }
        let code = script.languageCode?.lowercased().split(whereSeparator: { $0 == "-" || $0 == "_" }).first ?? ""
        language = code.wholeMatch(of: #/[a-z]{2}/#) == nil ? "auto" : String(code)
        castKey = digest(try encode([language, preferences.accent, preferences.style]))

        // Use a single cast across the play, independent of which scene is prepared first.
        var samples: [String: [String]] = [:]
        var order: [String] = []
        for (index, scene) in script.scenes.enumerated() {
            var rows: [Direction.Row] = []
            var parts: [Batch.Part] = []
            var length = 0
            func flush() throws {
                guard !parts.isEmpty else { return }
                let direction = Direction(language: language, style: preferences.style,
                                          scene: scene.title.limited(to: 1000), rows: rows)
                batches.append(Batch(direction: direction, parts: parts, body: try encode(direction)))
            }
            for (lineIndex, line) in scene.lines.enumerated() {
                try Task.checkCancellation()
                let partners = VoiceGeneration.partners(for: line, role: role)
                for name in partners {
                    guard name.utf16.count <= 160 else { throw VoiceIssue.oversized }
                    if samples[name] == nil { order.append(name) }
                    if samples[name, default: []].count < 4 {
                        samples[name, default: []].append(line.text.limited(to: 300))
                    }
                }
                guard selected == nil || selected == index else { continue }
                let speaker = line.speakers.joined(separator: " & ").limited(to: 160)
                for fragment in try line.text.fragments() {
                    if rows.count >= 60 || length + fragment.utf16.count > 20_000 {
                        try flush()
                        // Carry the last cue across batches as context only.
                        let previous = rows.last!
                        rows = [.init(speaker: previous.speaker, text: previous.text, perform: false)]
                        length = previous.text.utf16.count
                        parts = []
                    }
                    for partner in partners {
                        parts.append(.init(scene: index, line: lineIndex, row: rows.count, speaker: partner))
                    }
                    rows.append(.init(speaker: speaker, text: fragment, perform: !partners.isEmpty))
                    length += fragment.utf16.count
                }
            }
            try flush()
        }
        characters = order.map { .init(name: $0, samples: samples[$0, default: []]) }
    }
}

private extension String {
    nonisolated func limited(to units: Int) -> String {
        var budget = units
        return String(prefix { budget -= $0.utf16.count; return budget >= 0 })
    }

    // Respect the Worker’s UTF-16 limit without cutting an emoji or combining mark.
    nonisolated func fragments() throws -> [String] {
        var fragments: [String] = []
        var remaining = self[...]
        while !remaining.isEmpty {
            var units = 0
            let prefix = remaining.prefix { units += $0.utf16.count; return units <= 2000 }
            guard !prefix.isEmpty else { throw VoiceIssue.oversized }
            var end = prefix.endIndex
            if end != endIndex, let gap = prefix.lastIndex(where: \.isWhitespace), gap > prefix.startIndex {
                end = gap
            }
            let part = remaining[..<end].trimmingCharacters(in: .whitespacesAndNewlines)
            if !part.isEmpty { fragments.append(part) }
            remaining = remaining[end...].drop(while: \.isWhitespace)
        }
        return fragments
    }
}

private nonisolated func encode(_ value: some Encodable) throws -> Data {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    return try encoder.encode(value)
}

private nonisolated func digest(_ data: Data) -> String {
    let alphabet = Array("0123456789abcdef".utf8)
    let bytes = SHA256.hash(data: data).flatMap { [alphabet[Int($0 >> 4)], alphabet[Int($0 & 15)]] }
    return String(decoding: bytes, as: UTF8.self)
}

private nonisolated struct VoiceCache {
    let directory: URL
    let castURL: URL
    var cast: [String: String] = [:]
    private var audioFiles: [String: URL] = [:]

    init(_ script: Script, plan: VoicePlan, create: Bool) throws {
        let files = FileManager.default
        var folder = VoiceGeneration.directory(for: script).appending(path: "v1", directoryHint: .isDirectory)
        directory = folder
        castURL = folder.appending(component: "cast-" + plan.castKey + ".json")
        if !files.fileExists(atPath: folder.path) {
            guard create else { return }
            guard files.fileExists(atPath: script.url.path) else { throw CocoaError(.fileNoSuchFile) }
            try files.createDirectory(at: folder, withIntermediateDirectories: true)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try folder.setResourceValues(values)
        }
        if let data = try? Data(contentsOf: castURL),
           let saved = try? JSONDecoder().decode([String: String].self, from: data) {
            cast = saved
        }
        for url in try files.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            where url.pathExtension == "mp3" {
            let components = url.lastPathComponent.split(separator: ".")
            if components.count == 3 { audioFiles[String(components[0])] = folder.appending(component: url.lastPathComponent) }
        }
    }

    func saveCast() throws {
        try encode(cast).write(to: castURL, options: .atomic)
    }

    private func tagURL(_ batch: Batch) -> URL {
        directory.appending(component: "tags-" + digest(batch.body) + ".json")
    }

    func tags(for batch: Batch) -> [String]? {
        guard let data = try? Data(contentsOf: tagURL(batch)) else { return nil }
        return batch.tags(from: data)
    }

    func saveTags(_ data: Data, for batch: Batch) throws {
        try data.write(to: tagURL(batch), options: .atomic)
    }

    // Pair the exact synthesis request with the digest of a successfully decoded
    // response. Identical deliveries can share a file across scenes and retries.
    func audio(for request: Data) -> URL? {
        guard let url = audioFiles[digest(request)], let data = try? Data(contentsOf: url),
              url.deletingPathExtension().pathExtension == digest(data) else { return nil }
        return url
    }

    mutating func saveAudio(_ data: Data, for request: Data) throws -> URL {
        let key = digest(request)
        let temporary = directory.appending(component: UUID().uuidString + ".mp3")
        try data.write(to: temporary)
        defer { try? FileManager.default.removeItem(at: temporary) }
        do {
            let file = try AVAudioFile(forReading: temporary)
            guard file.fileFormat.streamDescription.pointee.mFormatID == kAudioFormatMPEGLayer3,
                  let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 4096) else {
                throw VoiceIssue.invalid
            }
            try file.read(into: buffer)
            guard buffer.frameLength > 0 else { throw VoiceIssue.invalid }
        } catch { throw VoiceIssue.invalid }

        let url = directory.appending(component: key + "." + digest(data) + ".mp3")
        if let broken = audioFiles[key] { try? FileManager.default.removeItem(at: broken) }
        try FileManager.default.moveItem(at: temporary, to: url)
        audioFiles[key] = url
        return url
    }
}

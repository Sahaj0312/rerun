import Foundation

nonisolated struct ScriptBreakdown: Codable, Sendable {
    struct Line: Codable, Equatable {
        var speaker: String?
        var text: String
        var partners: [String]?
        var needsReview: Bool?

        var speakers: [String] {
            guard let speaker else { return [] }
            return [speaker] + (partners ?? [])
        }

        mutating func assign(_ names: [String]) {
            speaker = names.first
            partners = names.count > 1 ? Array(names.dropFirst()) : nil
            needsReview = nil
        }
    }

    struct Scene: Codable, Equatable {
        var title: String
        var lines: [Line] = []

        var reviewCount: Int { lines.count { $0.needsReview == true } }

        func count(for role: String) -> Int {
            lines.count { $0.speakers.contains(role) }
        }
    }

    var scenes: [Scene]
    var scannedPages: [Int] = []
    var role: String?
    var languageCode: String?
    var pdfReview: PDFReview?
    var voicePreferences: VoicePreferences?

    var cast: [(name: String, count: Int)] {
        var order: [String] = []
        var counts: [String: Int] = [:]
        for scene in scenes {
            for line in scene.lines {
                for speaker in line.speakers {
                    if counts[speaker] == nil { order.append(speaker) }
                    counts[speaker, default: 0] += 1
                }
            }
        }
        return order.map { ($0, counts[$0, default: 0]) }
    }

    mutating func rename(_ name: String, to newName: String) {
        for scene in scenes.indices {
            for line in scenes[scene].lines.indices {
                let old = scenes[scene].lines[line].speakers
                guard old.contains(name) else { continue }
                var seen: Set<String> = []
                let updated = old.map { $0 == name ? newName : $0 }.filter { seen.insert($0).inserted }
                let review = scenes[scene].lines[line].needsReview
                scenes[scene].lines[line].assign(updated)
                scenes[scene].lines[line].needsReview = review
            }
        }
        if role == name { role = newName }
        if let answer = voicePreferences?.answers?.removeValue(forKey: name),
           voicePreferences?.answers?[newName] == nil {
            voicePreferences?.answers?[newName] = answer
        }
    }
}

nonisolated struct ScriptMarker: Codable, Sendable {
    let at: Int
    let label: String
}

// Keep the source rows until the entire document is classified. A chunk boundary
// may fall halfway through a speech, including between a cue and its dialogue.
nonisolated struct ScriptAssembler {
    private var scenes: [ScriptBreakdown.Scene] = []
    private var scene = ScriptBreakdown.Scene(title: "Scene 1")
    private var act = ""
    private var rows: [String] = []
    private var speakers: [String] = []
    private var review: Bool?
    private var lastSpeaker: String?

    // Preserve paragraph boundaries even if the model merges or skips cues.
    // A speaker inferred without a printed name must be checked by the actor.
    mutating func append(_ blocks: ArraySlice<ScriptLayout.Block>, known: Set<String>,
                         markers: [ScriptMarker]) throws {
        if !markers.isEmpty { try Self.validate(markers, count: blocks.count) }
        var suggested = previous
        var marker = 0
        for (index, block) in blocks.enumerated() {
            flush()
            if marker < markers.count, markers[marker].at == index + 1 {
                suggested = markers[marker].label
                marker += 1
            }
            let printed = block.label
            let inferred = suggested.uppercased()
            let inferredDialogue = known.contains(inferred) || inferred == "PREVIOUS"
            let action = block.isAction
            let resume = !action && (block.resumesSpeech || inferredDialogue)
            // A title-case role seen only once needs both a source cue and model support.
            let confirmed = printed == nil && ScriptLayout.cue(block.text) == inferred && !action
            let label = printed ?? (confirmed ? inferred : nil) ?? (resume ? lastSpeaker : nil) ?? "@direction"
            let names = ScriptLayout.partners(label, known: known)
            previous = label
            speakers = names
            let uncertain = printed == nil && (lastSpeaker != nil || confirmed) && (!action || inferredDialogue)
            review = uncertain ? true : nil
            if label == "@scene" || label == "@act" { lastSpeaker = nil }
            if !label.hasPrefix("@") {
                lastSpeaker = label
                for name in names where !cast.contains(name) { cast.append(name) }
            }
            rows = [block.text]
            // Only strip a prefix when there is a printed cue, never on a continuation.
            flush(stripCue: printed != nil || confirmed)
        }
    }

    private static func validate(_ markers: [ScriptMarker], count: Int) throws {
        guard markers.first?.at == 1 else { throw ImportIssue.unreadable }
        var prior = 0
        for marker in markers {
            guard marker.at > prior, marker.at <= count, !marker.label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !marker.label.hasPrefix("@") || ["@scene", "@act", "@direction", "@note"].contains(marker.label)
            else { throw ImportIssue.unreadable }
            prior = marker.at
        }
    }
    private(set) var previous = ""
    private(set) var cast: [String] = []

    mutating func append(_ lines: [String], markers: [ScriptMarker]) throws {
        try Self.validate(markers, count: lines.count)
        var byRow = Dictionary(uniqueKeysWithValues: markers.map { ($0.at, $0.label) })
        for (index, row) in lines.enumerated() {
            if let heading = ScriptLanguage.heading(row) {
                byRow[index + 1] = heading
                continue
            }
            guard let cue = ScriptLayout.cue(row) else { continue }
            if ScriptLayout.colonCue(row) == cue
                || (row.hasPrefix(cue + ".") && (cast.contains(cue) || byRow[index + 1] == nil)) {
                byRow[index + 1] = cue
            }
        }
        let resolved = byRow.keys.sorted().map { ScriptMarker(at: $0, label: byRow[$0]!) }
        for (index, marker) in resolved.enumerated() {
            let start = marker.at - 1
            let end = index + 1 < resolved.count ? resolved[index + 1].at - 1 : lines.count
            let label = marker.label.trimmingCharacters(in: .whitespacesAndNewlines)
            guard start >= 0, start < end, end <= lines.count, !label.isEmpty else {
                throw ImportIssue.unreadable
            }
            var name = label.hasPrefix("@") ? label : label.uppercased()
            let hasCue = Self.withoutCue(lines[start], speaker: name) != lines[start]
            var uncertain = false
            if !name.hasPrefix("@") && !hasCue {
                if name == "PREVIOUS" || !cast.contains(name) {
                    name = lastSpeaker ?? "@direction"
                    uncertain = true
                } else if name != previous { uncertain = true }
                if index == 0, name == previous, !name.hasPrefix("@") {
                    rows.append(contentsOf: lines[start..<end])
                    if uncertain { review = true }
                    continue
                }
            }
            flush()
            review = uncertain ? true : nil
            previous = name
            speakers = ScriptLayout.partners(name, known: Set(cast))
            rows = Array(lines[start..<end])
            if name == "@act" || name == "@scene" { lastSpeaker = nil }
            if !name.hasPrefix("@") {
                lastSpeaker = name
                for member in speakers where !cast.contains(member) { cast.append(member) }
            }
        }
    }

    mutating func finish(scannedPages: [Int]) throws -> ScriptBreakdown {
        flush()
        if !scene.lines.isEmpty { scenes.append(scene) }
        var result = ScriptBreakdown(scenes: scenes, scannedPages: scannedPages)
        result.languageCode = result.spokenLanguage()
        guard !result.cast.isEmpty else { throw ImportIssue.noCast }
        return result
    }

    private mutating func flush(stripCue: Bool = true) {
        guard let first = rows.first else { return }
        defer { rows = [] }
        switch previous {
        case "@act", "@scene":
            // A setting between an act and its first scene belongs with that scene.
            let carrySetting = previous == "@scene" && scene.title == act &&
                !scene.lines.contains(where: { $0.speaker != nil })
            if !carrySetting && !scene.lines.isEmpty { scenes.append(scene) }
            if previous == "@act" { act = first }
            let prefix = previous == "@scene" && !act.isEmpty ? act + " · " : ""
            scene = .init(title: prefix + first, lines: carrySetting ? scene.lines : [])
            if rows.count > 1 { scene.lines.append(.init(speaker: nil, text: rows.dropFirst().joined(separator: " "))) }
        case "@note":
            // Keep title pages, cast lists and page numbers in the original preview.
            break
        case "@direction":
            scene.lines.append(.init(speaker: nil, text: rows.joined(separator: " "), needsReview: review))
        default:
            if stripCue { rows[0] = Self.withoutCue(first, speaker: previous) }
            let text = rows.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: "_[", with: "[").replacingOccurrences(of: "]_", with: "]")
                .replacingOccurrences(of: "~(", with: "(").replacingOccurrences(of: ")~", with: ")")
            // A bracketed action may interrupt and then resume the same character's line.
            var cursor = text.startIndex
            for match in text.matches(of: #/\[[^\]]+\]|\([^()]+\)|［[^］]+］|【[^】]+】|（[^（）]+）/#) {
                addSpeech(String(text[cursor..<match.range.lowerBound]))
                scene.lines.append(.init(speaker: nil, text: String(match.output)))
                cursor = match.range.upperBound
            }
            addSpeech(String(text[cursor...]))
        }
    }

    private mutating func addSpeech(_ text: String) {
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty, ![".", "_", "_.", ","].contains(words) else { return }
        let unbalanced = words.contains("[") || words.contains("]")
        scene.lines.append(.init(speaker: speakers.first, text: words,
                                 partners: speakers.count > 1 ? Array(speakers.dropFirst()) : nil,
                                 needsReview: unbalanced ? true : review))
    }

    private static func withoutCue(_ row: String, speaker: String) -> String {
        guard let prefix = row.range(of: speaker, options: [.anchored, .caseInsensitive]) else { return row }
        let rest = row[prefix.upperBound...].trimmingCharacters(in: .whitespaces)
        if rest.isEmpty { return "" }
        if rest.hasPrefix("[") || rest.hasPrefix("［") || rest.hasPrefix("【") { return String(rest) }
        if let separator = rest.prefixMatch(of: #/^(?:[:：.\-–—]\s*)/#) {
            return String(rest[separator.range.upperBound...])
        }
        if let cue = rest.prefixMatch(of: #/^(\([^()]+\))\s*[:：.\-–—]?\s*/#) {
            return cue.1 + " " + rest[cue.range.upperBound...]
        }
        return row
    }
}

import Foundation

// Only trust paragraph boundaries when the document consistently separates
// speeches. A wrapped row starting with somebody's name is not a new cue.
nonisolated struct ScriptLayout {
    struct Block {
        let text: String
        let label: String?
        var resumesSpeech = false
        var isAction: Bool {
            label == nil && text.firstMatch(of: #/^[A-Z][A-Z .’'-]+ (?:enters|leaves|goes|comes|sits|stands|nods|drinks|exits|takes|walks|turns|moves|plays|looks|opens|closes|puts|gives)\b/#) != nil
        }
    }
    let blocks: [Block]
    let cast: Set<String>

    // Scripts without uppercase letters use the same explicit cue punctuation.
    // Require a name-like prefix so timestamps and prose cannot become a role.
    static func colonCue(_ text: String) -> String? {
        guard let separator = text.prefix(80).firstIndex(where: { $0 == ":" || $0 == "：" }) else { return nil }
        let raw = text[..<separator].trimmingCharacters(in: .whitespaces)
        let words = raw.split(separator: " ")
        guard let first = raw.first, first.isLetter, !first.isLowercase,
              raw.utf8.count <= 80, words.count <= 7,
              words.allSatisfy({ word in
                  word == "&" || connectors.contains(String(word).uppercased()) ||
                  (word.first?.isLetter == true && word.first?.isLowercase == false &&
                   word.allSatisfy { $0.isLetter || $0 == "’" || $0 == "'" || $0 == "-" })
              }) else { return nil }
        return raw.uppercased()
    }

    private static let connectors = ["AND", "&", "ET", "Y", "И", "و", "और", "ו", "と", "和", "、"]
    private static let metadata: Set<String> = [
        "MR", "MRS", "MME", "DR", "MS", "ST", "TIME", "DATE", "PLACE", "LOCATION",
        "SETTING", "CAST", "SCENE", "ACT", "NOTE", "CUT TO", "FADE IN", "ACTE", "SCÈNE",
        "ACTO", "ESCENA", "ДЕЙСТВИЕ", "СЦЕНА", "المشهد", "الفصل", "تاريخ", "الوقت",
        "人物", "时间", "時間", "地点", "場所", "場所設定", "दृश्य", "अंक", "מערכה", "סצנה"
    ]

    // Retain titles such as "Mme. Lee" as part of a single printed cue.
    static func cue(_ text: String) -> String? {
        if let name = colonCue(text) { return metadata.contains(name) ? nil : name }
        guard let match = text.prefixMatch(of: #/^((?:(?:[Mm][Rr][Ss]?|[Dd][Rr]|[Mm][Mm][Ee]|[Mm][Ss]|[Ss][Tt])\. )?\p{Lu}[\p{L}’'\-]*(?: (?:and |& )?\p{Lu}[\p{L}’'\-]*){0,6})(?:[.:：](?=\s|$)|(?= \[))/#),
              match.1.utf8.count <= 80 else { return nil }
        let name = match.1.uppercased()
        return metadata.contains(name) ? nil : name
    }

    static func paragraphs(_ text: String) -> [String] {
        var result: [String] = [], lines: [String] = []
        func flush() {
            if !lines.isEmpty { result.append(lines.joined(separator: "\n")); lines.removeAll() }
        }
        for row in text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            let trimmed = row.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { flush() }
            else { lines.append(String(row)) }
        }
        flush()
        return result
    }

    init?(_ source: String) {
        let paragraphs = Self.paragraphs(source).map { paragraph in
            // Some printed act headings have a separate underline.
            if let newline = paragraph.firstIndex(where: \.isNewline),
               paragraph[paragraph.index(after: newline)...].allSatisfy({ $0 == "-" || $0 == "=" }) {
                return String(paragraph[..<newline])
            }
            return paragraph
        }
        guard (8...43_200).contains(paragraphs.count) else { return nil }
        // A table of contents can itself contain prologue and scene headings.
        let firstAct = paragraphs.firstIndex { ScriptLanguage.heading($0.trimmingCharacters(in: .whitespaces)) == "@act" }
        var start = paragraphs[..<(firstAct ?? 0)].lastIndex {
            $0 == "THE PROLOGUE" || $0 == "PROLOGUE"
        } ?? firstAct ?? 0
        if paragraphs[..<start].contains(where: { !$0.hasPrefix("ACT ") && $0.firstMatch(of: #/^[A-Z][A-Z ’'-]+[.:](?:\n| {2})/#) != nil }) {
            start = 0
        }
        let end = paragraphs[start...].firstIndex {
            $0.hasPrefix("***") && $0.prefix(65).uppercased().contains("END OF THE PROJECT GUTENBERG")
        } ?? paragraphs.count
        let body = paragraphs[start..<end]
        if let separate = Self.separateCues(body) {
            self = separate
            return
        }
        let indentedDirections = body.filter { $0.hasPrefix(" [") || $0.hasPrefix(" Enter ") }.count
        let verse = indentedDirections >= 5 && body.filter { $0.firstMatch(of: #/^[A-Z][A-Z ’'-]+\.\n/#) != nil }.count > body.count / 2
        var counts: [String: Int] = [:]
        var prepared: [Block] = []
        var ambiguous = 0
        for raw in body {
            let row = raw.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            guard row.utf8.count <= 10000, prepared.count < 21_600 else { return nil }
            if let label = ScriptLanguage.heading(row) {
                prepared.append(Block(text: row, label: label))
                continue
            }
            let entrance = row.hasPrefix("Enter ") || row.hasPrefix("Enter,") || row.hasPrefix("Re-enter ")
            let cue = entrance || row.hasPrefix("ACT DROP") ? nil : Self.cue(row)
            if let cue { counts[cue, default: 0] += 1 }
            // Several distinct printed cues in one paragraph require row-level analysis.
            if raw.split(whereSeparator: \.isNewline).dropFirst().contains(where: {
                ($0.contains(":") || $0.contains("：")) && Self.colonCue(String($0)) != nil
            }) { return nil }
            let bracket = ["[", "_[", "［", "【", "（"].contains(where: row.hasPrefix)
            let resumes = bracket && row.firstMatch(of: #/[\]］】）]_?\.? *[^\[\s_［【（]/#) != nil
            let divider = ["ACT DROP", "ACT DROP.", "TABLEAU", "CURTAIN"].contains(row)
                || row.allSatisfy({ $0 == "*" || $0 == " " })
            let direction = bracket || divider || entrance || (verse && raw.first?.isWhitespace == true)
            let label = cue ?? (direction && !resumes ? "@direction" : nil)
            if label == nil { ambiguous += 1 }
            prepared.append(Block(text: row, label: label, resumesSpeech: resumes || (verse && label == nil)))
        }
        guard counts.values.filter({ $0 >= 2 }).count >= 2,
              counts.values.reduce(0,+) * 2 >= prepared.count,
              ambiguous * 3 <= prepared.count else { return nil }
        let recurring = Set(counts.filter { $0.value >= 2 }.keys)
        var roles = recurring
        var result: [Block] = []
        // In editions where actions are consistently enclosed in square brackets,
        // an unlabelled paragraph after such an action often continues the speech.
        let bracketed = prepared.filter { $0.text.hasPrefix("[") || $0.text.hasPrefix("_[") }.count
        let bracketStyle = bracketed >= 8 && bracketed > ambiguous * 2
        var quotedVerse = false
        for var block in prepared {
            // Songs and quoted passages often get their own indented paragraph.
            // Keep the attribution tentative until the user confirms it.
            let quoted = (block.text.hasPrefix("\"") && block.text.hasSuffix("\""))
                || (block.text.hasPrefix("“") && block.text.hasSuffix("”"))
            if block.label == nil && !block.isAction && (quoted || quotedVerse) {
                block.resumesSpeech = true
            }
            quotedVerse = quoted && block.label == nil
            guard let name = block.label, !name.hasPrefix("@") else {
                if bracketStyle && block.label == nil && result.last?.label == "@direction" {
                    block.resumesSpeech = true
                }
                result.append(block)
                continue
            }
            let partners = Self.partners(name, known: recurring)
            if partners.count > 1 || recurring.contains(name) || block.text.hasPrefix(name + ".")
                || Self.colonCue(block.text) == name {
                result.append(block)
                roles.formUnion(partners)
            } else {
                result.append(Block(text: block.text, label: nil))
            }
        }
        self.blocks = result
        self.cast = roles
    }

    static func partners(_ name: String, known: Set<String>) -> [String] {
        for connector in connectors where name.contains(connector) {
            let separator = ["と", "和", "、"].contains(connector) ? connector : " " + connector + " "
            let parts = name.components(separatedBy: separator).map { $0.trimmingCharacters(in: .whitespaces) }
            if parts.count > 1 && parts.allSatisfy(known.contains) { return parts }
        }
        return [name]
    }

    private init(blocks: [Block], cast: Set<String>) {
        self.blocks = blocks
        self.cast = cast
    }

    // Some editions put each cue in its own paragraph, e.g. "- Élise -"
    // or "DOÑA ANA". Require repeated evidence before grouping the dialogue.
    private static func separateCues(_ body: ArraySlice<String>) -> Self? {
        let rows = body.map { $0.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
        // Do not infer uncased names from isolated words. Require the same
        // standalone paragraph to recur, or let Luna handle the layout.
        let uncased = rows.filter { $0.utf8.count <= 60 && $0.uppercased() == $0.lowercased() &&
            $0.split(separator: " ").count <= 3 && $0.allSatisfy { $0.isLetter || $0 == " " } }
        let recurringNames = Set(Dictionary(grouping: uncased, by: { $0 }).filter { $0.value.count >= 2 }.keys)
        let dashes = CharacterSet(charactersIn: "-–— ")
        let candidates: [String?] = rows.map { text in
            guard text.utf8.count <= 80, !text.hasPrefix("FIN "),
                  !metadata.contains(text.uppercased()), ScriptLanguage.heading(text) == nil else { return nil }
            let name = text.trimmingCharacters(in: dashes)
            let framed = text != name && "-–—".contains(text.first ?? " ") && "-–—".contains(text.last ?? " ")
            guard !name.isEmpty, name.first?.isLetter == true, name.last?.isLetter == true,
                  name.split(separator: " ").count <= 6,
                  name.allSatisfy({ $0.isLetter || " .’-'ª".contains($0) }),
                  framed || recurringNames.contains(name) || (name == name.uppercased() && name != name.lowercased()) else { return nil }
            return name.uppercased()
        }
        let names = candidates.compactMap { $0 }
        guard names.count >= 4, names.count * 4 >= rows.count else { return nil }
        let counts = Dictionary(grouping: names, by: { $0 }).mapValues(\.count)
        let repeated = Set(counts.filter { $0.value >= 2 }.keys)
        guard repeated.count >= 2, repeated.reduce(0, { $0 + counts[$1,default:0] }) * 2 > names.count else { return nil }

        var blocks: [Block] = []
        var cast = Set<String>()
        var current: String?
        var speech: [String] = []
        func flush() {
            guard let name = current, !speech.isEmpty else { return }
            blocks.append(Block(text: name + ": " + speech.joined(separator: " "), label: name))
            speech.removeAll(keepingCapacity: true)
        }
        for (i, row) in rows.enumerated() {
            if let heading = ScriptLanguage.heading(row) {
                flush()
                current = nil
                blocks.append(Block(text: row, label: heading))
            } else if row.hasPrefix("FIN DEL ACTO ") || row.hasPrefix("FIN DE LA ") ||
                        row.allSatisfy({ "-—*= ".contains($0) }) {
                flush()
                current = nil
            } else if row.hasPrefix("Notes [") && current == nil {
                break
            } else {
                let joined = row.uppercased()
                let partners = Self.partners(joined, known: repeated)
                let shared = partners.count > 1 && current != nil
                if let name = shared ? joined : candidates[i] {
                    if current != nil && speech.isEmpty { return nil }
                    flush()
                    current = name
                    cast.formUnion(shared ? partners : [name])
                } else if current == nil {
                    blocks.append(Block(text: row, label: "@direction"))
                } else {
                    speech.append(row)
                }
            }
        }
        flush()
        guard blocks.count <= 21_600, blocks.allSatisfy({ $0.text.utf8.count <= 10000 }) else { return nil }
        return Self(blocks: blocks, cast: cast)
    }
}

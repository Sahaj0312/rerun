import Foundation

nonisolated struct PDFReview: Codable, Sendable {
    enum Kind: String, Codable {
        case text, speaker, direction, scene, missing, duplicate, order, unclear
    }
    struct Finding: Codable, Identifiable {
        var id = UUID()
        let page: Int
        let kind: Kind
        let suggestion: String
        let scene: Int
        var line: Int
        var pageWide = false
        let partial: Bool
    }
    let pageCount: Int
    var findings: [Finding]
}

// Row numbers only refer to a single request. Keep the actual scene/line
// positions locally, including when a speech spans several physical pages.
nonisolated struct PDFDraft: Sendable {
    struct Row: Encodable {
        let speakers: [String]
        let text: String
        let scene: String?
        let partial: Bool
    }
    struct Position {
        let scene: Int
        let line: Int
    }
    struct Reply: Decodable {
        struct Issue: Decodable {
            let row: Int
            let kind: PDFReview.Kind
            let suggestion: String
        }
        let issues: [Issue]
    }
    var rows: [Row] = []
    var positions: [Position] = []
    var preceding = Position(scene: 0, line: -1)
    var uncertain: [PDFReview.Finding] = []

    func findings(_ reply: Reply, page: Int) throws -> [PDFReview.Finding] {
        guard reply.issues.count <= 100 else { throw ImportIssue.unreadable }
        var result = uncertain
        for issue in reply.issues.sorted(by: { $0.row < $1.row }) {
            let suggestion = issue.suggestion.trimmingCharacters(in: .whitespacesAndNewlines)
            guard (0...rows.count).contains(issue.row), !suggestion.isEmpty, suggestion.count <= 2000 else {
                throw ImportIssue.unreadable
            }
            let row = issue.row == 0 ? nil : rows[issue.row - 1]
            if issue.kind == .text && row?.text == suggestion { continue }
            if issue.kind == .speaker && row?.speakers == [suggestion] { continue }
            let pos = issue.row == 0 ? preceding : positions[issue.row - 1]
            result.append(.init(page: page, kind: issue.kind, suggestion: suggestion,
                                scene: pos.scene, line: pos.line, pageWide: row == nil, partial: row?.partial ?? true))
        }
        return result
    }

    static func make(pages: [String], scenes: [ScriptBreakdown.Scene]) throws -> [Self] {
        // Match in source order, ignoring layout whitespace and emphasis marks.
        // Retain page boundaries even for blank pages and omitted front matter.
        func compact(_ text: String) -> Data {
            Data(text.filter { !$0.isWhitespace && $0 != "_" && $0 != "~" }.utf8)
        }
        var stream = Data()
        var ends: [Int] = []
        for page in pages {
            stream.append(compact(page))
            ends.append(stream.count)
        }
        guard !pages.isEmpty else { throw ImportIssue.empty }
        var drafts = Array(repeating: Self(), count: pages.count)
        var cursor = 0
        var page = 0
        for (s, scene) in scenes.enumerated() {
            for (l, line) in scene.lines.enumerated() {
                try Task.checkCancellation()
                let needle = compact(line.text)
                let found = needle.isEmpty ? nil : stream.range(of: needle, in: cursor..<stream.count)
                let start = found?.lowerBound ?? cursor
                while page + 1 < pages.count && start >= ends[page] { page += 1 }
                if found == nil {
                    drafts[page].uncertain.append(.init(page: page + 1, kind: .unclear,
                        suggestion: "Check this line against the surrounding pages. Its exact position is uncertain.",
                        scene: s, line: l, partial: true))
                }
                let partial = (found?.upperBound ?? start) > ends[page]
                var remaining = line.text[...]
                cursor = start
                repeat {
                    let end = min(found?.upperBound ?? cursor, ends[page])
                    var fragment = String(remaining)
                    if let found, end < found.upperBound {
                        var bytes = end - cursor
                        let prefix = remaining.prefix { character in
                            if bytes <= 0 { return false }
                            if !character.isWhitespace && character != "_" && character != "~" {
                                bytes -= character.utf8.count
                            }
                            return true
                        }
                        fragment = String(prefix)
                        remaining = remaining[prefix.endIndex...]
                    }
                    fragment = fragment.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !fragment.isEmpty {
                        let title = drafts[page].positions.last?.scene == s ? nil : String(scene.title.prefix(250))
                        drafts[page].rows.append(.init(speakers: line.speakers, text: fragment, scene: title, partial: partial))
                        drafts[page].positions.append(.init(scene: s, line: l))
                    }
                    cursor = end
                    guard let found, end < found.upperBound else { break }
                    page += 1
                } while page < pages.count
            }
        }
        var last = Position(scene: 0, line: -1)
        for index in drafts.indices {
            drafts[index].preceding = last
            last = drafts[index].positions.last ?? last
        }
        return drafts
    }
}

nonisolated extension ScriptBreakdown {
    enum Resolution {
        case keep
        case edit(Line)
        case insert(Line)
        case remove
        case move(Int)
        case title(String)
    }

    mutating func resolve(_ finding: PDFReview.Finding, as change: Resolution) {
        guard var review = pdfReview, let item = review.findings.first(where: { $0.id == finding.id }),
              scenes.indices.contains(item.scene) else { return }
        let s = item.scene, l = item.line
        let hasLine = scenes[s].lines.indices.contains(l) && !item.pageWide
        review.findings.removeAll { $0.id == item.id }
        switch change {
        case .keep: break
        case .edit(let line):
            guard hasLine else { return }
            scenes[s].lines[l] = line
        case .title(let title):
            scenes[s].title = title
        case .insert(let line):
            guard (0...scenes[s].lines.count).contains(l + 1) else { return }
            scenes[s].lines.insert(line, at: l + 1)
            for i in review.findings.indices where review.findings[i].scene == s {
                if review.findings[i].line > l ||
                    (review.findings[i].line == l && review.findings[i].kind == .missing) {
                    review.findings[i].line += 1
                }
            }
        case .move(let offset):
            guard hasLine, [-1, 1].contains(offset), scenes[s].lines.indices.contains(l + offset) else { return }
            scenes[s].lines.swapAt(l, l + offset)
            for i in review.findings.indices where review.findings[i].scene == s {
                if review.findings[i].line == l { review.findings[i].line += offset }
                else if review.findings[i].line == l + offset { review.findings[i].line -= offset }
            }
        case .remove:
            guard hasLine, !item.partial else { return }
            scenes[s].lines.remove(at: l)
            for i in review.findings.indices where review.findings[i].scene == s {
                if review.findings[i].line == l { review.findings[i].pageWide = true }
                if review.findings[i].line >= l { review.findings[i].line -= 1 }
            }
        }
        pdfReview = review
        if let role, !cast.contains(where: { $0.name == role }) { self.role = nil }
    }
}

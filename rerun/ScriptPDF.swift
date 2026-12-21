import PDFKit

// PDFKit can move short wrapped rows to the end of a paragraph. For plain,
// single-column PDFs we can also read the original text drawing operations.
// Accept this order only when both readers report the same rows.
nonisolated struct ScriptPDF {
    private var lastBaseline: CGFloat?

    // Some font subsets provide a selectable yet damaged text layer. Keep
    // ordinary multilingual pages local. Only request an image transcription
    // when there are signs of missing or wrongly mapped glyphs.
    static func needsTranscription(_ text: String) -> Bool {
        guard text.contains(where: \.isLetter) else { return true }
        guard !text.utf8.allSatisfy({ $0 < 128 }) else { return false }
        let range = NSRange(text.startIndex..., in: text)
        return damagedGlyph.firstMatch(in: text, range: range) != nil
    }

    // Replacement/private glyphs, presentation forms mixed with stray Latin
    // characters, detached Indic vowel signs, and mixed alphabets within a word.
    private static let damagedGlyph = try! NSRegularExpression(
        pattern: #"[\uFFFD\p{Co}]|[\uFB50-\uFDFF\uFE70-\uFEFF].{0,16}[0-9A-Za-z'](?=\p{Arabic})|(?:^|\s)[\u093A-\u094D]|\p{Latin}\p{Cyrillic}|\p{Cyrillic}\p{Latin}"#
    )

    // Some RTL text layers mirror only the glyphs enclosing a stage action.
    static func restoreBrackets(_ text: String) -> String {
        guard text.contains("]") || text.contains(")") else { return text }
        return text.components(separatedBy: "\n").map { row in
            let trimmed = row.trimmingCharacters(in: .whitespaces)
            guard let first = trimmed.first, let last = trimmed.last,
                  (first == "]" && last == "[") || (first == ")" && last == "("),
                  ScriptLanguage.rightToLeft(trimmed) else { return row }
            return String(last) + trimmed.dropFirst().dropLast() + String(first)
        }.joined(separator: "\n")
    }

    mutating func text(on page: PDFPage) -> String {
        let original = page.string ?? ""
        guard !original.isEmpty, original.utf8.count <= 200_000, page.rotation == 0,
              let ref = page.pageRef,
              let table = CGPDFOperatorTableCreate() else {
            lastBaseline = nil
            return original
        }
        let stream = CGPDFContentStreamCreateWithPage(ref)
        defer {
            CGPDFContentStreamRelease(stream)
            CGPDFOperatorTableRelease(table)
        }
        let layout = Layout()
        CGPDFOperatorTableSetCallback(table, "Tm") { scanner, context in
            guard let context else { return }
            let layout = Unmanaged<Layout>.fromOpaque(context).takeUnretainedValue()
            var values = [CGFloat](repeating: 0, count: 6)
            for i in values.indices.reversed() {
                guard CGPDFScannerPopNumber(scanner, &values[i]), values[i].isFinite else {
                    layout.invalid = true
                    return
                }
            }
            guard values[1] == 0, values[2] == 0, values[0] > 0, values[3] != 0 else {
                layout.invalid = true
                return
            }
            layout.x = values[4]
            layout.y = values[3] < 0 ? values[5] : -values[5]
        }
        CGPDFOperatorTableSetCallback(table, "Tj") { scanner, context in
            guard let context else { return }
            let layout = Unmanaged<Layout>.fromOpaque(context).takeUnretainedValue()
            var string: CGPDFStringRef?
            if CGPDFScannerPopString(scanner, &string), let string {
                layout.append([string])
            } else { layout.invalid = true }
        }
        CGPDFOperatorTableSetCallback(table, "TJ") { scanner, context in
            guard let context else { return }
            let layout = Unmanaged<Layout>.fromOpaque(context).takeUnretainedValue()
            var array: CGPDFArrayRef?
            guard CGPDFScannerPopArray(scanner, &array), let array, CGPDFArrayGetCount(array) < 4096 else {
                layout.invalid = true
                return
            }
            var strings: [CGPDFStringRef] = []
            for i in 0..<CGPDFArrayGetCount(array) {
                var string: CGPDFStringRef?
                if CGPDFArrayGetString(array, i, &string), let string { strings.append(string) }
            }
            layout.append(strings)
        }
        let scanner = CGPDFScannerCreate(stream, table, Unmanaged.passUnretained(layout).toOpaque())
        defer { CGPDFScannerRelease(scanner) }
        guard CGPDFScannerScan(scanner), !layout.invalid, layout.rows.count >= 3,
              layout.rows.map(\.text).sorted() == original.split(whereSeparator: \.isNewline)
                .map({ Layout.normalize(String($0)) }).filter({ !$0.isEmpty }).sorted() else {
            lastBaseline = nil
            return original
        }
        let gaps = zip(layout.rows, layout.rows.dropFirst()).map { $1.y - $0.y }.sorted()
        let spacing = gaps[0]
        var output = ""
        for row in layout.rows {
            if let lastBaseline, row.y - lastBaseline > 1.5 * spacing { output += "\n" }
            output += row.text + "\n"
            lastBaseline = row.y
        }
        output.removeLast()
        return output
    }

    private nonisolated final class Layout {
        var rows: [(y: CGFloat, text: String)] = []
        var invalid = false
        var x: CGFloat?
        var y: CGFloat?
        var margin: CGFloat?

        static func normalize(_ row: String) -> String {
            row.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        }

        func append(_ strings: [CGPDFStringRef]) {
            guard !invalid, let x, let y, margin == nil || margin == x,
                  rows.count < 4096, rows.last.map({ $0.y < y }) ?? true else {
                invalid = true
                return
            }
            var bytes: [UInt8] = []
            for string in strings {
                let count = CGPDFStringGetLength(string)
                guard count <= 10000 - bytes.count, let data = CGPDFStringGetBytePtr(string) else {
                    invalid = true
                    return
                }
                bytes.append(contentsOf: UnsafeBufferPointer(start: data, count: count))
            }
            guard bytes.allSatisfy({ (32...126).contains($0) }) else { invalid = true; return }
            let text = Self.normalize(String(decoding: bytes, as: UTF8.self))
            if !text.isEmpty { rows.append((y, text)) }
            margin = x
            self.y = nil
        }
    }
}

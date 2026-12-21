import Foundation
import PDFKit
#if os(iOS)
import UIKit
#else
import AppKit
#endif

nonisolated enum ImportIssue: LocalizedError {
    case locked, unreadable, noCast, denied, busy, server, tooLarge, empty

    var errorDescription: String? {
        switch self {
        case .locked: "This PDF is locked. Import an unlocked copy."
        case .unreadable: "We couldn’t read part of this script. Check the original or try a clearer copy."
        case .noCast: "We couldn’t identify any speakers. Check that character names appear before their lines."
        case .denied: "Script analysis needs a valid Rerun development access file."
        case .busy: "Analysis is busy. Wait a minute and try again."
        case .server: "The analysis service is unavailable. Please try again later."
        case .tooLarge: "This file is too large to prepare in one go. Import it one act at a time."
        case .empty: "No readable text was found in this file."
        }
    }
}

actor ScriptAnalysis {
    typealias Progress = @MainActor @Sendable (String) -> Void
    private let session: URLSession
    private let access: String?
    private let endpoint = URL(string: "https://rerun-analysis.sahaj0091.workers.dev/v1")!
    // Keep completed work only for the current review, so a retry can resume.
    private var source: URL?
    private var modified: Date?
    private var verified: [Int: [PDFReview.Finding]] = [:]
    private enum Route: String {
        case parse, verify
        var budget: Int { self == .verify ? 85 : 28 }
    }
    private var requests: [Route: [ContinuousClock.Instant]] = [:]
    private var pages: [Int: String] = [:]
    private var labels: [Int: [ScriptMarker]] = [:]

    init(session: URLSession = URLSession(configuration: .ephemeral), access: String? = nil) {
        self.session = session
        self.access = access ?? Bundle.main.url(forResource: "AnalysisAccess", withExtension: "plist")
            .flatMap { try? Data(contentsOf: $0) }
            .flatMap { try? PropertyListDecoder().decode([String: String].self, from: $0) }?["Access"]
    }

    private struct Excerpt: Encodable {
        let lines: [String]
        let cast: [String]
        let previous: String
    }
    private struct Labels: Decodable { let markers: [ScriptMarker] }
    private struct Transcript: Decodable { let text: String }

    func analyze(_ script: Script, progress: Progress) async throws -> ScriptBreakdown {
        guard access != nil else { throw ImportIssue.denied }
        let stamp = try script.url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        if source != script.url || modified != stamp {
            verified.removeAll()
            modified = stamp
            pages.removeAll()
            labels.removeAll()
            source = script.url
        }
        await progress("Reading your script…")
        var scanned: [Int] = []
        var pageTexts: [String] = []
        var text = ""
        if script.format == "PDF" {
            guard let pdf = PDFDocument(url: script.url) else { throw ImportIssue.unreadable }
            guard !pdf.isLocked else { throw ImportIssue.locked }
            guard pdf.pageCount <= 500 else { throw ImportIssue.tooLarge }
            var reader = ScriptPDF()
            for index in 0..<pdf.pageCount {
                try Task.checkCancellation()
                guard let page = pdf.page(at: index) else { throw ImportIssue.unreadable }
                var content = reader.text(on: page)
                if ScriptPDF.needsTranscription(content) {
                    await progress("Reading image · page \(index + 1) of \(pdf.pageCount)")
                    if let saved = pages[index] {
                        content = saved
                    } else {
                        let image = try autoreleasepool { try Self.jpeg(page) }
                        let response: Transcript = try await send(["image": image.base64EncodedString()])
                        content = response.text
                        pages[index] = content
                    }
                    scanned.append(index + 1)
                } else {
                    content = ScriptPDF.restoreBrackets(content)
                }
                pageTexts.append(content)
                text += content + "\n"
                guard text.utf8.count <= 2_000_000 else { throw ImportIssue.tooLarge }
            }
        } else {
            guard (try script.url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0) < 16_000_000 else {
                throw ImportIssue.tooLarge
            }
            if script.format == "RTF" {
                text = try NSAttributedString(data: Data(contentsOf: script.url),
                    options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil).string
            } else {
                var encoding = String.Encoding.utf8
                text = try String(contentsOf: script.url, usedEncoding: &encoding)
            }
        }
        try Task.checkCancellation()
        guard text.utf8.count <= 2_000_000 else { throw ImportIssue.tooLarge }
        let layout = ScriptLayout(text)
        let chunks = try Self.excerpts(layout?.blocks.map(\.text).joined(separator: "\n") ?? text)
        var assembler = ScriptAssembler()
        var offset = 0
        for (index, lines) in chunks.enumerated() {
            try Task.checkCancellation()
            await progress("Finding scenes and speakers · \(index + 1) of \(chunks.count)")
            let blocks = layout?.blocks[offset..<(offset + lines.count)]
            let markers: [ScriptMarker]
            if let blocks, blocks.allSatisfy({ $0.label != nil || $0.resumesSpeech }) {
                // Source cues and continuations already determine this entire passage.
                markers = []
            } else if let saved = labels[index] {
                markers = saved
            } else {
                let excerpt = Excerpt(lines: lines, cast: Array(assembler.cast.prefix(48)), previous: assembler.previous)
                let response: Labels = try await send(excerpt)
                markers = response.markers
            }
            if let blocks, let layout {
                try assembler.append(blocks, known: layout.cast, markers: markers)
            } else {
                try assembler.append(lines, markers: markers)
            }
            labels[index] = markers
            offset += lines.count
        }
        var result = try assembler.finish(scannedPages: scanned)
        if !pageTexts.isEmpty {
            let drafts = try PDFDraft.make(pages: pageTexts, scenes: result.scenes)
            result.pdfReview = try await verify(script.url, drafts: drafts, scanned: Set(scanned), progress: progress)
        }
        try Task.checkCancellation()
        verified.removeAll()
        labels.removeAll()
        pages.removeAll()
        return result
    }

    private struct Proof: Encodable, Sendable {
        let rows: [PDFDraft.Row]
        var pdf: String?
        var image: String?
    }

    private func verify(_ url: URL, drafts: [PDFDraft], scanned: Set<Int>,
                        progress: Progress) async throws -> PDFReview {
        guard let pdf = PDFDocument(url: url), pdf.pageCount == drafts.count else { throw ImportIssue.unreadable }
        let pending = drafts.indices.filter { verified[$0] == nil }
        var done = drafts.count - pending.count
        await progress("Checking PDF · \(done) of \(drafts.count) pages")
        // Only encoded page data leaves this actor. Never share PDFKit objects
        // between concurrent requests or hold the entire PDF as base64.
        try await withThrowingTaskGroup(of: Void.self) { group in
            for (offset, index) in pending.enumerated() {
                if offset >= 3 {
                    try await group.next()
                    done += 1
                    await progress("Checking PDF · \(done) of \(drafts.count) pages")
                }
                try Task.checkCancellation()
                let draft = drafts[index]
                let payload = try autoreleasepool {
                    guard let page = pdf.page(at: index) else { throw ImportIssue.unreadable }
                    if !scanned.contains(index + 1), page.annotations.isEmpty, let copy = page.copy() as? PDFPage {
                        let single = PDFDocument()
                        single.insert(copy, at: 0)
                        if let data = single.dataRepresentation(), data.count <= 2_100_000 {
                            return Proof(rows: draft.rows, pdf: data.base64EncodedString())
                        }
                    }
                    return Proof(rows: draft.rows, image: try Self.jpeg(page).base64EncodedString())
                }
                group.addTask {
                    try await self.check(payload, draft: draft, index: index, url: url)
                }
            }
            while let _ = try await group.next() {
                done += 1
                await progress("Checking PDF · \(done) of \(drafts.count) pages")
            }
        }
        try Task.checkCancellation()
        var findings: [PDFReview.Finding] = []
        for index in drafts.indices {
            guard let checked = verified[index] else { throw ImportIssue.server }
            findings += checked
        }
        return PDFReview(pageCount: drafts.count, findings: findings)
    }

    private func check(_ proof: Proof, draft: PDFDraft, index: Int, url: URL) async throws {
        var payload = proof
        while true {
            let reply: PDFDraft.Reply
            do {
                reply = try await send(payload, route: .verify)
            } catch ImportIssue.unreadable where payload.pdf != nil {
                // Some PDF encodings cannot be accepted as standalone files.
                payload = try autoreleasepool {
                    guard let page = PDFDocument(url: url)?.page(at: index) else { throw ImportIssue.unreadable }
                    return Proof(rows: draft.rows, image: try Self.jpeg(page).base64EncodedString())
                }
                continue
            }
            try Task.checkCancellation()
            verified[index] = try draft.findings(reply, page: index + 1)
            return
        }
    }

    static func excerpts(_ text: String) throws -> [[String]] {
        guard text.utf8.count <= 2_000_000 else { throw ImportIssue.tooLarge }
        var chunks: [[String]] = []
        var lines: [String] = []
        var bytes = 0
        func flush() {
            if !lines.isEmpty { chunks.append(lines) }
            lines = []
            bytes = 0
        }
        for row in text.split(whereSeparator: \.isNewline) {
            var rest = row.trimmingCharacters(in: .whitespaces)[...]
            while !rest.isEmpty {
                var cut = rest.utf8.prefix(10000).endIndex
                if cut != rest.endIndex {
                    while String.Index(cut, within: rest) == nil { cut = rest.utf8.index(before: cut) }
                    if let space = rest[..<cut].lastIndex(where: \.isWhitespace) { cut = space }
                }
                guard cut > rest.startIndex else { throw ImportIssue.tooLarge }
                let line = String(rest[..<cut])
                if lines.count == 90 || bytes + line.utf8.count > 12000 { flush() }
                lines.append(line)
                bytes += line.utf8.count + 1
                rest = rest[cut...].drop(while: \.isWhitespace)
            }
        }
        flush()
        guard !chunks.isEmpty else { throw ImportIssue.empty }
        guard chunks.count <= 240 else { throw ImportIssue.tooLarge }
        return chunks
    }

    private static func jpeg(_ page: PDFPage) throws -> Data {
        let bounds = page.bounds(for: .cropBox)
        let side = max(bounds.width, bounds.height)
        guard side > 0 else { throw ImportIssue.unreadable }
        let size = CGSize(width: 1600 * bounds.width / side, height: 1600 * bounds.height / side)
        let image = page.thumbnail(of: size, for: .cropBox)
        #if os(iOS)
        let data = image.jpegData(compressionQuality: 0.8)
        #else
        let data = image.tiffRepresentation.flatMap { NSBitmapImageRep(data: $0) }?
            .representation(using: .jpeg, properties: [.compressionFactor: 0.8])
        #endif
        guard let data, data.count <= 2_100_000 else { throw ImportIssue.unreadable }
        return data
    }

    // Leave a little headroom in both one-minute Worker limits. Long scans
    // may hit the transcription limit before proofreading even starts.
    private func reserveRequest(_ route: Route) async throws {
        while true {
            try Task.checkCancellation()
            requests[route, default: []].removeAll { $0.duration(to: .now) >= .seconds(60) }
            if let times = requests[route], times.count >= route.budget, let oldest = times.first {
                try await Task.sleep(until: oldest.advanced(by: .seconds(61)), clock: .continuous)
                continue
            }
            requests[route, default: []].append(.now)
            return
        }
    }

    private func send<T: Decodable>(_ payload: some Encodable, route: Route = .parse) async throws -> T {
        try Task.checkCancellation()
        guard let access else { throw ImportIssue.denied }
        let url = endpoint.appending(path: route.rawValue)
        var request = URLRequest(url: url, timeoutInterval: 95)
        request.httpMethod = "POST"
        request.setValue("Bearer " + access, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        request.httpBody = try encoder.encode(payload)
        var retriedLimit = false
        while true {
            try await reserveRequest(route)
            let (data, response) = try await session.data(for: request)
            try Task.checkCancellation()
            switch (response as? HTTPURLResponse)?.statusCode {
            case 200: return try JSONDecoder().decode(T.self, from: data)
            case 401, 403: throw ImportIssue.denied
            case 400, 422: throw ImportIssue.unreadable
            case 429:
                guard !retriedLimit else { throw ImportIssue.busy }
                retriedLimit = true
                try await Task.sleep(for: .seconds(61))
            default: throw ImportIssue.server
            }
        }
    }
}

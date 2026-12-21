import AppKit
import PDFKit

private actor ProofStub {
    var proofs = 0
    var active = 0
    var peak = 0

    func reply(_ url: URL) async -> (Int, String) {
        if url.path == "/v1/parse" {
            return (200, #"{"markers":[{"at":1,"label":"ANA"}]}"#)
        }
        precondition(url.path == "/v1/verify")
        proofs += 1
        let number = proofs
        active += 1
        peak = max(peak, active)
        defer { active -= 1 }
        // Let the other pages finish before the injected failure.
        try? await Task.sleep(for: .milliseconds(number == 3 ? 300 : 20))
        if number == 3 { return (502, "") }
        return (200, #"{"issues":[{"row":1,"kind":"text","suggestion":"Keep this suggestion separate."}]}"#)
    }
}

private nonisolated final class ProofProvider: URLProtocol, @unchecked Sendable {
    static let stub = ProofStub()
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        Task {
            let (status, json) = await Self.stub.reply(request.url!)
            let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(json.utf8))
            client?.urlProtocolDidFinishLoading(self)
        }
    }
}

extension ImportChecks {
    static func verificationChecks(base: URL) async throws {
        let scene = ScriptBreakdown.Scene(title: "Act I", lines: [
            .init(speaker: "ANA", text: "El tren está aquí.", partners: ["SAM"]),
            .init(text: "[Silencio.]"),
            .init(speaker: "JO", text: "走吧！")
        ])
        let pages = ["Title", "ANA & SAM: El tren", "", "está aquí.\n[Silencio.]\nJO: 走吧！"]
        let drafts = try PDFDraft.make(pages: pages, scenes: [scene])
        precondition(drafts[0].rows.isEmpty && drafts[2].rows.isEmpty)
        precondition(drafts[1].rows.map(\.text) == ["El tren"] && drafts[1].rows[0].partial)
        precondition(drafts[3].rows.map(\.text) == ["está aquí.", "[Silencio.]", "走吧！"])
        precondition(drafts[3].rows[0].partial && drafts[3].rows[0].speakers == ["ANA","SAM"])
        precondition(drafts[3].rows[1].speakers.isEmpty && !drafts[3].rows[1].partial)
        let unaligned = try PDFDraft.make(pages: ["Title"], scenes: [scene])
        precondition(unaligned[0].uncertain.count == 3)
        for row in [-1, 4] {
            do {
                _ = try drafts[3].findings(.init(issues: [.init(row: row, kind: .text, suggestion: "x")]), page: 4)
                fatalError("An invalid reference must fail verification")
            } catch ImportIssue.unreadable {}
        }
        let issues = try drafts[3].findings(.init(issues: [
            .init(row: 3, kind: .speaker, suggestion: "JUNE"),
            .init(row: 2, kind: .duplicate, suggestion: "Check action"),
            .init(row: 1, kind: .text, suggestion: "está allí."),
            .init(row: 3, kind: .text, suggestion: "走吧！")
        ]), page: 4)
        let omitted = try drafts[0].findings(.init(issues: [.init(row: 0, kind: .missing, suggestion: "Start.")]), page: 1)
        var script = ScriptBreakdown(scenes: [scene], pdfReview: .init(pageCount: 4, findings: omitted + issues))
        precondition(issues.count == 3 && issues[0].partial && omitted[0].pageWide)
        var ordering = script
        ordering.resolve(issues[1], as: .move(1))
        precondition(ordering.scenes[0].lines[1].text == "走吧！")
        precondition(ordering.pdfReview?.findings.last?.line == 1)
        script.resolve(issues[0], as: .remove)
        precondition(script.scenes[0].lines.count == 3 && script.pdfReview?.findings.count == 4)
        script.resolve(omitted[0], as: .insert(.init(speaker: "JO", text: "Start.")))
        precondition(script.pdfReview?.findings.map(\.line) == [1,2,3])
        script.resolve(issues[1], as: .remove)
        precondition(script.pdfReview?.findings.map(\.line) == [1,2])
        script.resolve(issues[2], as: .edit(.init(speaker: "JUNE", text: "走吧！")))
        script.resolve(issues[0], as: .keep)
        precondition(script.pdfReview?.findings.isEmpty == true && script.scenes[0].lines.last?.speaker == "JUNE")
        precondition(script.scenes[0].lines[1].text == scene.lines[0].text)

        // Run the real PDFKit pipeline with a deterministic, local transport.
        NSApplication.shared.setActivationPolicy(.prohibited)
        let pdf = PDFDocument()
        for index in 0..<4 {
            let view = NSTextView(frame: NSRect(x: 0, y: 0, width: 540, height: 700))
            let lines = (0..<8).map { n in
                (n.isMultiple(of: 2) ? "ANA: " : "SAM: ") + "At station \(index), train \(n)."
            }
            view.string = lines.joined(separator: "\n\n")
            let one = PDFDocument(data: view.dataWithPDF(inside: view.bounds))!
            pdf.insert(one.page(at: 0)!, at: index)
        }
        let file = Script(url: base.appending(component: "Trip.pdf"), imported: .now)
        try pdf.dataRepresentation()!.write(to: file.url)
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ProofProvider.self]
        let analyzer = ScriptAnalysis(session: URLSession(configuration: config), access: "test")
        do {
            _ = try await analyzer.analyze(file) { _ in }
            fatalError("Partial verification should not count as a completed analysis")
        } catch ImportIssue.server {}
        let result = try await analyzer.analyze(file) { _ in }
        let calls = await ProofProvider.stub.proofs
        let peak = await ProofProvider.stub.peak
        precondition(calls == 5 && peak == 3)
        let stored = try JSONDecoder().decode(ScriptBreakdown.self, from: JSONEncoder().encode(result))
        precondition(stored.pdfReview?.findings.map(\.page) == [1,2,3,4])
        precondition(stored.pdfReview?.pageCount == 4 && stored.scenes.flatMap(\.lines).count == 32)
        precondition(stored.scenes[0].lines[0].text == "At station 0, train 0.")
        print("Passed PDF verification, parallelism, retry, page boundaries, corrections and persistence")
    }
}

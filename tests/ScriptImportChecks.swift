// Run from the repo root on macOS with bash tests/import.sh. No provider requests.
import Foundation

private actor Stub {
    var calls = 0
    func next() -> (Int, String) {
        calls += 1
        switch calls {
        case 1: return (200, #"{"markers":[{"at":1,"label":"ANA"}]}"#)
        case 2: return (502, "")
        default: return (200, #"{"markers":[{"at":1,"label":"ANA"},{"at":2,"label":"TIM"}]}"#)
        }
    }
}

private nonisolated final class Provider: URLProtocol, @unchecked Sendable {
    static let stub = Stub()
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        Task {
            let (status, json) = await Self.stub.next()
            let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(json.utf8))
            client?.urlProtocolDidFinishLoading(self)
        }
    }
}

@main struct ImportChecks {
    static func guardrailChecks() throws {
        // A missed cue, a fictional model role, a name inside a speech and an
        // action that interrupts dialogue must survive any batch boundary.
        let sample = [
            "FIRST ACT", "SCENE", "Mia. I was on my way to\nNoah. I wasn't late.",
            "Noah. Then why wait?", "Mia. Keep the ticket.", "[The train leaves.] For tomorrow.",
            "Noah. Wait.", "Mia and Noah [Together.] Come back!", "SECOND ACT",
            "Mia. I've changed my mind.", "Noah. So have I."
        ].joined(separator: "\n\n")
        guard let layout = ScriptLayout(sample) else { fatalError("Missed consistent paragraph layout") }
        let expected = ["I was on my way to Noah. I wasn't late.", "Then why wait?", "Keep the ticket.",
                        "For tomorrow.", "Wait.", "Come back!", "I've changed my mind.", "So have I."]
        for cut in 1..<layout.blocks.count {
            for label in ["PREVIOUS", "PHANTOM", "@note", "@direction", "NOAH"] {
                var assembly = ScriptAssembler()
                for block in [layout.blocks[..<cut],layout.blocks[cut...]] {
                    try assembly.append(block, known: layout.cast, markers: [.init(at: 1, label: label)])
                }
                var result = try assembly.finish(scannedPages: [])
                precondition(result.scenes.count == 2 && result.cast.map(\.name) == ["MIA","NOAH"])
                let lines = result.scenes.flatMap(\.lines).filter { $0.speaker != nil }
                precondition(lines.map(\.text) == expected)
                precondition(lines[3].speaker == "MIA" && lines[3].needsReview == true)
                precondition(lines[5].speakers == ["MIA","NOAH"])
                precondition(result.scenes[0].count(for: "MIA") == 4 && result.scenes[0].count(for: "NOAH") == 3)
                result.role = "MIA"
                result.rename("MIA", to: "NOAH")
                precondition(result.cast.count == 1 && result.cast[0].count == expected.count && result.role == "NOAH")
                let copy = try JSONDecoder().decode(ScriptBreakdown.self, from: JSONEncoder().encode(result))
                precondition(copy.scenes[0].reviewCount == 1)
            }
        }

        let song = ["ACT I","KIM. I'll sing.", "   \"Look to the sky,\nthere is the moon.\"",
                    "Was that too loud?", "JO. A little.", "KIM. Sorry.", "JO drinks", "JO. It's fine.", "KIM. Thanks.", "JO. Sure."]
        guard let music = ScriptLayout(song.joined(separator: "\n\n")) else { fatalError("Expected a play") }
        var assembled = ScriptAssembler()
        try assembled.append(music.blocks[...], known: music.cast,
                             markers: [.init(at: 1, label: "@direction"), .init(at: 7, label: "KIM")])
        let songLines = try assembled.finish(scannedPages: []).scenes[0].lines
        precondition(songLines[1].speaker == "KIM" && songLines[2].speaker == "KIM")
        precondition(songLines[5].speaker == nil && songLines[5].needsReview == true)

        var fallback = ScriptAssembler()
        try fallback.append(["AVA: You heard"], markers: [.init(at: 1, label: "AVA")])
        try fallback.append(["me.", "BO: Yes.", "AVA: Really?"], markers: [.init(at: 1, label: "PREVIOUS")])
        let plain = try fallback.finish(scannedPages: [])
        precondition(plain.cast.map(\.name) == ["AVA","BO"])
        precondition(plain.scenes[0].lines.map(\.text) == ["You heard me.", "Yes.", "Really?"])
        precondition(plain.scenes[0].reviewCount == 1)
        let legacy = Data(#"{"scenes":[{"title":"Act 1","lines":[{"speaker":"KIM","text":"Stay."}]}],"scannedPages":[]}"#.utf8)
        let old = try JSONDecoder().decode(ScriptBreakdown.self, from: legacy)
        precondition(old.scenes[0].reviewCount == 0 && old.cast[0].name == "KIM")
        for marker in [ScriptMarker(at: 1, label: "@made-up"), .init(at: 1, label: ""),
                       .init(at: Int.min, label: "KIM")] {
            var invalid = ScriptAssembler()
            do {
                try invalid.append(["KIM: Hi."], markers: [marker])
                fatalError("Unexpected marker should fail")
            } catch ImportIssue.unreadable {}
        }
    }

    static func largePlay(_ store: ScriptStore, base: URL, analyzer: ScriptAnalysis) async throws {
        let file = base.appending(component: "Long.txt")
        let lines = (1...2400).map { index in
            (index.isMultiple(of: 2) ? "MAYA: " : "RAVI: ") + "Train number \(index) has arrived."
        }
        try lines.joined(separator: "\n\n").write(to: file, atomically: true, encoding: .utf8)
        let imported = try await store.importFile(ScriptImport(selected: file))
        let start = await Provider.stub.calls
        let script = try await analyzer.analyze(imported) { _ in }
        let end = await Provider.stub.calls
        precondition(end == start, "Unambiguous formatted dialogue should need no network requests")
        try await store.save(script, for: imported)
        let copy = try await store.breakdown(for: imported)
        let saved = copy!.scenes.flatMap(\.lines).map { ($0.speaker ?? "") + ": " + $0.text }
        precondition(saved == lines)
        for oversized in [String(repeating: "x\n", count: 21601), String(repeating: "x", count: 2_000_001)] {
            do { _ = try ScriptAnalysis.excerpts(oversized); fatalError("Expected limit") }
            catch ImportIssue.tooLarge {}
        }
    }

    static func main() async throws {
        let base = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: base) }
        let library = base.appending(component: "scripts")
        let store = ScriptStore(directory: library)
        _ = try await store.list()
        let source = base.appending(component: "Station.txt")
        let rows = ["ANA: First."] + (1...89).map { "Keep \($0)." } + ["Last.", "TIM: Wait. [A pause.] Yes?"]
        let original = rows.joined(separator: "\n")
        try original.write(to: source, atomically: true, encoding: .utf8)
        let file = try await store.importFile(ScriptImport(selected: source))
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [Provider.self]
        let analyzer = ScriptAnalysis(session: URLSession(configuration: config), access: "fixture")
        do {
            _ = try await analyzer.analyze(file) { _ in }
            fatalError("First attempt should fail on the second chunk")
        } catch ImportIssue.server {}
        var script = try await analyzer.analyze(file) { _ in }
        let requests = await Provider.stub.calls
        precondition(requests == 3, "Retry should skip completed chunks")
        let lines = script.scenes[0].lines
        precondition(lines.count == 4)
        precondition(lines[0].text == rows.dropLast().joined(separator: " ").replacingOccurrences(of: "ANA: ", with: ""))
        precondition(lines[2].speaker == nil && lines[2].text == "[A pause.]")
        precondition(lines[3].speaker == "TIM" && lines[3].text == "Yes?")
        script.role = "ANA"
        script.rename("ANA", to: "ANNA")
        script.scenes[0].lines[1].text = "Stop."
        try await store.save(script, for: file)
        let oldArt = library.appending(path: ".covers", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: oldArt, withIntermediateDirectories: true)
        try Data([1]).write(to: oldArt.appending(component: file.id))
        let renamed = try await store.rename(file, to: "  Act I / 終幕  ")
        precondition(renamed.id == file.id && renamed.imported == file.imported && renamed.url == file.url)
        precondition(renamed.title == "Act I / 終幕" && renamed.format == "TXT")
        do {
            _ = try await store.rename(renamed, to: "   \n ")
            fatalError("Empty title accepted")
        } catch let error as CocoaError { precondition(error.code == .fileWriteInvalidFileName) }
        let reopened = ScriptStore(directory: library)
        let files = try await reopened.list()
        precondition(files.first?.title == renamed.title && !FileManager.default.fileExists(atPath: oldArt.path))
        let saved = try await reopened.breakdown(for: files[0])
        precondition(files.count == 1 && saved?.role == "ANNA" && saved?.scenes[0].lines[1].text == "Stop.")
        try await reopened.remove(file)
        let afterRemoval = try await reopened.breakdown(for: file)
        let unchanged = try String(contentsOf: source, encoding: .utf8)
        precondition(unchanged == original && afterRemoval == nil)
        let reimported = try await reopened.importFile(ScriptImport(selected: source))
        let refreshed = try await reopened.list()
        precondition(refreshed.first?.title == "Station")
        try await reopened.remove(reimported)
        print("Passed title persistence, whitespace validation, artwork cleanup and clean reimport")
        let long = String(repeating: "é🕰️", count: 7000)
        let parts = try ScriptAnalysis.excerpts(long)
        precondition(parts.flatMap { $0 }.joined() == long)
        var invalid = ScriptAssembler()
        do {
            try invalid.append(["Hello"], markers: [.init(at: 2, label: "A")])
            fatalError("Invalid markers must be rejected")
        } catch ImportIssue.unreadable {}
        let cancelled = Task {
            try Task.checkCancellation()
            return try await analyzer.analyze(file) { _ in }
        }
        cancelled.cancel()
        do { _ = try await cancelled.value; fatalError("Expected cancellation") } catch is CancellationError {}
        try guardrailChecks()
        try languageChecks()
        try await verificationChecks(base: base)
        try await largePlay(store, base: base, analyzer: analyzer)
        print("Passed cue, continuation, shared-role, review, legacy, marker and full-length checks")
        print("Passed chunking, retry, source integrity, corrections, persistence, removal and cancellation checks")
    }
}

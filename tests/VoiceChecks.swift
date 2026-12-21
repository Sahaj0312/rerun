// macOS only, no live requests or paid audio. Run bash tests/voices.sh.
import Foundation

private actor Studio {
    var casts: [[String]] = []
    var directions: [[Bool]] = []
    var speeches: [String] = []
    var failure = 0
    var castAttempts = 0
    var directionAttempts = 0

    func failNext(_ code: Int) { failure = code }

    private var pauseTarget: VoiceGeneration?
    func pauseOnNextSpeech(_ target: VoiceGeneration) { pauseTarget = target }

    func process(_ request: URLRequest) async throws -> (Int, String, Data) {
        typealias JSON = [String: Any]
        precondition(request.httpMethod == "POST")
        precondition(request.value(forHTTPHeaderField: "Authorization") == "Bearer offline")
        var body = request.httpBody ?? Data()
        if let stream = request.httpBodyStream {
            stream.open()
            defer { stream.close() }
            var buffer = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let size = stream.read(&buffer, maxLength: buffer.count)
                guard size > 0 else { break }
                body.append(buffer, count: size)
            }
        }
        let input = try JSONSerialization.jsonObject(with: body) as! JSON
        precondition(input["language"] as? String == "zh")
        let json = "application/json"
        switch request.url!.path {
        case "/v1/cast":
            precondition(input["clarify"] as? Bool == true && input["accent"] as? String == "auto")
            precondition(input["style"] as? String == "auto")
            castAttempts += 1
            if castAttempts == 1 { return (503, json, Data()) }
            let characters = input["characters"] as! [JSON]
            let names = characters.map { $0["name"] as! String }
            let ids = input["used"] as! [String]
            precondition(names.count <= 20 && !names.contains("MIA"))
            if names.contains("ROLE21") { precondition(ids.count == 20) }
            for character in characters {
                let samples = character["samples"] as! [String]
                precondition(samples.count <= 4 && samples.allSatisfy { $0.utf16.count <= 300 })
            }
            casts.append(names)
            if names.contains("ALEX") {
                let alex = characters.first { $0["name"] as? String == "ALEX" }!
                let context = alex["context"] as! [String]
                precondition(context.contains("[Alex steps forward.]"))
                if let answer = alex["answer"] as? JSON {
                    precondition(names == ["ALEX","PAT"] && ids.contains("RUTHvoice"))
                    precondition(answer["kind"] as? String == "gender" && answer["value"] as? String == "female")
                    let ageAnswer = characters[1]["answer"] as! JSON
                    precondition(ageAnswer["kind"] as? String == "age" && ageAnswer["value"] as? String == "middle_aged")
                } else {
                    let questions = [["name":"ALEX","kind":"gender"], ["name":"PAT","kind":"age"]]
                    let confirmed = [["name":"RUTH","voiceId":"RUTHvoice"]]
                    return (200,json,try JSONSerialization.data(withJSONObject:["cast":confirmed,"questions":questions]))
                }
            }
            let cast = names.map { ["name": $0, "voiceId": $0 + "voice"] }
            return (200, json, try JSONSerialization.data(withJSONObject: ["cast": cast]))
        case "/v1/direct":
            directionAttempts += 1
            if directionAttempts == 1 || input["scene"] as? String == "Persistent outage" {
                return (422, json, Data())
            }
            let rows = input["rows"] as! [JSON]
            let flags = rows.map { $0["perform"] as! Bool }
            let length = rows.reduce(0) { $0 + ($1["text"] as! String).utf16.count }
            precondition(length <= 20000 && flags.count <= 60)
            directions.append(flags)
            precondition(input["style"] as? String == "auto")
            let tag = "calm"
            let tags = flags.map { $0 ? tag : "" }
            return (200, json, try JSONSerialization.data(withJSONObject: ["tags": tags]))
        case "/v1/speech":
            let words = input["text"] as! String
            precondition(words.utf16.count <= 2000 && !words.isEmpty)
            precondition(!["My line.", "[Exit.]", "Unclear."].contains(words))
            precondition(input["voiceId"] as? String != "MIAvoice")
            precondition(["excited", "calm"].contains(input["tag"] as! String))
            speeches.append(words)
            if let target = pauseTarget {
                pauseTarget = nil
                await target.pause()
            }
            if speeches.count == 2 { return (502, json, Data()) }
            if failure != 0 {
                defer { failure = 0 }
                return (failure, "audio/mpeg", Data("bad MP3".utf8))
            }
            // Eight MPEG-1 layer III frames with zeroed audio payload.
            let frame = Data([0xff, 0xfb, 0x90, 0xc0]) + Data(repeating: 0, count: 413)
            return (200, "audio/mpeg", Array(repeating: frame, count: 8).reduce(Data(), +))
        default:
            fatalError("Unexpected endpoint")
        }
    }
}

private nonisolated final class Intercept: URLProtocol, @unchecked Sendable {
    static let studio = Studio()
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        Task {
            let (status, type, data) = try await Self.studio.process(request)
            let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil,
                                           headerFields: ["Content-Type": type])!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        }
    }
}

@main struct VoiceChecks {
    static func main() async throws {
        let root = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = ScriptStore(directory: root)
        _ = try await library.list()
        let file = Script(url: root.appending(component: "Voice test.txt"), imported: Date())
        try Data().write(to: file.url)
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [Intercept.self]
        let session = URLSession(configuration: config)
        let studio = Intercept.studio
        let voices = VoiceGeneration(session: session, access: "offline")
        let standard = VoicePreferences()
        let script = ScriptBreakdown(scenes: [
            .init(title: "First", lines: [
                .init(speaker: "MIA", text: "My line."), .init(text: "[Exit.]"),
                .init(speaker: "JO", text: "Wait."), .init(speaker: "KIM", text: "Unclear.", needsReview: true),
                .init(speaker: "MIA", text: "Together.", partners: ["JO", "SAM", "SAM"])
            ]),
            .init(title: "Second", lines: [.init(speaker: "SAM", text: "Goodbye.")]),
            .init(title: "Silent", lines: [.init(speaker: "MIA", text: "My line.")])
        ], role: "MIA", languageCode: "zh-Hans")
        // Simulate an older import with just its first scene prepared.
        var excerpt = script
        excerpt.scenes = [script.scenes[0]]
        var solo = script
        solo.scenes = [script.scenes[2]]
        let silent = try await voices.generate(file, breakdown: solo, preferences: standard) { _ in }
        let calls = await studio.casts.count
        precondition(silent.isEmpty && calls == 0)

        do {
            _ = try await voices.generate(file, breakdown: excerpt, preferences: standard) { _ in }
            fatalError("Expected the injected failure on the second speech")
        } catch VoiceIssue.failed {}
        let firstCastAttempts = await studio.castAttempts
        let firstDirectionAttempts = await studio.directionAttempts
        let firstSpeechAttempts = await studio.speeches.count
        precondition(firstCastAttempts == 2 && firstDirectionAttempts == 2 && firstSpeechAttempts == 2)
        let resumed = VoiceGeneration(session: session, access: "offline")
        let partial = try await resumed.cached(file, breakdown: script, preferences: standard, scene: 0)
        precondition(partial == nil)
        let first = try await resumed.generate(file, breakdown: excerpt, preferences: standard) { _ in }
        precondition(first.map(\.speaker) == ["JO", "JO", "SAM"] && first.map(\.line) == [2,4,4])
        let entire = try await voices.generate(file, breakdown: script, preferences: standard) { _ in }
        let cast = await studio.casts
        let directed = await studio.directions
        let spoken = await studio.speeches
        precondition(cast == [["JO", "SAM"]])
        precondition(directed == [[false,false,true,false,true], [true]])
        precondition(spoken == ["Wait.", "Together.", "Together.", "Together.", "Goodbye."])
        precondition(entire.count == 4 && entire.last?.scene == 1)
        let offline = VoiceGeneration(session: session, access: "")
        let renamed = try await library.rename(file, to: "A different title")
        let saved = try await offline.cached(renamed, breakdown: script, preferences: standard, scene: nil)
        precondition(saved?.map(\.url) == entire.map(\.url))
        print("Passed partial-to-full reuse, actor exclusion, shared lines, directions, resume and offline retrieval")

        try Data("corrupt".utf8).write(to: first[0].url)
        let damaged = try await voices.cached(file, breakdown: script, preferences: standard, scene: 0)
        precondition(damaged == nil)
        for code in [200, 402, 429] {
            await studio.failNext(code)
            do {
                _ = try await voices.generate(file, breakdown: excerpt, preferences: standard) { _ in }
                fatalError("Damaged MP3 or provider error should not be cached")
            } catch VoiceIssue.invalid where code == 200 {}
              catch VoiceIssue.quota where code == 402 {}
              catch VoiceIssue.busy where code == 429 {}
        }
        let repaired = try await voices.generate(file, breakdown: excerpt, preferences: standard) { _ in }
        let retransmissions = await studio.speeches.suffix(4)
        precondition(repaired.count == 3 && retransmissions.allSatisfy { $0 == "Wait." })
        var edit = script
        edit.scenes[0].lines[2].text = "Wait for me."
        let outOfDate = try await voices.cached(file, breakdown: edit, preferences: standard, scene: 0)
        precondition(outOfDate == nil)
        let newClips = try await voices.generate(file, breakdown: edit, preferences: standard) { _ in }
        precondition(newClips[0].url != first[0].url && newClips[1].url == first[1].url)
        let expressive = VoicePreferences(accent: "british", style: "expressive")
        let newStyle = try await voices.cached(file, breakdown: script, preferences: expressive, scene: 0)
        precondition(newStyle == nil)
        let directedClips = try await voices.generate(file, breakdown: script, preferences: expressive) { _ in }
        precondition(directedClips[0].url == first[0].url)
        print("Passed damaged audio, quota, throttling, edited dialogue and legacy preference compatibility")

        var pauseScene = script
        pauseScene.scenes = [.init(title: "Intermission", lines: [
            .init(speaker: "MIA", text: "My line."),
            .init(speaker: "JO", text: "Before the break."),
            .init(speaker: "JO", text: "After the break.")
        ])]
        let beforePause = await studio.speeches.count
        await studio.pauseOnNextSpeech(voices)
        do {
            _ = try await voices.generate(file, breakdown: pauseScene, preferences: standard) { _ in }
            fatalError("Expected a pause after the first voice response")
        } catch is CancellationError {}
        let atPause = await studio.speeches.count
        precondition(atPause == beforePause + 1)
        let next = try await resumed.generate(file, breakdown: pauseScene, preferences: standard) { _ in }
        let afterResume = await studio.speeches.count
        precondition(afterResume == beforePause + 2 && next.count == 2)
        print("Passed pause during synthesis and resume without paying twice for the saved line")

        let monologue = String(repeating: "🕰️你听到了吗？", count: 360)
        let roles = (1...21).map { ScriptBreakdown.Line(speaker: "ROLE\($0)", text: "Cue \($0)") }
        let longScene = Array(repeating: ScriptBreakdown.Line(text: "Context"), count: 55) + roles
            + [.init(speaker: "MIA", text: "My line."), .init(speaker: "ROLE1", text: monologue)]
        let large = ScriptBreakdown(scenes: [.init(title: "Group", lines: longScene)],
                                    role: "MIA", languageCode: "zh")
        let clips = try await voices.generate(file, breakdown: large, preferences: standard) { _ in }
        precondition(clips.count == 23 && clips.suffix(2).allSatisfy { $0.speaker == "ROLE1" })
        let tail = await studio.speeches.suffix(2).joined()
        precondition(tail == monologue)
        let cancelled = Task {
            try await voices.generate(file, breakdown: script, preferences: standard) { _ in }
        }
        cancelled.cancel()
        do { _ = try await cancelled.value; fatalError("Expected cancellation") } catch is CancellationError {}
        var outage = script
        outage.scenes[0].title = "Persistent outage"
        let before = await studio.directionAttempts
        do {
            _ = try await voices.generate(file, breakdown: outage, preferences: standard) { _ in }
            fatalError("Expected failure after one retry")
        } catch VoiceIssue.failed {}
        let after = await studio.directionAttempts
        precondition(after == before + 2)
        print("Passed bounded retries for casting and direction with no automatic synthesis retry")

        let ambiguous = ScriptBreakdown(scenes: [
            .init(title: "One", lines: [.init(speaker: "MIA", text: "My line."),
                .init(text: "[Alex steps forward.]"), .init(speaker: "ALEX", text: "Ready?"),
                .init(speaker: "RUTH", text: "No.")]),
            .init(title: "Two", lines: [.init(speaker: "PAT", text: "Here!"),
                .init(speaker: "ALEX", text: "Good.")])
        ], role: "MIA", languageCode: "zh")
        let start = await studio.speeches.count
        let startTags = await studio.directionAttempts
        do {
            _ = try await resumed.generate(file, breakdown: ambiguous, preferences: standard) { _ in }
            fatalError("Questions must pause the entire script before synthesis")
        } catch let prompt as CastingQuestions {
            precondition(prompt.items == [.init(name: "ALEX",kind: .gender),.init(name: "PAT",kind: .age)])
        }
        let stopped = await studio.speeches.count
        let stoppedTags = await studio.directionAttempts
        precondition(stopped == start && stoppedTags == startTags)
        var resolved = ambiguous
        var settings = standard
        settings.record(["ALEX": .init(kind: .gender, value: "female"), "PAT": .init(kind: .age, value: "middle_aged")])
        resolved.voicePreferences = settings
        try await library.save(resolved, for: file)
        let reopened = try await library.breakdown(for: file)!
        let full = try await voices.generate(file, breakdown: reopened, preferences: reopened.voicePreferences!) { _ in }
        precondition(full.map(\.scene) == [0,0,1,1] && full.map(\.speaker) == ["ALEX","RUTH","PAT","ALEX"])
        let reuse = try await offline.generate(file, breakdown: reopened, preferences: settings) { _ in }
        precondition(reuse.map(\.url) == full.map(\.url))
        let total = await studio.speeches.count
        precondition(total == start + 4)
        print("Passed targeted casting questions, answers on reopen, silent planning and complete offline reuse")

        var changed = script
        changed.role = "JO"
        changed.voicePreferences = expressive
        let stale = try await voices.cached(file, breakdown: changed, preferences: standard, scene: 0)
        precondition(stale == nil)
        try await library.save(changed, for: file)
        let stored = try await library.breakdown(for: file)
        precondition(stored?.voicePreferences == expressive)
        try await library.remove(file)
        precondition(!FileManager.default.fileExists(atPath: VoiceGeneration.directory(for: file).path))
        print("Passed cast batching, mixed Unicode, long lines, cancellation, role changes and library deletion")
    }
}

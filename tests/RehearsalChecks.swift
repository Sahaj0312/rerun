// Real script import, cue matching and bookmark storage. No device audio or network.
import Foundation

private nonisolated final class OfflineOnly: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() { fatalError("The sample should import locally") }
    override func stopLoading() {}
}

@MainActor private final class Stage: RehearsalSound {
    var quiet = true
    var callbacks: [@MainActor (String, Bool) -> Void] = []
    var played: [[URL]] = []
    var permissionDenied = false
    var brokenRecording = false
    private var playback: CheckedContinuation<Void, Never>?

    func listen(language: String?, onUpdate: @escaping @MainActor (String, Bool) -> Void) async throws {
        precondition(!Task.isCancelled && playback == nil)
        if permissionDenied { throw ListeningIssue.permission }
        // Keep earlier callbacks to simulate late events after advancing.
        callbacks.append(onUpdate)
        try await Task.sleep(for: .seconds(30))
    }

    func play(_ clips: [URL], automatic: Bool) async throws {
        precondition(!Task.isCancelled && playback == nil)
        if brokenRecording { throw ListeningIssue.unavailable }
        played.append(clips)
        // A cancelled play may report completion after stop, just like a player.
        await withCheckedContinuation { playback = $0 }
    }

    func finishAudio() {
        playback?.resume()
        playback = nil
    }

    func stop() { finishAudio() }
    func deactivate() { stop() }
}

@main @MainActor private struct RehearsalChecks {
    static func wait(_ message: String, until satisfied: () -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while !satisfied() {
            precondition(.now < deadline, message)
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    static func main() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = ScriptStore(directory: folder)
        let source = URL(fileURLWithPath: "rerun/The Last Train.txt")
        let file = try await store.importFile(ScriptImport(selected: source))
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [OfflineOnly.self]
        let analysis = ScriptAnalysis(session: URLSession(configuration: config), access: "offline")
        var script = try await analysis.analyze(file) { _ in }
        script.role = "JAMES"
        try await store.save(script, for: file)
        let clips = script.scenes.enumerated().flatMap { s, scene in
            scene.lines.enumerated().compactMap { row, line -> VoiceClip? in
                guard line.speaker == "ELLIE" else { return nil }
                return VoiceClip(scene: s, line: row, speaker: "ELLIE",
                                 url: folder.appending(component: "\(s)-\(row).mp3"))
            }
        }
        let track = RehearsalTrack(script: script, clips: clips)
        precondition(track.starts == [0,6] && track.cues.count == 10)
        precondition(track.cues.filter(\.mine).count == 5 && clips.count == 5)
        precondition(track.cues[0].direction.contains("platform") && track.cues[1].direction.isEmpty)
        precondition(track.cues[6].number == 1 && track.cues[6].direction.contains("suitcase"))
        precondition(track.cues[0].line.text == "Was that our train?")
        precondition(track.cues[0].hint(0) == nil && track.cues[0].hint(1) == "Was…")
        precondition(track.cues[0].hint(2) == track.cues[0].line.text)
        await checkHistory(file, count: nil)
        try await fullRun(file, track: track)
        try await overrides(file, track: track, script: script)
        await checkHistory(file, count: 2)
        try await specialCues(file)
        await checkHistory(file, count: 3)
        try await practiceAgain(file, track: track)
        await checkHistory(file, count: 5)
        let copy = try await store.importFile(ScriptImport(selected: source))
        let mark = RehearsalBookmark(index: 0, identity: "copy", hidden: true, automatic: false, finished: false)
        let journal = RehearsalJournal.shared
        try await journal.save(mark, file: copy, role: track.role, practice: .distantPast)
        let both = await journal.history(for: [copy, file])
        precondition(both.entries.map(\.id) == [file.id, copy.id])
        let damaged = folder.appending(path: ".rehearsals").appending(component: copy.id)
            .appending(component: "practice.json")
        try Data("invalid".utf8).write(to: damaged)
        let partial = await journal.history(for: [copy, file])
        precondition(partial.incomplete && partial.entries.map(\.id) == [file.id])
        try await store.remove(copy)
        try await store.remove(file)
        await checkHistory(file, count: nil)
        let deleted = await RehearsalJournal.shared.load(file, role: track.role)
        precondition(deleted == nil)
        print("Passed shared, unconfirmed, missing and damaged audio, per-role bookmarks and deletion")
    }

    static func checkHistory(_ file: Script, count: Int?) async {
        let history = await RehearsalJournal().history(for: [file])
        precondition(!history.incomplete && history.entries.first?.record.count == count)
        if count != nil { precondition(history.entries.first?.script.title == file.title) }
    }

    static func practiceAgain(_ file: Script, track: RehearsalTrack) async throws {
        let run = RehearsalSession(file: file, track: track, start: 1, hidden: false,
                                  automatic: false, sound: Stage())
        run.begin()
        run.next() // Cast line
        run.pause()
        run.begin()
        await run.waitForSave()
        await checkHistory(file, count: 3)
        run.next() // First actor line
        run.previous()
        run.replay()
        run.next()
        run.jump(to: track.cues.count - 1)
        run.next()
        await run.waitForSave()
        await checkHistory(file, count: 4)
        run.restart()
        run.next()
        run.close()
        run.close()
        await run.waitForSave()
        print("Passed practice counts for voice, manual, partial, multiple roles, replay and rehearse again")
    }

    static func fullRun(_ file: Script, track: RehearsalTrack) async throws {
        let sound = Stage()
        let run = RehearsalSession(file: file, track: track, start: 0, hidden: true, automatic: true, sound: sound)
        run.begin()
        precondition(run.concealing)
        run.hint()
        precondition(run.hintLevel == 1)
        run.hint()
        run.hint()
        precondition(run.hintLevel == 2)
        run.toggleVisibility()
        precondition(!run.concealing && run.hintLevel == 0)
        run.toggleVisibility()
        for (i, cue) in track.cues.enumerated() {
            if cue.mine {
                try await wait("Expected microphone turn \(i)") {
                    run.state == .listening && run.index == i && sound.callbacks.count == i / 2 + 1
                }
                let update = sound.callbacks[i / 2]
                precondition(run.liveTranscript.isEmpty)
                if i == 0 {
                    update("Was that your", false)
                    precondition(run.concealing && run.liveTranscript == "Was that your")
                    update(cue.line.text, false)
                    precondition(run.liveTranscript == cue.line.text)
                    update("Was that", true)
                    try await Task.sleep(for: .milliseconds(175))
                    precondition(run.index == 0 && run.liveTranscript == "Was that" && sound.played.isEmpty)
                    sound.quiet = false
                    update(cue.line.text, true)
                    try await Task.sleep(for: .milliseconds(175))
                    precondition(run.index == 0 && sound.played.isEmpty)
                    sound.quiet = true
                } else {
                    update(cue.line.text, true)
                }
            } else {
                try await wait("Expected recorded turn \(i)") {
                    run.index == i && run.state == .playing && sound.played.count == i / 2 + 1
                }
                precondition(run.liveTranscript.isEmpty && !run.concealing && sound.played.last == cue.audio)
                sound.finishAudio()
            }
        }
        try await wait("Automatic run should finish") { run.finished }
        run.close()
        await run.waitForSave()
        let renamed = try await ScriptStore(directory: file.url.deletingLastPathComponent())
            .rename(file, to: "New rehearsal title")
        let done = await RehearsalJournal.shared.load(renamed, role: track.role)
        await checkHistory(renamed, count: 1)
        precondition(done?.finished == true && track.resume(done) == nil && !run.saveFailed)
        print("Passed The Last Train from local import to completion, revised partials, pauses, hidden lines and hints")
    }

    static func overrides(_ file: Script, track: RehearsalTrack, script: ScriptBreakdown) async throws {
        let sound = Stage()
        let run = RehearsalSession(file: file, track: track, start: 0, hidden: true, automatic: true, sound: sound)
        run.begin()
        try await wait("Missing initial listen") { sound.callbacks.count == 1 }
        let stale = sound.callbacks[0]
        stale(run.current.line.text, true)
        run.next()
        try await wait("Manual advance must start the next recording") { sound.played.count == 1 }
        stale(track.cues[0].line.text, true)
        try await Task.sleep(for: .milliseconds(180))
        precondition(run.liveTranscript.isEmpty && run.index == 1 && run.state == .playing)
        run.toggleListening()
        precondition(!run.automatic && run.state == .playing && sound.played.count == 1)
        run.replay()
        try await wait("Replay interrupted the wrong turn") { sound.played.count == 2 }
        precondition(run.index == 1 && sound.played[0] == sound.played[1])
        sound.finishAudio()
        try await wait("Manual mode must wait on the actor") { run.state == .waiting && run.index == 2 }
        precondition(sound.callbacks.count == 1)
        sound.permissionDenied = true
        run.toggleListening()
        try await wait("Permission denial should allow manual advancement") {
            run.state == .waiting && !run.automatic && run.notice != nil
        }
        run.next()
        try await wait("Next after permission denial") { sound.played.count == 3 }
        run.pause()
        run.previous()
        precondition(run.paused && run.index == 2)
        run.jump(to: 6)
        run.jump(to: -1)
        precondition(run.state == .waiting && run.index == 6)
        sound.permissionDenied = false
        run.toggleListening()
        try await wait("Re-enable listening") { sound.callbacks.count == 2 }
        sound.callbacks[1]("Good thing", false)
        precondition(run.liveTranscript == "Good thing")
        run.toggleListening()
        sound.callbacks[1](run.current.line.text, true)
        precondition(!run.automatic && run.state == .waiting && run.liveTranscript.isEmpty)
        run.close()
        await run.waitForSave()
        let journal = RehearsalJournal.shared
        let mark = await journal.load(file, role: track.role)!
        let other = await journal.load(file, role: "ELLIE")
        precondition(other == nil && mark.hidden && !mark.automatic && track.resume(mark) == 6)
        var edited = script
        edited.scenes[0].lines.insert(.init(speaker: "JAMES", text: "New line."), at: 1)
        let shifted = RehearsalTrack(script: edited, clips: [])
        precondition(shifted.resume(mark) == 7)
        let resumed = RehearsalSession(file: file, track: shifted, start: shifted.resume(mark)!,
                                       hidden: mark.hidden, automatic: mark.automatic, sound: sound)
        resumed.begin()
        precondition(resumed.current.identity == mark.identity && resumed.concealing)
        resumed.jump(to: shifted.cues.count - 1)
        precondition(resumed.notice != nil && resumed.last)
        resumed.next()
        precondition(resumed.finished)
        resumed.restart()
        precondition(resumed.index == 0 && !resumed.finished)
        resumed.close()
        await resumed.waitForSave()
        let restarted = await journal.load(file, role: track.role)
        precondition(shifted.resume(restarted) == 0)
        print("Passed stale callbacks, manual advancement, permission denial, replay, pause, jumps, restart and resume after edits")
    }

    static func specialCues(_ file: Script) async throws {
        let sound = Stage()
        let script = ScriptBreakdown(scenes: [.init(title: "Group", lines: [
            .init(speaker: "SAM", text: "一起走吧我们", partners: ["LEE"]),
            .init(text: "Unknown", needsReview: true),
            .init(speaker: "LEE", text: "Wait."),
            .init(speaker: "SAM", text: "Go.")
        ])], role: "SAM", languageCode: "zh")
        let audio = file.url.appendingPathExtension("mp3")
        let clips = ["SAM", "LEE", "OTHER"].map { VoiceClip(scene: 0, line: 0, speaker: $0, url: audio) }
            + [VoiceClip(scene: 0, line: 2, speaker: "LEE", url: audio)]
        let track = RehearsalTrack(script: script, clips: clips)
        precondition(track.cues[0].audio == [audio] && track.cues[0].hint(1) == "一起…")
        let run = RehearsalSession(file: file, track: track, start: 0, hidden: true, automatic: true, sound: sound)
        run.begin()
        try await wait("Missing shared recording") { sound.played.count == 1 }
        sound.finishAudio()
        try await wait("Shared lines wait for the actor") { run.state == .waiting }
        precondition(run.index == 0 && sound.callbacks.isEmpty)
        run.next()
        precondition(run.index == 1 && run.state == .waiting && run.notice != nil && !run.concealing)
        sound.brokenRecording = true
        run.next()
        try await wait("Bad audio must not strand the actor") { run.state == .waiting && run.notice != nil }
        run.next()
        // Pause before the pending listen task gets scheduled.
        run.pause()
        run.close()
        await run.waitForSave()
        precondition(sound.callbacks.isEmpty && run.paused)
    }
}

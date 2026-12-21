import SwiftUI

struct RehearsalSetup: View {
    let file: Script
    @Binding var script: ScriptBreakdown
    @Binding var access: String
    @State private var track: RehearsalTrack?
    @State private var start = 0
    @State private var resume: Int?
    @State private var hidden = false
    @State private var automatic = true
    @State private var needsVoices = false
    @State private var preparing = false
    @State private var choosing = false
    @State private var loadedSettings = false
    @State private var checking = true
    @State private var run: RehearsalSession?
    private let needsAccess = Bundle.main.url(forResource: "AnalysisAccess", withExtension: "plist") == nil

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                if let track, !track.cues.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("YOUR ROLE  /  \(track.role)").reviewCaption()
                        Text("Where do we start?").reviewHeading()
                    }
                    VStack(spacing: 0) {
                        if let resume, resume > 0 {
                            option("Pick up where you left off", detail: location(track.cues[resume]),
                                   selected: start == resume) { start = resume }
                            Divider()
                        }
                        option("From the beginning", detail: nil, selected: start == 0) { start = 0 }
                        Divider()
                        let custom = start != 0 && start != resume
                        option("Choose a scene or line", detail: custom ? location(track.cues[start]) : nil,
                               selected: custom, opensList: true) { choosing = true }
                    }
                    VStack(alignment: .leading, spacing: 12) {
                        Text("REHEARSAL").reviewCaption()
                        Toggle("Hide my lines", isOn: $hidden).frame(minHeight: 44)
                        Divider()
                        Toggle("Listen for my cues", isOn: $automatic).frame(minHeight: 44)
                        Text(automatic
                            ? "On your turn, Rerun streams microphone audio to ElevenLabs for live transcription. You can always tap Next."
                            : "The microphone stays off. Tap Next when you finish each line.")
                            .font(.callout)
                            .foregroundStyle(Color.ink.opacity(0.76))
                            .fixedSize(horizontal: false, vertical: true)
                        if automatic && needsAccess {
                            SecureField("Private beta access code", text: $access)
                                .textFieldStyle(.roundedBorder)
                        }
                    }
                    if needsVoices {
                        Label("Prepare the cast once for offline playback, or read their lines on screen.", systemImage: "waveform")
                            .font(.callout)
                    }
                    if track.cues.contains(where: \.uncertain) {
                        Label("Unconfirmed lines wait for you to tap Next.", systemImage: "exclamationmark.circle")
                            .font(.callout)
                    }
                } else if checking {
                    ProgressView("Checking saved lines…").frame(maxWidth: .infinity)
                } else {
                    ContentUnavailableView("No dialogue", systemImage: "text.alignleft",
                                           description: Text("Review the script and choose a speaking role."))
                }
            }
            .frame(maxWidth: 540, alignment: .leading)
            .padding(24)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .safeAreaInset(edge: .bottom) {
            if let track, !track.cues.isEmpty {
                VStack(spacing: 4) {
                    if automatic {
                        Label("Rerun hears you best in a quiet room.", systemImage: "mic")
                            .font(.subheadline)
                            .foregroundStyle(Color.ink.opacity(0.8))
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.bottom, 8)
                    }
                    if needsVoices {
                        Button("Rehearse without cast audio") { startRun(track) }
                            .frame(minHeight: 44)
                    }
                    ReviewButton(title: needsVoices ? "Prepare voices" : "Start rehearsal") {
                        if needsVoices { preparing = true }
                        else { startRun(track) }
                    }
                }
                .disabled(checking)
                .frame(maxWidth: 540)
                .padding(.horizontal, 24)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity)
                .background(Color.paper)
            }
        }
        .background(Color.paper.ignoresSafeArea())
        .foregroundStyle(Color.ink)
        .tint(Color.stage)
        .preferredColorScheme(.light)
        .navigationTitle("Rehearsal")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .sensoryFeedback(.selection, trigger: start)
        .sheet(isPresented: $preparing) { VoiceSetup(file: file, script: $script, access: $access) }
        .sheet(isPresented: $choosing) {
            if let track {
                RehearsalPicker(track: track, selection: start, hidden: hidden) { start = $0 }
            }
        }
        .rehearsalCover(item: $run) { session in
            RehearsalPlayer(run: session)
                .onDisappear {
                    resume = session.finished ? nil : session.index
                    start = resume ?? 0
                    hidden = session.hidden
                    automatic = session.automatic
                }
        }
        .task(id: preparing) {
            guard !preparing else { return }
            checking = true
            let clips = try? await VoiceGeneration().cached(file, breakdown: script,
                preferences: script.voicePreferences ?? VoicePreferences(), scene: nil)
            guard !Task.isCancelled else { return }
            let book = RehearsalTrack(script: script, clips: clips ?? [])
            needsVoices = clips == nil
            track = book
            if !loadedSettings {
                let mark = await RehearsalJournal.shared.load(file, role: book.role)
                resume = book.resume(mark)
                start = resume ?? 0
                hidden = mark?.hidden ?? false
                automatic = mark?.automatic ?? true
                loadedSettings = true
            }
            checking = false
        }
    }

    private func location(_ cue: RehearsalTrack.Cue) -> String {
        "\(cue.title) · Line \(cue.number)"
    }

    private func option(_ title: String, detail: String?, selected: Bool, opensList: Bool = false,
                        action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                    .font(.title2).foregroundStyle(Color.stage)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.custom("Inter-Regular_Medium", size: 18, relativeTo: .headline))
                    if let detail { Text(detail).font(.callout).foregroundStyle(Color.stage) }
                }
                Spacer(minLength: 0)
                if opensList { Image(systemName: "chevron.forward").font(.callout) }
            }
            .padding(.vertical, 14)
            .multilineTextAlignment(.leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func startRun(_ track: RehearsalTrack) {
        let code = access.trimmingCharacters(in: .whitespacesAndNewlines)
        run = RehearsalSession(file: file, track: track, start: start, hidden: hidden,
                               automatic: automatic, sound: RehearsalAudio(access: code.isEmpty ? nil : code))
    }
}

private extension View {
    @ViewBuilder func rehearsalCover<Content: View>(item: Binding<RehearsalSession?>,
                        @ViewBuilder content: @escaping (RehearsalSession) -> Content) -> some View {
        #if os(iOS)
        fullScreenCover(item: item, content: content)
        #else
        sheet(item: item, content: content)
        #endif
    }
}

struct RehearsalPicker: View {
    let track: RehearsalTrack
    let selection: Int
    let hidden: Bool
    let pick: (Int) -> Void
    @State private var query = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                ForEach(track.starts.indices, id: \.self) { index in
                    let start = track.starts[index]
                    let cue = track.cues[start]
                    let end = track.starts.indices.contains(index + 1) ? track.starts[index + 1] : track.cues.count
                    let shown = track.cues[start..<end].filter { matches($0) }
                    if !shown.isEmpty {
                        Section {
                            ForEach(shown) { item in
                                Button { pick(item.id); dismiss() } label: {
                                    HStack {
                                        VStack(alignment: .leading, spacing: 4) {
                                            Text("\(item.number)  /  \(item.line.speakers.joined(separator: " + "))")
                                                .reviewCaption()
                                            Text(hidden && item.mine ? "Your line" : item.line.text)
                                                .lineLimit(2).foregroundStyle(Color.ink)
                                                .scriptDirection(item.line.text, fallback: track.language)
                                        }
                                        Spacer()
                                        if item.id == selection { Image(systemName: "checkmark") }
                                    }
                                    .frame(minHeight: 44)
                                    .contentShape(Rectangle())
                                }
                            }
                            .listRowBackground(Color.paper)
                        } header: {
                            Button { pick(start); dismiss() } label: {
                                Label(cue.title, systemImage: "play.fill").frame(minHeight: 44)
                            }.accessibilityLabel("Start at \(cue.title)")
                        }
                    }
                }
            }
            .searchable(text: $query, prompt: "Scene, role or phrase")
            .scrollContentBackground(.hidden)
            .background(Color.paper.ignoresSafeArea())
            .navigationTitle("Choose a line")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        .tint(Color.stage)
        .preferredColorScheme(.light)
    }

    private func matches(_ cue: RehearsalTrack.Cue) -> Bool {
        query.isEmpty || cue.title.localizedCaseInsensitiveContains(query) ||
            cue.line.speakers.contains { $0.localizedCaseInsensitiveContains(query) } ||
            (!hidden || !cue.mine) && cue.line.text.localizedCaseInsensitiveContains(query)
    }
}

import AVFAudio
import QuickLook
import SwiftUI

struct ScriptReview: View {
    @Binding var script: Script
    let store: ScriptStore

    @Environment(\.dismiss) private var dismiss
    @State private var titleEdit = ScriptTitleEdit()
    @State private var breakdown: ScriptBreakdown?
    @State private var preview: URL?
    @State private var loading = true
    @State private var analyzing = false
    @State private var analysis: ScriptAnalysis?
    @State private var progress = ""
    @State private var issue: String?
    @State private var saveFailed = false
    @State private var accessCode = ""
    private let needsCode = Bundle.main.url(forResource: "AnalysisAccess", withExtension: "plist") == nil

    var body: some View {
        NavigationStack {
            Group {
                if let breakdown {
                    CastReview(file: script, access: $accessCode, script: Binding(get: { self.breakdown ?? breakdown }, set: save))
                } else if loading {
                    ProgressView()
                } else {
                    preparation
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.paper.ignoresSafeArea())
            .navigationTitle(script.title)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark") { dismiss() }
                }
                ToolbarItem(placement: .principal) {
                    Button { titleEdit.begin(script) } label: {
                        HStack(spacing: 6) {
                            Text(script.title)
                                .font(.headline)
                                .foregroundStyle(Color.ink)
                                .lineLimit(1)
                            Image(systemName: "pencil").font(.subheadline)
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .accessibilityLabel("Edit title, \(script.title)")
                }
                ToolbarItem(placement: .primaryAction) {
                    Button("View original", systemImage: "doc.text.magnifyingglass") { preview = script.url }
                }
            }
        }
        .tint(Color.stage)
        .foregroundStyle(Color.ink)
        .preferredColorScheme(.light)
        .quickLookPreview($preview)
        .scriptTitleEditor($titleEdit, store: store) { script = $0 }
        .alert("Changes couldn’t be saved", isPresented: $saveFailed) {
            Button("Try again") { if let breakdown { save(breakdown) } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Your original script is still in the library.")
        }
        .task {
            do { breakdown = try await store.breakdown(for: script) }
            catch { issue = "We couldn’t open the saved analysis. You can prepare this script again." }
            loading = false
        }
        .task(id: analyzing) {
            guard analyzing else { return }
            do {
                let access = needsCode ? accessCode.trimmingCharacters(in: .whitespacesAndNewlines) : nil
                let job = analysis ?? ScriptAnalysis(access: access)
                analysis = job
                let result = try await job.analyze(script) { progress = $0 }
                try Task.checkCancellation()
                analysis = nil
                save(result)
            } catch {
                guard !Task.isCancelled else { return }
                issue = error.localizedDescription
            }
            analyzing = false
        }
    }

    private func save(_ result: ScriptBreakdown) {
        breakdown = result
        Task {
            do { try await store.save(result, for: script) }
            catch { saveFailed = true }
        }
    }

    private var preparation: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                ManualDrawing(figure: .analyze)
                    .frame(width: 108, height: 90)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 24)
                Text(analyzing ? "Reading your script" : "Find the cast and scenes")
                    .reviewHeading()
                if analyzing {
                    HStack(spacing: 14) {
                        ProgressView()
                        Text(progress).font(.body)
                    }
                    Button("Cancel analysis") { analyzing = false }
                        .frame(minHeight: 44)
                } else {
                    Text(script.format == "PDF"
                         ? "Rerun sends each PDF page and its draft lines to OpenAI through Cloudflare to check the words and speakers. Some pages are sent as images. You decide which changes to make."
                         : "Rerun reads clear speaker cues on this device. It sends passages that need analysis to OpenAI through Cloudflare.")
                        .font(.custom("Inter-Regular", size: 17, relativeTo: .body))
                        .lineSpacing(4)
                    Text("Only continue if you have permission to share the script. Your script and edits are saved on this device.")
                        .font(.subheadline)
                    if needsCode {
                        SecureField("Private beta access code", text: $accessCode)
                            .textFieldStyle(.roundedBorder)
                            .onChange(of: accessCode) { analysis = nil }
                    }
                    if let issue {
                        Label(issue, systemImage: "exclamationmark.circle")
                            .font(.callout)
                            .foregroundStyle(.red)
                    }
                    ReviewButton(title: issue == nil ? "Analyze script" : "Try analysis again") {
                        issue = nil
                        progress = "Reading your script…"
                        analyzing = true
                    }
                    .disabled(needsCode && accessCode.isEmpty)
                    Button("View original") { preview = script.url }
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
            }
            .frame(maxWidth: 580)
            .padding(24)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
    }
}

private struct CastReview: View {
    let file: Script
    @Binding var access: String
    @Binding var script: ScriptBreakdown
    @State private var renaming: String?
    @State private var newName = ""
    @State private var showingScenes = false
    @State private var rehearsal = false

    var body: some View {
        let cast = script.cast
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text("\(cast.count) \(cast.count == 1 ? "ROLE" : "ROLES")  /  \(script.scenes.count) \(script.scenes.count == 1 ? "SCENE" : "SCENES")")
                    .reviewCaption()
                if let code = script.languageCode, let language = Locale.current.localizedString(forIdentifier: code) {
                    Label(language, systemImage: "globe")
                        .font(.subheadline)
                        .padding(.top, 8)
                }
                if let review = script.pdfReview {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("\(review.pageCount) PDF \(review.pageCount == 1 ? "page" : "pages") checked")
                            .font(.subheadline)
                        if !review.findings.isEmpty {
                            NavigationLink {
                                PDFCheckList(original: file.url, script: $script)
                            } label: {
                                HStack {
                                    Label("Review \(review.findings.count) possible \(review.findings.count == 1 ? "difference" : "differences")",
                                          systemImage: "doc.text.magnifyingglass")
                                    Spacer()
                                    Image(systemName: "chevron.forward")
                                }
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                            }
                            .foregroundStyle(Color.stage)
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.top, 10)
                }
                Text("Who are you playing?")
                    .reviewHeading()
                    .padding(.vertical, 16)
                Text("Choose a role to highlight your lines. Use the pencil to rename or merge characters.")
                    .font(.custom("Inter-Regular", size: 16, relativeTo: .body))
                    .lineSpacing(3)
                    .padding(.bottom, 24)
                if script.scenes.contains(where: { $0.reviewCount > 0 }) {
                    Label("Some lines need a check. Choose your role to review them by scene.", systemImage: "exclamationmark.circle")
                        .font(.callout)
                        .padding(.bottom, 16)
                }
                if !script.scannedPages.isEmpty {
                    Label("Check transcribed pages against the original. You can edit the text in each scene.", systemImage: "doc.viewfinder")
                        .font(.callout)
                        .padding(.bottom, 20)
                }
                ForEach(cast, id: \.name) { member in
                    Divider()
                    HStack(spacing: 8) {
                        let selected = member.name == script.role
                        Button {
                            script.role = member.name
                        } label: {
                            HStack(spacing: 14) {
                                Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                                    .foregroundStyle(Color.stage)
                                    .font(.title2)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(member.name)
                                        .font(.custom("Inter-Regular_Medium", size: 19, relativeTo: .headline))
                                    Text(member.count == 1 ? "1 line" : "\(member.count) lines")
                                        .font(.subheadline)
                                        .foregroundStyle(Color.ink.opacity(0.7))
                                }
                                Spacer(minLength: 0)
                            }
                            .multilineTextAlignment(.leading)
                            .padding(.vertical, 16)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                        Button {
                            newName = member.name
                            renaming = member.name
                        } label: {
                            Image(systemName: "pencil")
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Rename \(member.name)")
                    }
                    .scriptDirection(member.name, fallback: script.languageCode)
                }
                Divider()
            }
            .frame(maxWidth: 580, alignment: .leading)
            .padding(24)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .sensoryFeedback(.selection, trigger: script.role)
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 4) {
                if script.role != nil {
                    Button("Review scenes") { showingScenes = true }
                        .frame(minHeight: 44)
                }
                ReviewButton(title: "Rehearse") { rehearsal = true }
                    .disabled(script.role == nil)
            }
                .frame(maxWidth: 580)
                .padding(.horizontal, 24)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity)
                .background(Color.paper)
        }
        .alert("Rename character", isPresented: Binding(
            get: { renaming != nil }, set: { if !$0 { renaming = nil } }
        ), presenting: renaming) { old in
            TextField("Character name", text: $newName)
            Button("Save") {
                script.rename(old, to: cleanName)
            }
            .disabled(cleanName.isEmpty)
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("This changes every scene. Enter another character’s name to combine their lines.")
        }
        .navigationDestination(isPresented: $rehearsal) {
            RehearsalSetup(file: file, script: $script, access: $access)
        }
        .navigationDestination(isPresented: $showingScenes) {
            SceneList(file: file, access: $access, script: $script)
        }
    }

    private var cleanName: String {
        newName.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    }
}

private struct SceneList: View {
    let file: Script
    @Binding var access: String
    @State private var rehearsal = false
    @Binding var script: ScriptBreakdown

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                Text("YOUR ROLE  /  \(script.role ?? "UNASSIGNED")").reviewCaption().padding(.bottom, 20)
                ForEach(script.scenes.indices, id: \.self) { index in
                    let scene = script.scenes[index]
                    let count = scene.count(for: script.role ?? "")
                    Divider()
                    NavigationLink {
                        SceneReader(file: file, access: $access, script: $script, index: index)
                    } label: {
                        HStack(spacing: 16) {
                            Text(String(format: "%02d", index + 1)).reviewCaption()
                            VStack(alignment: .leading, spacing: 6) {
                                Text(scene.title)
                                    .font(.custom("Inter-Regular_Medium", size: 19, relativeTo: .headline))
                                Text(count == 0 ? "No lines for you" : count == 1 ? "1 line for you" : "\(count) lines for you")
                                    .font(.subheadline)
                                    .foregroundStyle(count == 0 ? Color.secondary : Color.stage)
                                if scene.reviewCount > 0 {
                                    Label("\(scene.reviewCount) to check", systemImage: "exclamationmark.circle")
                                        .font(.subheadline)
                                }
                            }
                            Spacer()
                            Image(systemName: "chevron.forward").font(.callout)
                        }
                        .multilineTextAlignment(.leading)
                        .padding(.vertical, 18)
                        .contentShape(Rectangle())
                        .scriptDirection(scene.title, fallback: script.languageCode)
                    }
                    .buttonStyle(.plain)
                }
            }
            .frame(maxWidth: 580)
            .padding(24)
            .frame(maxWidth: .infinity)
        }
        .background(Color.paper.ignoresSafeArea())
        .navigationTitle("Scenes")
        .safeAreaInset(edge: .bottom) {
            ReviewButton(title: "Rehearse") { rehearsal = true }
                .disabled(script.role == nil)
                .frame(maxWidth: 580)
                .padding(.horizontal, 24)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity)
                .background(Color.paper)
        }
        .navigationDestination(isPresented: $rehearsal) {
            RehearsalSetup(file: file, script: $script, access: $access)
        }
    }
}

private struct VoiceLookup: Equatable {
    let scene: ScriptBreakdown.Scene
    let role: String?
    let preferences: VoicePreferences?
    let preparing: Bool
}

private struct SceneReader: View {
    let file: Script
    @Binding var access: String
    @State private var preparing = false
    @State private var clips: [Int: [VoiceClip]] = [:]
    @State private var playing: Int?
    @State private var playbackFailed = false
    @State private var checking = true
    @Binding var script: ScriptBreakdown
    let index: Int
    @State private var addingRoleTo: Int?
    @State private var name = ""
    @State private var editingRow: Int?
    @State private var editedText = ""
    @State private var onlyFlagged = false

    var body: some View {
        let scene = script.scenes[index]
        let cast = script.cast
        let lookup = VoiceLookup(scene: scene, role: script.role, preferences: script.voicePreferences,
                                 preparing: preparing)
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 22) {
                Text(scene.title).reviewHeading()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .scriptDirection(scene.title, fallback: script.languageCode)
                Text("Tap a speaker or direction to make corrections.").font(.callout)
                if !checking && script.role != nil {
                    if clips.isEmpty {
                        Button("Prepare voices for the full script", systemImage: "waveform") { preparing = true }
                            .frame(minHeight: 44)
                    } else {
                        Label("Voices saved on this device", systemImage: "checkmark.circle")
                            .font(.callout)
                    }
                }
                if scene.reviewCount > 0 {
                    Toggle("Only show lines to check (\(scene.reviewCount))", isOn: $onlyFlagged)
                        .font(.callout)
                }
                Divider()
                let filtered = onlyFlagged && scene.reviewCount > 0
                ForEach(scene.lines.indices.filter { !filtered || scene.lines[$0].needsReview == true }, id: \.self) { row in
                    let line = scene.lines[row]
                    let mine = line.speakers.contains(script.role ?? "")
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            speakerMenu(row: row, line: line, cast: cast)
                            Spacer()
                            if clips[row] != nil {
                                Button {
                                    playing = playing == row ? nil : row
                                } label: {
                                    Image(systemName: playing == row ? "stop.fill" : "play.fill")
                                        .frame(width: 44, height: 44)
                                        .foregroundStyle(Color.stage)
                                }
                                .accessibilityLabel(playing == row ? "Stop audio" : "Play line")
                                .buttonStyle(.plain)
                            }
                        }
                        Text(line.text)
                            .font(.custom(mine ? "Inter-Regular_Medium" : "Inter-Regular", size: line.speaker == nil ? 17 : 20, relativeTo: .body))
                            .italic(line.speaker == nil)
                            .lineSpacing(5)
                            .fixedSize(horizontal: false, vertical: true)
                        if line.needsReview == true {
                            Button {
                                script.scenes[index].lines[row].needsReview = nil
                            } label: {
                                Label("Confirm assignment", systemImage: "checkmark.circle")
                                    .font(.callout)
                                    .frame(minHeight: 44)
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                    .foregroundStyle(mine ? Color.stage : Color.ink.opacity(line.speaker == nil ? 0.7 : 1))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, 14)
                    .overlay(alignment: .leading) {
                        if mine { Rectangle().fill(Color.stage).frame(width: 3) }
                    }
                    .scriptDirection(line.text, fallback: script.languageCode)
                }
            }
            .frame(maxWidth: 580, alignment: .leading)
            .padding(24)
            .frame(maxWidth: .infinity)
        }
        .background(Color.paper.ignoresSafeArea())
        .navigationTitle("Scene \(index + 1)")
        .sheet(isPresented: $preparing) {
            VoiceSetup(file: file, script: $script, access: $access)
        }
        .task(id: lookup) {
            playing = nil
            clips = [:]
            checking = true
            guard !preparing else { return }
            if let preferences = script.voicePreferences,
               let saved = try? await VoiceGeneration().cached(file, breakdown: script,
                                                               preferences: preferences, scene: index) {
                guard !Task.isCancelled else { return }
                clips = Dictionary(grouping: saved, by: \.line)
            }
            checking = false
        }
        .task(id: playing) {
            guard let row = playing, let parts = clips[row] else { return }
            do {
                for part in parts {
                    try Task.checkCancellation()
                    let audio = try AVAudioPlayer(contentsOf: part.url)
                    defer { audio.stop() }
                    guard audio.play() else { throw VoiceIssue.invalid }
                    while audio.isPlaying { try await Task.sleep(for: .milliseconds(80)) }
                }
            } catch {
                if !Task.isCancelled { playbackFailed = true }
            }
            if !Task.isCancelled { playing = nil }
        }
        .onDisappear { playing = nil }
        .alert("Couldn’t play this line", isPresented: $playbackFailed) {
            Button("Close", role: .cancel) {}
        }
        .sheet(isPresented: Binding(get: { editingRow != nil }, set: { if !$0 { editingRow = nil } })) {
            NavigationStack {
                TextEditor(text: $editedText)
                    .scriptDirection(editedText, fallback: script.languageCode)
                    .font(.custom("Inter-Regular", size: 20, relativeTo: .body))
                    .padding()
                    .scrollContentBackground(.hidden)
                    .background(Color.paper)
                    .navigationTitle("Edit text")
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Cancel") { editingRow = nil }
                        }
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Save") {
                                if let editingRow {
                                    script.scenes[index].lines[editingRow].text = editedText
                                }
                                editingRow = nil
                            }
                            .disabled(editedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                    }
            }
        }
        .alert("New character", isPresented: Binding(
            get: { addingRoleTo != nil }, set: { if !$0 { addingRoleTo = nil } }
        ), presenting: addingRoleTo) { row in
            TextField("Character name", text: $name)
            Button("Save") { assign(row, to: name.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()) }
                .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            Button("Cancel", role: .cancel) {}
        }
    }

    private func speakerMenu(row: Int, line: ScriptBreakdown.Line, cast: [(name: String, count: Int)]) -> some View {
        Menu {
            Button("Edit text…", systemImage: "pencil") {
                editedText = line.text
                editingRow = row
            }
            Divider()
            ForEach(cast, id: \.name) { member in
                Button(member.name) { assign(row, to: member.name) }
            }
            Button("New character…") {
                name = ""
                addingRoleTo = row
            }
            Button("Stage direction") { assign(row, to: nil) }
        } label: {
            HStack(spacing: 6) {
                Text(line.speakers.isEmpty ? "DIRECTION" : line.speakers.joined(separator: " + "))
                Image(systemName: "chevron.down").font(.caption2)
            }
            .font(.system(.footnote, design: .monospaced, weight: .semibold))
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func assign(_ row: Int, to role: String?) {
        var copy = script
        copy.scenes[index].lines[row].assign(role.map { [$0] } ?? [])
        if !copy.cast.contains(where: { $0.name == copy.role }) { copy.role = nil }
        script = copy
    }
}

extension View {
    func scriptDirection(_ text: String, fallback: String?) -> some View {
        let rtl = ScriptLanguage.rightToLeft(text, fallback: fallback)
        return environment(\.layoutDirection, rtl ? .rightToLeft : .leftToRight)
    }
}

extension Text {
    func reviewHeading() -> some View {
        self.font(.custom("Inter-Regular_Medium", size: 32, relativeTo: .largeTitle))
            .tracking(-0.9)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
    }

    func reviewCaption() -> some View {
        self.font(.system(.caption, design: .monospaced, weight: .medium))
            .tracking(1)
            .foregroundStyle(Color.stage)
    }
}

struct ReviewButton: View {
    @Environment(\.isEnabled) private var enabled
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack {
                Text(title)
                Spacer()
                Image(systemName: "arrow.right")
            }
            .font(.custom("Inter-Regular_Medium", size: 18, relativeTo: .headline))
            .padding(.horizontal, 20)
            .padding(.vertical, 16)
            .foregroundStyle(Color.paper)
            .background(enabled ? Color.stage : Color.ink.opacity(0.42), in: .rect(cornerRadius: 8))
        }
        .buttonStyle(.plain)
    }
}

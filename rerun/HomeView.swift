import SwiftUI

struct HomeView: View {
    private enum HomeTab: Hashable { case scripts, profile }
    // Reuse the saved IDs so existing favorites become pins on upgrade.
    private static let pinsKey = "favoriteScripts"

    let profile: RehearsalProfile

    @State private var selectedTab = HomeTab.scripts
    @State private var store = ScriptStore()
    @State private var titleEdit = ScriptTitleEdit()
    @State private var scripts: [Script] = []
    @State private var pinned = Set(UserDefaults.standard.stringArray(forKey: HomeView.pinsKey) ?? [])
    @State private var loaded = false
    @State private var targeted = false
    @State private var pickingFiles = false
    @State private var activeImports = 0
    @State private var openedScript: Script?
    @State private var pendingRemoval: Script?
    @State private var errorMessage: String?

    var body: some View {
        TabView(selection: $selectedTab) {
            Tab("Scripts", systemImage: "doc.on.doc", value: HomeTab.scripts) {
                library
                    .dropDestination(for: ScriptImport.self) { files, _ in
                        guard !files.isEmpty else { return false }
                        Task { await add(files) }
                        return true
                    } isTargeted: { active in
                        targeted = active
                    }
            }
            Tab("Profile", systemImage: "person", value: HomeTab.profile) {
                ProfilePage(profile: profile)
            }
        }
        .sensoryFeedback(.selection, trigger: selectedTab)
        .tint(Color.stage)
        .preferredColorScheme(.light)
        .task { await load() }
        .onChange(of: pinned) {
            UserDefaults.standard.set(Array(pinned), forKey: Self.pinsKey)
        }
        .fileImporter(isPresented: $pickingFiles, allowedContentTypes: Script.formats, allowsMultipleSelection: true) { result in
            switch result {
            case .success(let files): Task { await add(files.map(ScriptImport.init(selected:))) }
            case .failure(let error): errorMessage = error.localizedDescription
            }
        }
        .sheet(item: $openedScript) { script in
            ScriptReview(script: Binding(
                get: { scripts.first { $0.id == script.id } ?? script },
                set: updateTitle
            ), store: store)
        }
        .scriptTitleEditor($titleEdit, store: store, onSave: updateTitle)
        .alert("Delete script?", isPresented: .init(
            get: { pendingRemoval != nil },
            set: { if !$0 { pendingRemoval = nil } }
        ), presenting: pendingRemoval) { script in
            Button("Delete", role: .destructive) { Task { await remove(script) } }
            Button("Cancel", role: .cancel) {}
        } message: { script in
            Text("This deletes “\(script.title)” and its edits, recordings and rehearsal progress from Rerun. Your original file stays in Files.")
        }
        .alert("Script library", isPresented: .init(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )) {} message: {
            Text(errorMessage ?? "")
        }
    }

    private func updateTitle(_ renamed: Script) {
        guard let index = scripts.firstIndex(where: { $0.id == renamed.id }) else { return }
        scripts[index] = renamed
    }

    private func load() async {
        do {
            scripts = try await store.list()
        } catch {
            errorMessage = "Couldn’t load your scripts. \(error.localizedDescription)"
        }
        loaded = true
    }

    private var library: some View {
        ScriptList(
            scripts: scripts,
            loaded: loaded,
            targeted: targeted,
            importing: activeImports > 0,
            pinned: $pinned,
            pickFiles: { pickingFiles = true },
            sample: {
                if let url = Bundle.main.url(forResource: "The Last Train", withExtension: "txt") {
                    Task { await add([ScriptImport(selected: url)]) }
                }
            },
            open: { openedScript = $0 },
            rename: { titleEdit.begin($0) },
            requestDeletion: { pendingRemoval = $0 }
        )
    }

    private func add(_ files: [ScriptImport]) async {
        activeImports += 1
        defer { activeImports -= 1 }
        var failures: [String] = []
        for file in files {
            do {
                let script = try await store.importFile(file)
                scripts.insert(script, at: 0)
                if files.count == 1 { openedScript = script }
            } catch {
                failures.append("\(file.url.lastPathComponent) — \(error.localizedDescription)")
            }
        }
        if !failures.isEmpty {
            errorMessage = "Couldn’t import the following files.\n\n" + failures.joined(separator: "\n")
        }
    }

    private func remove(_ script: Script) async {
        do {
            try await store.remove(script)
            scripts.removeAll { $0.id == script.id }
            pinned.remove(script.id)
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

private struct RerunLogoButton: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var turns = 0

    var body: some View {
        Button {
            turns += 1
        } label: {
            Image(systemName: "backward.fill")
                .font(.system(size: 24))
                .foregroundStyle(Color.stage)
                .rotationEffect(.degrees(Double(turns) * 360))
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.38), value: turns)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Rerun")
        .sensoryFeedback(.impact(weight: .light), trigger: turns)
    }
}

private struct HomeHeader: View {
    let title: String

    var body: some View {
        HStack {
            RerunLogoButton()
                .padding(.leading, -6)
            Spacer(minLength: 12)
            Text(title)
                .font(.custom("Inter-Regular_Medium", size: 30, relativeTo: .title))
                .tracking(-0.8)
                .multilineTextAlignment(.trailing)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
        }
        .frame(minHeight: 60)
    }
}

private struct HomePage<Content: View>: View {
    let title: String
    @ViewBuilder var content: () -> Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HomeHeader(title: title)
                    .padding(.bottom, 28)
                content()
            }
            .foregroundStyle(Color.ink)
            .padding(.horizontal, 24)
            .padding(.bottom, 28)
            .frame(maxWidth: 680, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .background(Color.paper.ignoresSafeArea())
    }
}

private struct ScriptList: View {
    let scripts: [Script]
    let loaded: Bool
    let targeted: Bool
    let importing: Bool
    @Binding var pinned: Set<String>
    let pickFiles: () -> Void
    let sample: () -> Void
    let open: (Script) -> Void
    let rename: (Script) -> Void
    let requestDeletion: (Script) -> Void

    @State private var alphabetical = false

    private var sortedScripts: [Script] {
        scripts.sorted { lhs, rhs in
            let leftPinned = pinned.contains(lhs.id)
            if leftPinned != pinned.contains(rhs.id) { return leftPinned }
            if alphabetical { return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending }
            return lhs.imported > rhs.imported
        }
    }

    var body: some View {
        if !loaded || scripts.isEmpty {
            HomePage(title: "Scripts") {
                if !loaded {
                    ProgressView().frame(maxWidth: .infinity)
                } else {
                    ImportZone(targeted: targeted, pickFiles: pickFiles)
                        .disabled(importing)
                    if importing {
                        ProgressView("Importing…")
                            .frame(maxWidth: .infinity)
                            .padding(.top, 16)
                    }
                    sampleButton
                }
            }
        } else {
            libraryRows
                .safeAreaInset(edge: .bottom, alignment: .trailing, spacing: 0) {
                    importButton
                        .padding(.trailing, 24)
                        .padding(.bottom, 16)
                }
                .frame(maxWidth: 680)
                .frame(maxWidth: .infinity)
                .background(Color.paper.ignoresSafeArea())
        }
    }

    private var listHeader: some View {
        VStack(spacing: 0) {
            HomeHeader(title: "Scripts")
            sortBar
                .padding(.top, 12)
                .padding(.bottom, 6)
        }
        .foregroundStyle(Color.ink)
    }

    private var showSample: Bool {
        !importing && !scripts.contains { $0.id == "The Last Train.txt" }
    }

    @ViewBuilder private var libraryRows: some View {
        #if os(iOS)
        ScriptTable(scripts: sortedScripts, pinned: pinned, alphabetical: alphabetical,
                    showSample: showSample, header: listHeader, sample: sampleButton,
                    row: row, pin: togglePin, delete: requestDeletion)
        #else
        List {
            listHeader
            ForEach(sortedScripts) { script in
                row(script, pinned.contains(script.id))
                    .swipeActions(allowsFullSwipe: false) {
                        Button("Delete", systemImage: "trash") { requestDeletion(script) }.tint(.red)
                        pinButton(script, pinned.contains(script.id)).tint(.orange)
                    }
            }
            sampleButton
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        #endif
    }

    @ViewBuilder private var sampleButton: some View {
        if showSample {
            Button("Try a sample script", systemImage: "text.book.closed", action: sample)
                .font(.callout)
                .foregroundStyle(Color.stage)
                .frame(maxWidth: .infinity, minHeight: 44)
                .padding(.top, 12)
        }
    }

    private var sortBar: some View {
        Menu {
            Picker("Sort by", selection: $alphabetical) {
                Text("Recently added").tag(false)
                Text("Name").tag(true)
            }
        } label: {
            HStack {
                Text(alphabetical ? "Name" : "Newest")
                Image(systemName: "chevron.down")
            }
            .font(.subheadline)
            .foregroundStyle(Color.stage)
            .frame(minHeight: 44)
        }
        .fixedSize(horizontal: true, vertical: false)
        .frame(maxWidth: .infinity, alignment: .trailing)
    }

    @ViewBuilder private var importButton: some View {
        if importing {
            ProgressView()
                .frame(width: 56, height: 56)
                .accessibilityLabel("Importing scripts")
        } else {
            Button(action: pickFiles) {
                Label("Import scripts", systemImage: "plus")
                    .labelStyle(.iconOnly)
                    .font(.title2.weight(.medium))
                    .foregroundStyle(Color.paper)
            }
            .buttonStyle(.glassProminent)
            .buttonBorderShape(.circle)
            .controlSize(.extraLarge)
        }
    }

    private func togglePin(_ script: Script) {
        if pinned.contains(script.id) { pinned.remove(script.id) }
        else { pinned.insert(script.id) }
    }

    private func pinButton(_ script: Script, _ isPinned: Bool) -> some View {
        Button(isPinned ? "Unpin" : "Pin", systemImage: isPinned ? "pin.slash" : "pin") {
            togglePin(script)
        }
    }

    private func row(_ script: Script, _ isPinned: Bool) -> some View {
        Button { open(script) } label: {
            VStack(alignment: .leading, spacing: 6) {
                Text(script.title)
                    .font(.custom("Inter-Regular_Medium", size: 20, relativeTo: .headline))
                    .lineLimit(2)
                    .truncationMode(.middle)
                HStack(spacing: 10) {
                    Text("\(script.format) · \(script.imported.formatted(date: .abbreviated, time: .omitted))")
                        .foregroundStyle(Color.ink.opacity(0.7))
                    Text("Pinned")
                        .fontWeight(.medium)
                        .foregroundStyle(Color.stage)
                        .opacity(isPinned ? 1 : 0)
                        .accessibilityHidden(!isPinned)
                }
                .font(.system(.footnote, design: .monospaced))
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 18)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(Color.ink)
        .accessibilityHint("Opens the cast and scenes")
        .contextMenu {
            pinButton(script, isPinned)
            Button("Edit title", systemImage: "pencil") { rename(script) }
            ShareLink(item: script.url)
            Button("Delete from Rerun", systemImage: "trash", role: .destructive) { requestDeletion(script) }
        }
    }
}

private struct ImportZone: View {
    let targeted: Bool
    let pickFiles: () -> Void

    var body: some View {
        Button(action: pickFiles) {
            VStack(spacing: 20) {
                ManualDrawing(figure: .upload)
                    .frame(width: 108, height: 92)
                Text("Your scripts will appear here once you import them.")
                    .font(.custom("Inter-Regular", size: 18, relativeTo: .body))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 260)
                Label("Import scripts", systemImage: "plus")
                    .font(.custom("Inter-Regular_Medium", size: 17, relativeTo: .headline))
                    .padding(.horizontal, 24)
                    .padding(.vertical, 14)
                    .foregroundStyle(Color.paper)
                    .background(Color.stage, in: Capsule())
                    .padding(.top, 4)
                Text("PDF · TXT · RTF")
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(Color.ink.opacity(0.7))
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 44)
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
            .background(Color.stage.opacity(targeted ? 0.09 : 0), in: .rect(cornerRadius: 24))
            .overlay {
                RoundedRectangle(cornerRadius: 24)
                    .stroke(Color.stage.opacity(targeted ? 1 : 0.5), style: StrokeStyle(lineWidth: 1.5, dash: [6, 6]))
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Import scripts")
        .accessibilityHint("Choose PDF, TXT or RTF files.")
    }
}

private struct ProfilePage: View {
    let profile: RehearsalProfile

    var body: some View {
        HomePage(title: "Hi \(profile.name)!") {
            VStack(alignment: .leading, spacing: 16) {
                if let project = profile.project {
                    section("REHEARSING FOR")
                    Text(project.rawValue)
                }
                section("GOALS").padding(.top, 16)
                ForEach(RehearsalProfile.Goal.allCases.filter(profile.goals.contains), id: \.self) { goal in
                    Text(goal.rawValue)
                }
            }
            .font(.custom("Inter-Regular_Medium", size: 20, relativeTo: .body))
        }
    }

    private func section(_ name: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Divider()
            Text(name)
                .font(.system(.caption, design: .monospaced, weight: .medium))
                .tracking(1)
                .foregroundStyle(Color.stage)
        }
        .accessibilityAddTraits(.isHeader)
    }
}

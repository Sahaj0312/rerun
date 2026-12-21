import SwiftUI

struct ScriptTitleEdit {
    private(set) var script: Script?
    var draft = ""
    var presented = false
    var failed = false

    var trimmed: String { draft.trimmingCharacters(in: .whitespacesAndNewlines) }

    mutating func begin(_ script: Script) {
        self.script = script
        draft = script.title
        presented = true
    }
}

extension View {
    func scriptTitleEditor(_ edit: Binding<ScriptTitleEdit>, store: ScriptStore,
                           onSave: @escaping @MainActor (Script) -> Void) -> some View {
        self.alert("Edit script title", isPresented: edit.presented) {
            TextField("Script title", text: edit.draft)
            Button("Save") {
                guard let script = edit.wrappedValue.script else { return }
                let title = edit.wrappedValue.trimmed
                guard !title.isEmpty, title != script.title else { return }
                Task { @MainActor in
                    do { onSave(try await store.rename(script, to: title)) }
                    catch { edit.wrappedValue.failed = true }
                }
            }
            .keyboardShortcut(.defaultAction)
            .disabled(edit.wrappedValue.trimmed.isEmpty)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This changes the title in Rerun. The original file keeps its name.")
        }
        .alert("Couldn’t save the title", isPresented: edit.failed) {
            Button("Edit again") { edit.wrappedValue.presented = true }
            Button("Cancel", role: .cancel) {}
        }
    }
}

import PDFKit
import SwiftUI

private extension PDFReview.Kind {
    var label: String {
        switch self {
        case .text: "Wording"
        case .speaker: "Speaker"
        case .direction: "Stage direction"
        case .scene: "Scene"
        case .missing: "Missing line"
        case .duplicate: "Repeated line"
        case .order: "Reading order"
        case .unclear: "Unclear passage"
        }
    }
}

struct PDFCheckList: View {
    let original: URL
    @Binding var script: ScriptBreakdown

    var body: some View {
        let findings = script.pdfReview?.findings ?? []
        List(findings) { item in
            NavigationLink {
                PDFComparison(original: original, script: $script, item: item)
            } label: {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Page \(item.page)  /  \(item.kind.label)").font(.headline)
                    Text(item.suggestion).lineLimit(2).foregroundStyle(.secondary)
                }
                .padding(.vertical, 6)
            }
            .listRowBackground(Color.paper)
        }
        .overlay {
            if findings.isEmpty {
                ContentUnavailableView("Review complete", systemImage: "checkmark.circle")
            }
        }
        .scrollContentBackground(.hidden)
        .background(Color.paper)
        .navigationTitle("Check against PDF")
    }
}

private struct PDFComparison: View {
    let original: URL
    @Binding var script: ScriptBreakdown
    let item: PDFReview.Finding
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var names = ""
    @State private var confirmRemoval = false

    private var scene: ScriptBreakdown.Scene { script.scenes[item.scene] }
    private var line: ScriptBreakdown.Line? {
        scene.lines.indices.contains(item.line) ? scene.lines[item.line] : nil
    }
    private var inserting: Bool { item.kind == .missing }
    private var titleEdit: Bool { item.kind == .scene && !item.pageWide }
    private var canEdit: Bool { inserting || (!item.pageWide && line != nil) }
    private var trimmed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                PagePreview(url: original, number: item.page)
                    .frame(height: 330)
                    .clipShape(.rect(cornerRadius: 8))
                    .accessibilityLabel("Original PDF page \(item.page)")
                if let line, !item.pageWide || inserting {
                    let speaker = line.speakers.isEmpty ? "Stage direction" : line.speakers.joined(separator: ", ")
                    Text(inserting ? "Insert after \(speaker)" : "Your draft · \(speaker)").font(.headline)
                    Text(line.text).textSelection(.enabled)
                }
                Text("Suggested check · \(item.kind.label)").font(.headline).foregroundStyle(Color.stage)
                Text(item.suggestion).textSelection(.enabled)
                if canEdit {
                    Divider()
                    if item.kind == .order {
                        ForEach([-1, 1], id: \.self) { offset in
                            let target = item.line + offset
                            if scene.lines.indices.contains(target) {
                                let neighbor = scene.lines[target]
                                Button {
                                    finish(.move(offset))
                                } label: {
                                    VStack(alignment: .leading) {
                                        Text(offset < 0 ? "Move before this line" : "Move after this line")
                                        Text(neighbor.text).lineLimit(2).foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                    }
                    if titleEdit {
                        Text("Scene title").font(.headline)
                    } else {
                        if item.partial && !inserting {
                            Text("The editor shows the whole line. Keep any words that continue on another page.")
                                .font(.callout)
                        }
                        if !names.isEmpty {
                            Button("Mark as stage direction") { names = "" }
                        }
                        TextField("Speaker", text: $names)
                            .textFieldStyle(.roundedBorder)
                        Text("Separate shared roles with commas. Leave blank for a stage direction.")
                            .font(.caption)
                    }
                    TextField(titleEdit ? "Title" : "Line", text: $text, axis: .vertical)
                        .lineLimit(2...14)
                        .textFieldStyle(.roundedBorder)
                    Button(inserting ? "Add line" : "Save correction") { saveEdit() }
                        .buttonStyle(.borderedProminent)
                        .disabled(trimmed.isEmpty)
                    if item.kind == .duplicate && !item.partial {
                        Button("Remove repeated line", role: .destructive) { confirmRemoval = true }
                    }
                }
                Button("Keep draft") { finish(.keep) }.frame(minHeight: 44)
            }
            .frame(maxWidth: 580, alignment: .leading)
            .padding(20)
            .frame(maxWidth: .infinity)
        }
        .background(Color.paper)
        .navigationTitle("Page \(item.page)")
        .task(id: item.id) {
            text = titleEdit ? scene.title : inserting ? "" : line?.text ?? ""
            names = inserting ? "" : line?.speakers.joined(separator: ", ") ?? ""
        }
        .confirmationDialog("Remove this line from your rehearsal?", isPresented: $confirmRemoval) {
            Button("Remove line", role: .destructive) { finish(.remove) }
        }
    }

    private func saveEdit() {
        if titleEdit { finish(.title(trimmed)); return }
        var edited = ScriptBreakdown.Line(text: trimmed)
        let speakers = names.components(separatedBy: ",").map {
            $0.trimmingCharacters(in: .whitespacesAndNewlines)
        }.filter { !$0.isEmpty }
        if !inserting, let line, names == line.speakers.joined(separator: ", ") {
            edited.assign(line.speakers)
        } else {
            edited.assign(speakers)
        }
        finish(inserting ? .insert(edited) : .edit(edited))
    }

    private func finish(_ change: ScriptBreakdown.Resolution) {
        script.resolve(item, as: change)
        dismiss()
    }
}

private struct PagePreview {
    let url: URL
    let number: Int

    func viewer() -> PDFView {
        let view = PDFView()
        view.displayMode = .singlePage
        view.autoScales = true
        view.document = PDFDocument(url: url)
        if let page = view.document?.page(at: number - 1) { view.go(to: page) }
        return view
    }
}

#if os(iOS)
extension PagePreview: UIViewRepresentable {
    func makeUIView(context: Context) -> PDFView { viewer() }
    func updateUIView(_ view: PDFView, context: Context) {}
}
#else
extension PagePreview: NSViewRepresentable {
    func makeNSView(context: Context) -> PDFView { viewer() }
    func updateNSView(_ view: PDFView, context: Context) {}
}
#endif

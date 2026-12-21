import Foundation
import PDFKit

// Explicit opt-in only. This uses the real analysis service and may incur charges.
@main struct LiveImport {
    static func main() async throws {
        guard CommandLine.arguments.count >= 4, CommandLine.arguments[1] == "--live" else {
            print("Expected --live output-directory input-file ...")
            return
        }
        let token = try PropertyListDecoder().decode([String:String].self,
            from: Data(contentsOf: URL(fileURLWithPath: "rerun/AnalysisAccess.plist")))["Access"]
        let output = URL(fileURLWithPath: CommandLine.arguments[2])
        let library = output.appending(component: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: library) }
        let store = ScriptStore(directory: library)
        _ = try await store.list()
        for path in CommandLine.arguments.dropFirst(3) {
            let url = URL(fileURLWithPath: path)
            let start = Date()
            let file = try await store.importFile(ScriptImport(selected: url))
            let analyzer = ScriptAnalysis(access: token)
            let result = try await analyzer.analyze(file) { message in print(url.lastPathComponent, message) }
            try await store.save(result, for: file)
            guard let copy = try await ScriptStore(directory: library).breakdown(for: file) else {
                throw ImportIssue.unreadable
            }
            if file.format == "PDF" {
                guard let review = copy.pdfReview, review.pageCount == PDFDocument(url: url)?.pageCount else {
                    throw ImportIssue.unreadable
                }
                print(url.lastPathComponent, "checked", review.pageCount, "findings", review.findings.count)
            }
            print(url.lastPathComponent, "elapsed", Date().timeIntervalSince(start),
                  "scenes", copy.scenes.count, "roles", copy.cast.count)
            try JSONEncoder().encode(copy).write(to: output.appending(component: url.lastPathComponent + ".json"))
        }
    }
}

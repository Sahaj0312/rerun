// Run with swift tests/benchmarks/plays/VerifyPage.swift --live on macOS.
// All material is synthetic. One paid request per case.
import AppKit

guard CommandLine.arguments.dropFirst().first == "--live" else { exit(2) }
NSApplication.shared.setActivationPolicy(.prohibited)
let access = try PropertyListDecoder().decode([String: String].self,
    from: Data(contentsOf: URL(fileURLWithPath: "rerun/AnalysisAccess.plist")))["Access"]!
let view = NSTextView(frame: NSRect(x: 0, y: 0, width: 630, height: 820))
let source = """
ACTO I

ESCENA 1

LUCÍA: ¿Dónde está la llave?

MATEO: En la mesa.

[Se apaga la luz.]

LUCÍA: No la veo.

MATEO: Espera un momento.

ESCENA 2

LUCÍA: ¿La encontraste?

MATEO: Sí, aquí está.
"""
view.textStorage?.setAttributedString(NSAttributedString(string: source, attributes: [
    .font: NSFont.systemFont(ofSize: 20), .foregroundColor: NSColor.black
]))
let pdf = view.dataWithPDF(inside: view.bounds).base64EncodedString()
typealias Row = [String: Any]
let clean: [Row] = source.components(separatedBy: "\n\n").compactMap { text -> Row? in
    if text.hasPrefix("ACTO") || text.hasPrefix("ESCENA") { return nil }
    let parts = text.components(separatedBy: ": ")
    var row: Row = ["text": parts.last!, "speakers": Array(parts.dropLast()), "partial": false]
    if text.contains("Dónde") { row["scene"] = "ACTO I · ESCENA 1" }
    if text.contains("encontraste") { row["scene"] = "ACTO I · ESCENA 2" }
    return row
}
let probes: [(String, [Int], (inout [Row]) -> Void)] = [
    ("clean", [], { _ in }),
    ("negation", [4], { $0[3]["text"] = "La veo." }),
    ("speaker", [2], { $0[1]["speakers"] = ["LUCÍA"] }),
    ("direction", [3], { $0[2]["speakers"] = ["MATEO"] }),
    ("missing", [4], { $0.remove(at: 4) }),
    ("duplicate", [4,5], { $0.insert(clean[3], at: 4) }),
    ("order", [4,5], { $0.swapAt(3,4) }),
    ("scene", [6], { $0[5]["scene"] = "ACTO I · ESCENA 3" }),
    ("word", [2], { $0[1]["text"] = "En la casa." })
]
var failures = 0
for (name, targets, change) in probes {
    var rows = clean
    change(&rows)
    var request = URLRequest(url: URL(string: "https://rerun-analysis.sahaj0091.workers.dev/v1/verify")!)
    request.httpMethod = "POST"
    request.setValue("Bearer " + access, forHTTPHeaderField: "Authorization")
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.httpBody = try JSONSerialization.data(withJSONObject: ["pdf": pdf, "rows": rows])
    let (data, response) = try await URLSession.shared.data(for: request)
    guard (response as? HTTPURLResponse)?.statusCode == 200,
          let output = try JSONSerialization.jsonObject(with: data) as? [String: [Row]],
          let issues = output["issues"] else { fatalError("Verification failed for \(name)") }
    let found = issues.compactMap { $0["row"] as? Int }
    let hit = targets.isEmpty ? found.isEmpty : !found.isEmpty && found.allSatisfy(targets.contains)
    if !hit { failures += 1 }
    print(name, hit ? "PASS" : "CHECK", String(decoding: data, as: UTF8.self))
}
exit(failures == 0 ? 0 : 1)

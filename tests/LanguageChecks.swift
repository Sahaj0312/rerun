import Foundation

private struct Example: Decodable {
    let code: String
    let headings: [String]
    let speakers: [String]
    let speech: [String]
    let action: String
}

extension ImportChecks {
    static func languageChecks() throws {
        let file = URL(fileURLWithPath: "tests/benchmarks/languages/examples.json")
        let examples = try JSONDecoder().decode([Example].self, from: Data(contentsOf: file))
        for example in examples {
            let names = example.speakers
            let separator = ["zh", "ja"].contains(example.code) ? "：" : ": "
            var rows = example.speech.enumerated().map { names[$0.offset % 2] + separator + $0.element }
            rows.insert(example.headings[2], at: 4)
            rows.insert(example.action, at: 2)
            rows.insert(contentsOf: example.headings.prefix(2), at: 0)
            guard let layout = ScriptLayout(rows.joined(separator: "\n\n")) else {
                fatalError("Unrecognized paragraphs for \(example.code)")
            }
            var assembler = ScriptAssembler()
            try assembler.append(layout.blocks[...], known: layout.cast, markers: [])
            let script = try assembler.finish(scannedPages: [])
            let copy = try JSONDecoder().decode(ScriptBreakdown.self, from: JSONEncoder().encode(script))
            precondition(copy.languageCode?.hasPrefix(example.code) == true, example.code)
            precondition(copy.scenes.map(\.title) == example.headings.dropFirst().map { example.headings[0] + " · " + $0 })
            let lines = copy.scenes.flatMap(\.lines)
            precondition(lines.filter { $0.speaker == nil }.map(\.text) == [example.action])
            precondition(lines.compactMap(\.speaker) == names + names + names)
            precondition(lines.filter { $0.speaker != nil }.map(\.text) == example.speech)
            precondition(copy.scenes.map { $0.lines.count } == [5, 2])
            // Check that even model suggestions missing every scene and role are repaired.
            var dense = ScriptAssembler()
            try dense.append(rows, markers: [.init(at: 1, label: "@note"), .init(at: 5, label: "@direction")])
            let recovered = try dense.finish(scannedPages: [])
            precondition(recovered.scenes.map(\.title) == copy.scenes.map(\.title))
            precondition(recovered.scenes.flatMap(\.lines).map(\.text) == lines.map(\.text))
        }
        precondition(ScriptLanguage.rightToLeft("… ١٢٣ «مرحبا»"))
        precondition(ScriptLanguage.rightToLeft("[שלום]"))
        precondition(!ScriptLanguage.rightToLeft("123 … Hello يا مريم", fallback: "ar"))
        precondition(ScriptLanguage.rightToLeft("…", fallback: "he"))
        precondition(ScriptPDF.needsTranscription("ﻟٮ4ﲆ: أٮ4ﻦ"))
        precondition(ScriptPDF.needsTranscription("मरा: ा तें मल?"))
        precondition(ScriptPDF.needsTranscription("Где ĸлюч?"))
        precondition(!ScriptPDF.needsTranscription("Где ключ? أين المفتاح؟ चाबी कहाँ है?"))
        precondition(ScriptPDF.restoreBrackets("]האור כבה.[") == "[האור כבה.]")
        precondition(ScriptPDF.restoreBrackets("]keep[") == "]keep[")
        precondition(ScriptLanguage.heading("Actuellement, je pars.") == nil)
        precondition(ScriptLanguage.heading("ESCENARIO: un jardín") == nil)
        precondition(ScriptLayout.cue("12:30") == nil)
        precondition(ScriptLayout.cue("ÉLISE : Oui.") == "ÉLISE")
        precondition(ScriptLayout.partners("ANA Y JOSÉ", known: ["ANA", "JOSÉ"]) == ["ANA","JOSÉ"])
        let standalone = ["الفصل الأول", "المشهد الأول", "ليلى", "أين أنت؟", "عمر", "أنا هنا.",
                          "ليلى", "انتظرني.", "عمر", "حسنًا."]
        guard let separate = ScriptLayout(standalone.joined(separator: "\n\n")) else { fatalError() }
        var standaloneAssembly = ScriptAssembler()
        try standaloneAssembly.append(separate.blocks[...], known: separate.cast, markers: [])
        let stand = try standaloneAssembly.finish(scannedPages: [])
        precondition(stand.scenes[0].lines.compactMap(\.speaker) == ["ليلى","عمر","ليلى","عمر"])
        let mixed = ["الفصل الأول", "المشهد الأول", "مريم: هل تريد أن تأتي معي إلى المحطة؟",
                     "ELI: I already have a ticket for the morning train.", "مريم: سأكون هناك قبل موعد القطار.",
                     "ELI: Great, I will see you at the station.", "مريم: هل أرسلت التذاكر؟",
                     "ELI: نعم، check your phone."]
        guard let layout = ScriptLayout(mixed.joined(separator: "\n\n")) else { fatalError() }
        var assembly = ScriptAssembler()
        try assembly.append(layout.blocks[...], known: layout.cast, markers: [])
        let result = try assembly.finish(scannedPages: [])
        precondition(result.spokenLanguage(for: "مريم") == "ar")
        precondition(result.spokenLanguage(for: "ELI") == "en")
        precondition(result.scenes[0].lines.last?.text == "نعم، check your phone.")
        print("Passed \(examples.count) languages, mixed dialogue, localized headings and text direction")
    }
}

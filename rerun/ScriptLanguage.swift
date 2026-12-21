import Foundation
import NaturalLanguage

// Language is a hint for review and future voice selection. Never use it to
// translate the text or force every line in a multilingual play into one language.
nonisolated enum ScriptLanguage {
    static func identify(_ text: String) -> String? {
        guard text.lazy.filter(\.isLetter).prefix(4).count == 4 else { return nil }
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(String(text.prefix(1024)))
        guard let best = recognizer.languageHypotheses(withMaximum: 1).first,
              best.value >= 0.65, best.key != .undetermined else { return nil }
        return best.key.rawValue
    }

    // Ignore leading numbers, quotes and punctuation. Resolve direction separately
    // for each line, including short replies where language detection is uncertain.
    static func rightToLeft(_ text: String, fallback: String? = nil) -> Bool {
        if let range = text.range(of: #"[\p{bc=L}\p{bc=R}\p{bc=AL}]"#, options: .regularExpression) {
            return text[range].range(of: #"[\p{bc=R}\p{bc=AL}]"#, options: .regularExpression) != nil
        }
        guard let fallback else { return false }
        return Locale.Language(identifier: fallback).characterDirection == .rightToLeft
    }

    // Anchor headings to their own row. Names and dialogue can contain words
    // such as "act" and "scene" without introducing a new section.
    static func heading(_ text: String) -> String? {
        guard text.count <= 400 else { return nil }
        let title = text.trimmingCharacters(in: .whitespaces)
        if title.wholeMatch(of: #/(?i:ACT (?:[IVXL]+|[0-9]+|ONE|TWO|THREE|FOUR|FIVE)|(?:FIRST|SECOND|THIRD|FOURTH|FIFTH) ACT)\.?/#) != nil {
            return "@act"
        }
        if title.firstMatch(of: #/^(?:SCENE\b|(?:THE )?(?:PROLOGUE|EPILOGUE)\.?$|(?:INT|EXT)\.)/#) != nil {
            return "@scene"
        }
        let range = NSRange(title.startIndex..., in: title)
        if actPattern.firstMatch(in: title, range: range) != nil { return "@act" }
        if scenePattern.firstMatch(in: title, range: range) != nil { return "@scene" }
        return nil
    }

    private static let number = #"(?:\p{Nd}+|[IVXLCDM]+|PRIMER[OA]?|SEGUND[OA]|TERCER[OA]?|CUART[OA]|QUINT[OA]|PREMI(?:ER|ÈRE)|SECOND[E]?|DEUXIÈME|TROISIÈME|QUATRIÈME|CINQUIÈME|ПЕРВОЕ|ВТОРОЕ|ТРЕТЬЕ|ЧЕТВ[ЕЁ]РТОЕ|ПЯТОЕ|ПЕРВАЯ|ВТОРАЯ|ТРЕТЬЯ|ЧЕТВ[ЕЁ]РТАЯ|ПЯТАЯ)"#
    private static let eastAsian = #"(?:第\s*)?[\p{Nd}一二三四五六七八九十百〇零]+\s*"#
    private static let arabic = #"(?:\p{Nd}+|الأول|الاول|الثاني|الثالث|الرابع|الخامس|السادس|السابع|الثامن|التاسع|العاشر)"#
    private static let hindi = #"(?:\p{Nd}+|पहला|दूसरा|तीसरा|चौथा|पाँचवाँ|प्रथम|द्वितीय|तृतीय)"#
    private static let hebrew = #"(?:\p{Nd}+|[א-ת][׳']?|ראשו(?:ן|נה)|שני[יה]*|שלישי[ת]?|רביעי[ת]?|חמישי[ת]?)"#
    private static let suffix = #"(?:[.:：、。)–—-].*|\s+[–—-].*)?$"#
    private static let act = #"(?i)^(?:(?:ACTO|ACTE|АКТ|ДЕЙСТВИЕ)\s+\#(number)|\#(eastAsian)幕|(?:ال)?فصل\s+\#(arabic)|מערכה\s+\#(hebrew)|(?:\#(hindi)\s+अंक|अंक\s+\#(hindi)))\#(suffix)"#
    private static let scene = #"(?i)^(?:(?:ESCENA|SCÈNE|SCENE|СЦЕНА|ЯВЛЕНИЕ)\s+\#(number)|\#(eastAsian)[場场景]|(?:ال)?مشهد\s+\#(arabic)|(?:תמונה|סצנה)\s+\#(hebrew)|(?:\#(hindi)\s+दृश्य|दृश्य\s+\#(hindi)))\#(suffix)"#
    private static let actPattern = try! NSRegularExpression(pattern: act)
    private static let scenePattern = try! NSRegularExpression(pattern: scene)
}

extension ScriptBreakdown {
    // Sample spoken dialogue across the script so a title page, publisher's
    // notice or an opening in a different language cannot dominate the result.
    nonisolated func spokenLanguage(for role: String? = nil) -> String? {
        let lines = scenes.flatMap(\.lines).filter { line in
            guard let role else { return line.speaker != nil }
            return line.speakers.contains(role)
        }
        guard !lines.isEmpty else { return nil }
        let strideSize = max(1, lines.count / 24)
        let sample = stride(from: 0, to: lines.count, by: strideSize).prefix(24)
            .map { String(lines[$0].text.prefix(42)) }.joined(separator: " ")
        return ScriptLanguage.identify(sample)
    }
}

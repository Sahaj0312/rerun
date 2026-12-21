import Foundation

@main struct CueMatcherChecks {
    static func main() {
        var total = 0
        var failed = 0
        func check(_ expected: String, _ heard: String, _ match: Bool, _ language: String? = "en", final: Bool = true) {
            var matcher = CueMatcher(expected: expected, language: language)
            total += 1
            if matcher.update(heard, final: final) != match {
                failed += 1
                print("Expected \(match) for \(expected.prefix(60)) vs \(heard.prefix(60))")
            }
        }

        // A partial can be revised. The matching decision must be reversible.
        var mutable = CueMatcher(expected: "I don't believe it.", language: "en")
        precondition(!mutable.update("I don't", final: true))
        precondition(mutable.update("I don't believe it.", final: false))
        precondition(!mutable.update("I don't believe in", final: false))
        precondition(mutable.update("I do not believe it.", final: true))

        for final in [false, true] {
            for expected in ["", "…", "💡", "I want nothing more.", "No!"] {
                check(expected, "", false, final: final)
                check(expected, "…", false, final: final)
            }
            for line in [
                "Go.",
                "Wait, wait.",
                "No, no, no!",
                "I’m here. I’m still here.",
                "I never said I wanted to leave you. I just needed some time.",
                "Don't tell me you were there. I know you were there.",
                "I love you, and I'll always love you.",
                "We should have met when I was young, so very young.",
                "I wanted them to know. To know!",
                "I won't go on. I can't go on. I'll go on.",
                "I know I know I know.",
                "I would never be here again, here again.",
                "Echo, echo, echo, echo, echo, echo."
            ] {
                let words = line.split(separator: " ")
                for i in 0..<words.count {
                    check(line, words.prefix(i).joined(separator: " "), false, final: final)
                }
                check(line, line, true, final: final)
            }
        }

        // One-word cues must not fire on a longer word, a negation or a stray ending.
        check("Yes!", "YES", true, final: false)
        check("Yes!", "Y—yes.", true)
        check("Yes!", "Uh, yes.", true)
        check("Yes!", "Yesterday", false)
        check("Yes!", "He said yes.", false)
        check("Yes!", "No, yes.", false)
        check("Go!", "Don't go!", false)
        check("I think this could work", "this could work", false)
        check("I know what you did", "what you did", false)
        check("I know what you did", "I did", false)
        check("I know what you did", "I know what you didn't", false)
        check("I know what you did", "I know what you did yesterday", false)
        check("They did not leave before dawn", "They did leave before dawn", false)
        check("They did leave before dawn", "They didn't leave before dawn", false)
        check("You were never really there for me", "You were really there for me", false)
        check("Please do not stop", "Please do stop", false)
        check("Look at me now", "Don't look at me now", false)
        check("I sold 6 things today", "I sold 7 things today", false)
        check("I will go", "I may go", false)
        check("I will go", "I know that I will go", true)
        check("Okay?", "OK", true)
        check("I won’t leave.", "i will not leave", true)
        check("We’re here!", "We are HERE.", true, nil)
        check("You and I are quite alone.", "You and I are alone.", true)
        check("It's a long road out of here.", "It's a long, long road out of here.", true)
        check("It's a long road out of here.", "It's a long, uh, road out of here.", true)
        check("I was at the station.", "I, I, I was at the station.", true)
        check("I was at the station.", "I was at the st-station.", true)
        check("I was at the station.", "I was in the station.", true)
        check("I was at the station.", "I was at school, sorry. I was at the station.", true)
        check("I was at the station.", "I was at the library, I was in the station.", true)
        check("It was a cold morning.", "It was no cold morning.", false)
        check("Where is the key?", "Where is key?", false, final: false)
        check("Where is the key?", "Where is key?", true)
        check("Where is the key?", "Where is the...", false)
        check("Where is the key?", "Where... where is the key?", true)
        check("I don't", "I do", false)

        // Script languages and punctuation varied independently of the device locale.
        check("¿Dónde está la llave?", "donde esta la llave", true, "es")
        check("Non, je ne le vois pas.", "non je ne le vois pas", true, "fr")
        check("Je ne le vois pas ici.", "je ne le vois ici", false, "fr")
        check("Geht es dir gut?", "geht es dir gut", true, "de")
        check("Я никогда не видел его.", "я никогда видел его", false, "ru")
        check("Я вернусь домой.", "я вернусь домой", true, "ru")
        check("أَيْنَ الْمِفْتَاح؟", "أين المفتاح", true, "ar")
        check("أين المفتاح؟", "أين", false, "ar")
        check("אני לא רואה את המפתח.", "אני רואה את המפתח", false, "he")
        check("שָׁלוֹם!", "שלום", true, "he")
        check("मुझे चाबी नहीं मिली।", "मुझे चाबी नही मिली", false, "hi")
        check("क्या तुमने उसे देखा?", "क्या तुमने उसे देखा", true, "hi")
        check("钥匙在哪里？", "钥匙 在 哪里", true, "zh-Hans")
        check("钥匙在哪里？", "在哪里", false, "zh-Hans")
        check("我不想回家。", "我想回家", false, "zh")
        check("鍵はどこにある？", "鍵 は どこに ある", true, "ja")
        check("鍵はどこにある？", "鍵はどこ", false, "ja")
        check("내일 또 만나자.", "내일또만나자", true, "ko")
        check("你好，James!", "你好 james", true, "zh")
        check("İyi geceler!", "İYİ GECELER", true, "tr")

        let monologue = (1...400).map { "There was a step \($0) on the staircase" }.joined(separator: ". ")
        check(monologue, monologue, true)
        check(monologue, String(monologue.suffix(300)), false)
        check(monologue, monologue.replacingOccurrences(of: "step 125", with: "sound 125"), true)
        check(monologue, monologue.replacingOccurrences(of: "step 125", with: "step 400"), false)

        print("Checked \(total) spoken cues with \(failed) failures, plus transcript revisions")
        if failed != 0 { exit(1) }
    }
}

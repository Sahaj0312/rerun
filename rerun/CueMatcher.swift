import Foundation

/// Textual evidence for a single actor cue. The caller checks that the actor
/// has stopped speaking and resets the matcher on each line or manual jump.
nonisolated struct CueMatcher {
    private let expected: [String]
    private let required: [Bool]
    private let locale: Locale
    private let fillers: Set<String>

    init(expected: String, language: String?) {
        let locale = Locale(identifier: language ?? "und")
        self.locale = locale
        self.expected = Self.tokens(expected, locale: locale)
        required = self.expected.map(Self.protected)
        // An intentional "Um..." in the script still counts.
        fillers = Self.hesitations.subtracting(self.expected)
    }

    /// Pass all committed words for this cue followed by the current partial.
    /// Recompute from that snapshot because STT can replace or retract words.
    /// A committed segment can still be a pause in the middle of a speech.
    mutating func update(_ transcript: String, final: Bool) -> Bool {
        guard let ending = expected.last else { return false }
        let heard = Self.tokens(transcript, locale: locale).filter { !fillers.contains($0) }
        guard heard.last == ending else { return false }
        if heard == expected { return true }
        // Don't jump at an earlier occurrence of the same ending.
        if expected.starts(with: heard) { return false }

        let budget = min(16, expected.count / (final ? 4 : 5))
        guard heard.count >= expected.count - budget else { return false }

        // Allow syllable stutters before the first word. Never accept an
        // isolated tail like "go" in "don't go" just because the last word fits.
        guard let start = heard.firstIndex(of: expected[0]),
              heard[..<start].allSatisfy({ Self.stutter($0, before: expected[0]) }) else { return false }
        if expected.count == 1 {
            return heard[start...].allSatisfy { $0 == ending }
        }

        // A fresh attempt at the complete line supersedes a false start.
        if heard.count >= expected.count && heard.suffix(expected.count).elementsEqual(expected) {
            return true
        }
        return aligned(heard[start...], budget: budget)
    }

    // Minimum token edits up to each script position. The final word must
    // already match, so only align words BEFORE that anchor. Keep just one
    // row and bound work on long monologues by the allowable edit distance.
    private func aligned(_ speech: ArraySlice<String>, budget: Int) -> Bool {
        let n = expected.count - 1
        let mismatch = budget + 1
        var distance = [Int](repeating: mismatch, count: n + 1)
        distance[1] = 0
        var first = 1, last = 1
        while last < n && last <= budget && !required[last] {
            distance[last + 1] = last
            last += 1
        }
        for i in speech.indices.dropFirst().dropLast() {
            let word = speech[i]
            let repeated = Self.stutter(word, before: speech[i + 1])
            // Reset only when the remaining transcript could contain a full
            // attempt. A repeated opening deep in a monologue isn't a restart.
            let restart = speech.endIndex - i >= expected.count - budget &&
                word == expected[0] && speech[i + 1] == expected[1]
            if last == 0 && !restart { continue }
            let canSkip = !Self.protected(word)
            let low = restart ? 1 : first
            let high = min(n, last + budget + 1)
            var diagonal = mismatch
            var nextFirst = n + 1, nextLast = 0
            for j in low...high {
                let old = j >= first && j <= last ? distance[j] : mismatch
                let target = expected[j - 1]
                var value = repeated ? old : (canSkip ? old + 1 : mismatch)
                if restart && j == 1 { value = 0 }
                if word == target {
                    value = min(value, diagonal)
                } else if !required[j - 1] && canSkip {
                    value = min(value, diagonal + 1)
                }
                if j > low && !required[j - 1] { value = min(value, distance[j - 1] + 1) }
                diagonal = old
                distance[j] = value
                if value <= budget {
                    nextFirst = min(nextFirst, j)
                    nextLast = j
                }
            }
            first = nextFirst
            last = nextLast
        }
        guard last == n else { return false }
        // If this would be a better match for an earlier pause, wait.
        return !(first..<n).contains { expected[$0] == expected[n] && distance[$0] < distance[n] }
    }

    private static func stutter(_ word: String, before next: String) -> Bool {
        word == next || (word.count <= 2 && !protected(word) && next.hasPrefix(word))
    }

    private static let hesitations: Set<String> = ["um", "uh", "umm", "uhh", "erm", "euh", "äh"]
    private static let negatives: Set<String> = [
        "no", "not", "never", "none", "nothing", "nobody", "neither", "nor", "without",
        "nunca", "jamas", "non", "pas", "jamais", "nicht", "nein", "kein", "nao",
        "не", "нет", "никогда", "לא", "אין", "لا", "لن", "لم", "ليس", "ما",
        "नहीं", "मत", "न", "不", "没", "別", "别", "無", "な", "ぬ", "안", "못"
    ]

    private static func protected(_ word: String) -> Bool {
        negatives.contains(word) || word.first?.isNumber == true
    }

    private static let forms: [String: [String]] = [
        "im": ["i", "am"], "i'm": ["i", "am"], "i'll": ["i", "will"],
        "i've": ["i", "have"], "you're": ["you", "are"], "we're": ["we", "are"],
        "they're": ["they", "are"], "we'll": ["we", "will"], "you'll": ["you", "will"],
        "cannot": ["can", "not"], "can't": ["can", "not"], "cant": ["can", "not"],
        "won't": ["will", "not"], "don't": ["do", "not"], "dont": ["do", "not"],
        "ok": ["okay"]
    ]

    private static func tokens(_ text: String, locale: Locale) -> [String] {
        var result: [String] = []
        var word = ""
        let code = locale.language.languageCode?.identifier
        let english = code == nil || code == "und" || code == "en"
        func flush() {
            guard !word.isEmpty else { return }
            if english, let expansion = forms[word] {
                result += expansion
            } else if english && word.hasSuffix("n't") && word.count > 3 {
                result += [String(word.dropLast(3)), "not"]
            } else {
                result.append(word)
            }
            word = ""
        }
        var folded = text.folding(options: [.caseInsensitive, .widthInsensitive], locale: locale)
        if ["fr", "es", "pt", "it", "en"].contains(code) {
            folded = folded.folding(options: .diacriticInsensitive, locale: locale)
        }
        var apostrophe = false
        for character in folded {
            if character == "'" || character == "’" || character == "ʼ" {
                apostrophe = !word.isEmpty
                continue
            }
            if !character.isLetter && !character.isNumber {
                flush()
            } else {
                let scalar = character.unicodeScalars.first!.value
                switch scalar {
                // Match scripts that lack consistent word spacing by grapheme.
                case 0x3040...0x30ff, 0x3400...0x9fff, 0xf900...0xfaff, 0x20000...0x323af,
                     0xac00...0xd7af, 0x0e00...0x0eff, 0x1000...0x109f, 0x1780...0x17ff:
                    flush()
                    result.append(String(character))
                case 0x0590...0x06ff:
                    // Omit optional vocalization marks and Arabic elongation.
                    word.unicodeScalars.append(contentsOf: character.unicodeScalars.filter {
                        $0.properties.isAlphabetic && $0.properties.generalCategory != .nonspacingMark && $0.value != 0x0640
                    })
                default:
                    if apostrophe { word.append("'") }
                    word.append(character)
                }
            }
            apostrophe = false
        }
        flush()
        return result
    }
}

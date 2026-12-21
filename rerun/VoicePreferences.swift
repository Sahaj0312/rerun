import Foundation

nonisolated struct VoicePreferences: Codable, Equatable, Sendable {
    // Keep the original values on existing imports to locate their saved cast
    // and direction files. New imports let Luna direct the whole script.
    var accent = "auto"
    var style = "auto"
    var answers: [String: CastingAnswer]?

    mutating func record(_ answers: [String: CastingAnswer]) {
        self.answers = (self.answers ?? [:]).merging(answers) { _, new in new }
    }
}

nonisolated struct CastingAnswer: Codable, Equatable, Sendable {
    let kind: CastingQuestion.Kind
    let value: String
}

nonisolated struct CastingQuestion: Codable, Equatable, Identifiable, Sendable {
    enum Kind: String, Codable, Sendable {
        case gender, age
    }
    let name: String
    let kind: Kind
    var id: String { name }
}

// Planning stops before any paid speech until outstanding details are resolved.
nonisolated struct CastingQuestions: Error {
    let items: [CastingQuestion]
}

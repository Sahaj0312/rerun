import Foundation

struct RehearsalProfile: Codable {
    var name = ""
    var goals: Set<Goal> = []
    var project: Project?
    // Earlier profiles only stored a rehearsal category.
    private var upcomingProjects: [ShowProject]?

    var projects: [ShowProject] {
        get { upcomingProjects ?? [] }
        set { upcomingProjects = newValue }
    }

    var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    enum Goal: String, Codable, CaseIterable {
        case memorize = "Memorize my lines"
        case cues = "Pick up my cues"
        case delivery = "Work on my delivery"
        case confidence = "Feel more confident"
    }

    enum Project: String, Codable, CaseIterable {
        case audition = "An audition"
        case stage = "A stage production"
        case camera = "A film or TV shoot"
        case classwork = "An acting class"
        case practice = "Just practicing"
    }
}

struct ShowProject: Identifiable, Codable, Equatable {
    let id: UUID
    var title: String
    // A show date is a calendar day. Keep it the same when the actor travels.
    private var day: DateComponents?

    init(title: String = "", date: Date? = nil) {
        id = UUID()
        self.title = title
        self.date = date
    }

    var trimmedTitle: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }

    var date: Date? {
        get { day.flatMap { Calendar(identifier: .gregorian).date(from: $0) } }
        set {
            day = newValue.map { Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: $0) }
        }
    }

    func daysUntilShow(from now: Date) -> Int? {
        guard let date else { return nil }
        let calendar = Calendar.current
        return calendar.dateComponents([.day], from: calendar.startOfDay(for: now),
                                       to: calendar.startOfDay(for: date)).day
    }
}

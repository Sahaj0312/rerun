import Foundation

@main struct ProfileChecks {
    static func main() throws {
        let oldProfile = Data(#"{"name":"Sam","goals":["Pick up my cues"],"project":"An audition"}"#.utf8)
        let decoder = JSONDecoder()
        var profile = try decoder.decode(RehearsalProfile.self, from: oldProfile)
        precondition(profile.projects.isEmpty && profile.name == "Sam")

        // Crossing midnight and daylight saving should count calendar days.
        let calendar = Calendar(identifier: .gregorian)
        func date(_ day: Int, _ hour: Int) -> Date {
            calendar.date(from: DateComponents(year: 2027, month: 3, day: day, hour: hour))!
        }
        var show = ShowProject(title: " Macbeth ", date: date(15, 21))
        precondition(show.trimmedTitle == "Macbeth")
        precondition(show.daysUntilShow(from: date(13, 23)) == 2)
        precondition(show.daysUntilShow(from: date(14, 23)) == 1)
        precondition(show.daysUntilShow(from: date(15, 0)) == 0)
        precondition(show.daysUntilShow(from: date(15, 23)) == 0)
        precondition(show.daysUntilShow(from: date(16, 0)) == -1)

        show.title = show.trimmedTitle
        profile.projects.append(show)
        profile.projects.append(ShowProject(title: "Audition"))
        let saved = try JSONEncoder().encode(profile)
        let restored = try decoder.decode(RehearsalProfile.self, from: saved)
        precondition(restored.projects == profile.projects)
        precondition(restored.projects[1].daysUntilShow(from: .now) == nil)
        precondition(restored.project == .audition && restored.goals == [.cues])
        profile.projects[0].date = nil
        profile.projects.removeLast()
        precondition(profile.projects.count == 1 && profile.projects[0].date == nil)
        print("Passed legacy profiles, project edits, optional dates and calendar countdowns")
    }
}

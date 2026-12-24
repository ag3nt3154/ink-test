import Foundation

/// What the advisor knows about the user, and how the user wants to be helped. The user can read
/// and change all of it in the settings.
struct Learner: Codable, Equatable {
    enum Style: String, Codable, CaseIterable {
        case guide, balanced, direct

        var name: String {
            switch self {
            case .guide: "Guide me"
            case .balanced: "Balanced"
            case .direct: "Tell me"
            }
        }
    }

    /// The user's own words, for example the subject and the goal.
    var about = ""
    var style = Style.balanced
    /// What the advisor remembered from earlier answers. The newest is the last.
    var facts: [String] = []
    /// The advisor reads new handwriting in the background, for the search and as context.
    var reads = true

    static let mostFacts = 40

    mutating func remember(_ fact: String) {
        let fact = fact.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !fact.isEmpty, !facts.contains(where: { $0.caseInsensitiveCompare(fact) == .orderedSame }) else { return }
        facts.append(String(fact.prefix(300)))
        if facts.count > Self.mostFacts { facts.removeFirst(facts.count - Self.mostFacts) }
    }

    private static let key = "learner"

    static func load() -> Learner {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(Learner.self, from: $0) } ?? Learner()
    }

    func save() { UserDefaults.standard.set(try? JSONEncoder().encode(self), forKey: Self.key) }
}

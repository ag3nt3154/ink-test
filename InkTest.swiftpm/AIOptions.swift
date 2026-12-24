import Foundation

/// The models and efforts that the PC offers. The PC owns the list, so a different AI on
/// the PC needs no change in the app.
struct AIOptions: Codable, Equatable {
    struct Choice: Codable, Equatable, Identifiable {
        let id: String
        let name: String
    }

    let models: [Choice]
    let efforts: [Choice]
    /// The defaults of the PC.
    let model: String
    let effort: String
    /// The version of the server. An old one does not send it.
    var version: Int?

    /// The user's choice, or the PC default if the PC does not offer that choice.
    func model(for saved: String?) -> Choice { Self.pick(saved, from: models, or: model) }
    func effort(for saved: String?) -> Choice { Self.pick(saved, from: efforts, or: effort) }

    private static func pick(_ saved: String?, from choices: [Choice], or standard: String) -> Choice {
        choices.first { $0.id == saved } ?? choices.first { $0.id == standard }
            ?? Choice(id: standard, name: standard)
    }
}

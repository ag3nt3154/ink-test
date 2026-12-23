/// Splits a note into pieces, so that it can look like LaTeX. The note itself stays plain text.
enum MathText {
    enum Style {
        case normal, raised, lowered
        /// A slanted letter that only the math font has.
        case math
    }

    struct Piece: Equatable {
        var text: String
        let style: Style
    }

    // The fonts have only some of the small raised and lowered characters. So the app does the
    // same as LaTeX: it draws the normal character smaller, and moves it up or down.
    private static let raised = pairs("⁰¹²³⁴⁵⁶⁷⁸⁹⁺⁻⁼⁽⁾ⁿⁱ", "0123456789+−=()ni")
    private static let lowered = pairs("₀₁₂₃₄₅₆₇₈₉₊₋₌₍₎ₐₑₒₓₕₖₗₘₙₚₛₜᵢⱼ", "0123456789+−=()aeoxhklmnpstij")

    static func pieces(of text: String) -> [Piece] {
        var result: [Piece] = []
        func add(_ character: Character, _ style: Style) {
            if result.last?.style == style {
                result[result.count - 1].text.append(character)
            } else {
                result.append(Piece(text: String(character), style: style))
            }
        }
        let characters = Array(text)
        var i = 0
        while i < characters.count {
            let word = characters[i...].prefix(while: isGreek)
            if !word.isEmpty {
                // One or two Greek letters are math. More are a Greek word.
                for letter in word {
                    if word.count <= 2, let math = slanted(letter) { add(math, .math) } else { add(letter, .normal) }
                }
                i += word.count
                continue
            }
            let character = characters[i]
            if let small = raised[character] {
                add(small, .raised)
            } else if let small = lowered[character] {
                add(small, .lowered)
            } else {
                add(character, .normal)
            }
            i += 1
        }
        return result
    }

    private static func pairs(_ from: String, _ to: String) -> [Character: Character] {
        Dictionary(uniqueKeysWithValues: zip(from, to))
    }

    private static func isGreek(_ character: Character) -> Bool {
        character.unicodeScalars.first.map { (0x370...0x3FF).contains($0.value) } ?? false
    }

    /// α to ω have the same order in the slanted math letters.
    private static func slanted(_ character: Character) -> Character? {
        guard character.unicodeScalars.count == 1, let scalar = character.unicodeScalars.first,
              (0x3B1...0x3C9).contains(scalar.value) else { return nil }
        return Unicode.Scalar(0x1D6FC + scalar.value - 0x3B1).map(Character.init)
    }
}

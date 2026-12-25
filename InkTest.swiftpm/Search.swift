import Foundation

/// Finds pages by their words. It is used by the user, and to give Claude the best pages of a book.
struct TextIndex {
    struct Hit: Equatable {
        let page: Int
        let snippet: String
    }

    let pages: [String]
    private let counts: [[String: Int]]
    private let lengths: [Int]
    /// On how many pages a word is.
    private let spread: [String: Int]

    init(_ pages: [String]) {
        self.pages = pages
        counts = pages.map { page in Self.words(page).reduce(into: [:]) { $0[$1, default: 0] += 1 } }
        lengths = counts.map { $0.values.reduce(0, +) }
        spread = counts.reduce(into: [:]) { result, page in for word in page.keys { result[word, default: 0] += 1 } }
    }

    private static let common: Set = [
        "the", "and", "for", "that", "this", "with", "are", "was", "from", "what", "why", "how", "does", "can", "you", "have", "has", "not", "but", "which",
        "when", "where", "there", "their", "then", "than", "will", "would", "could", "should", "explain", "show", "give", "tell", "about", "into", "its",
        "page", "question", "please", "mean", "means", "der", "die", "das", "und", "ist"
    ]

    static func words(_ text: String) -> [String] {
        text.lowercased().folding(options: .diacriticInsensitive, locale: nil)
            .split { !$0.isLetter && !$0.isNumber }
            .filter { $0.count > 2 && !common.contains(String($0)) }
            .map { word in
                // "derivatives" and "derivative" are the same word.
                word.count > 4 && word.hasSuffix("s") && !word.hasSuffix("ss") ? String(word.dropLast()) : String(word)
            }
    }

    /// The pages that answer a question best (the BM25 formula), the best one first.
    func best(for question: String, count: Int) -> [Int] {
        let wanted = Set(Self.words(question))
        guard !wanted.isEmpty, !pages.isEmpty else { return [] }
        // Small steps with types: the compiler on the iPad stops at one long formula.
        let total: Double = Double(pages.count)
        let letters: Double = Double(lengths.reduce(0, +))
        let average: Double = max(1, letters / total)
        var rare: [String: Double] = [:]
        for word in wanted {
            let having: Double = Double(spread[word] ?? 0)
            let odds: Double = (total - having + 0.5) / (having + 0.5)
            rare[word] = log(1 + odds)
        }
        var scores = [Double](repeating: 0, count: pages.count)
        for i in pages.indices {
            let long: Double = Double(lengths[i]) / average
            let limit: Double = 1.2 * (0.25 + 0.75 * long)
            for word in wanted {
                guard let found = counts[i][word], let weight = rare[word] else { continue }
                let n: Double = Double(found)
                scores[i] += weight * n * 2.2 / (n + limit)
            }
        }
        return Array(pages.indices.filter { scores[$0] > 0 }.sorted { scores[$0] > scores[$1] }.prefix(count))
    }

    /// The pages that contain the words exactly, in the order of the pages.
    static func find(_ words: String, in pages: [String], most: Int = 50) -> [Hit] {
        let words = words.trimmingCharacters(in: .whitespacesAndNewlines)
        guard words.count > 1 else { return [] }
        var result: [Hit] = []
        for (i, text) in pages.enumerated() where result.count < most {
            guard let place = text.range(of: words, options: [.caseInsensitive, .diacriticInsensitive]) else { continue }
            result.append(Hit(page: i, snippet: snippet(text, place)))
        }
        return result
    }

    private static func snippet(_ text: String, _ place: Range<String.Index>) -> String {
        let start = text.index(place.lowerBound, offsetBy: -40, limitedBy: text.startIndex) ?? text.startIndex
        let end = text.index(place.upperBound, offsetBy: 80, limitedBy: text.endIndex) ?? text.endIndex
        let words = text[start..<end].split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return (start > text.startIndex ? "…" : "") + words + (end < text.endIndex ? "…" : "")
    }
}

import Foundation

/// Próby pisma użytkownika z testów, w których wiadomo, jaki znak miał powstać. Dzięki nim aplikacja uczy się jego pisma. Zostają na tym iPhonie.
@MainActor
final class Handwriting: ObservableObject {
    static let shared = Handwriting()

    private static let key = "ownWriting"
    /// Tyle ostatnich prób każdego znaku.
    private static let limit = 6
    /// Coś zupełnie niepodobnego to pomyłka, a nie próba.
    private static let farthest = 0.8

    @Published private(set) var saved: [String: [String]] {
        didSet {
            UserDefaults.standard.set(saved, forKey: Self.key)
            examples = Self.read(saved)
        }
    }
    private(set) var examples: [Character: [[[CGPoint]]]]

    private init() {
        let stored = UserDefaults.standard.dictionary(forKey: Self.key) as? [String: [String]] ?? [:]
        saved = stored
        examples = Self.read(stored)
    }

    var count: Int { saved.values.reduce(0) { $0 + $1.count } }

    /// Fałsz, gdy próba nie nadaje się do nauki.
    @discardableResult
    func learn(_ character: Character, _ strokes: [[CGPoint]], _ result: LetterRecognizer.Result) -> Bool {
        guard let match = result.matches.first(where: { $0.letter == character }), match.distance > 0, match.distance <= Self.farthest else { return false }
        saved[String(character)] = ((saved[String(character)] ?? []) + [LetterRecognizer.log(strokes)]).suffix(Self.limit)
        return true
    }

    func forget() { saved = [:] }

    private static func read(_ saved: [String: [String]]) -> [Character: [[[CGPoint]]]] {
        Dictionary(uniqueKeysWithValues: saved.compactMap { key, list in key.first.map { ($0, list.map(LetterRecognizer.read)) } })
    }
}

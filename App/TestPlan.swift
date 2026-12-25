import Foundation

/// Dowolny fragment JSON-a, żeby plan mógł zmienić wybrane ustawienia bez podawania wszystkich.
enum JSONValue: Codable, Equatable {
    case object([String: JSONValue]), array([JSONValue]), text(String), number(Double), flag(Bool), empty

    init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer()
        if value.decodeNil() { self = .empty }
        else if let flag = try? value.decode(Bool.self) { self = .flag(flag) }
        else if let number = try? value.decode(Double.self) { self = .number(number) }
        else if let text = try? value.decode(String.self) { self = .text(text) }
        else if let list = try? value.decode([JSONValue].self) { self = .array(list) }
        else { self = .object(try value.decode([String: JSONValue].self)) }
    }

    func encode(to encoder: Encoder) throws {
        var value = encoder.singleValueContainer()
        switch self {
        case .object(let map): try value.encode(map)
        case .array(let list): try value.encode(list)
        case .text(let text): try value.encode(text)
        // Liczby całkowite muszą zostać całkowite, inaczej nie odczyta ich Int.
        case .number(let number): if number == number.rounded(), abs(number) < 1e15 { try value.encode(Int(number)) } else { try value.encode(number) }
        case .flag(let flag): try value.encode(flag)
        case .empty: try value.encodeNil()
        }
    }

    /// Wartość ze zmienionymi polami; null usuwa pole. Nil, gdy zmiana nie pasuje do typu.
    static func merged<Value: Codable>(_ value: Value, _ patch: JSONValue?) -> Value? {
        guard let patch else { return value }
        guard case .object(let changes) = patch, let data = try? JSONEncoder().encode(value),
              case .object(var fields)? = try? JSONDecoder().decode(JSONValue.self, from: data) else { return nil }
        for (name, change) in changes { fields[name] = change == .empty ? nil : change }
        return (try? JSONEncoder().encode(JSONValue.object(fields))).flatMap { try? JSONDecoder().decode(Value.self, from: $0) }
    }
}

/// Plan testów opaski. Aplikacja pobiera go z repozytorium, więc nowe testy nie wymagają nowej wersji.
/// Plan może tylko wibrować opaską i zmieniać jej ustawienia.
struct TestPlan: Decodable {
    struct Step: Decodable {
        enum Action: String, Decodable {
            /// Czułość, rytm, pojedyncze sygnały, prawdziwa sesja, wybór najlepszych ustawień, zapis ustawień.
            case sensitivity, rhythm, beats, session, choose, apply
        }

        let action: Action
        var name: String?
        /// Np. "k,d700,3".
        var beats: String?
        var times: Int?
        /// Cisza przed każdą próbą, w sekundach.
        var rest: Double?
        var speed: Double?
        /// Zmiany w timerze. Brak oznacza timer wybrany przez użytkownika.
        var timer: JSONValue?
        var settings: JSONValue?
        var variants: [JSONValue]?
        var steps: [Step]?
    }

    let id: String
    let title: String
    /// Jak długo po zakończeniu czekać na następny plan.
    var waitMinutes: Double?
    /// Pusta lista kończy serię testów.
    let steps: [Step]

    static func beats(_ text: String) -> [BandBeat]? {
        let list = text.split(separator: ",").map { item -> BandBeat? in
            if item == "k" { return .short }
            if item.first == "d" { return Int(item.dropFirst()).flatMap { (300...5000).contains($0) ? .long($0) : nil } }
            return Int(item).flatMap { (1...10).contains($0) ? .buzzes($0) : nil }
        }
        return list.isEmpty || list.count > 20 || list.contains(nil) ? nil : list.compactMap { $0 }
    }
}

/// Wynik kroku, do porównywania ustawień.
struct TestScore {
    var good = 0, total = 0, extras = 0, disturbed = 0
    var text = ""

    var isPerfect: Bool { total > 0 && good == total && extras == 0 }

    static func + (a: TestScore, b: TestScore) -> TestScore {
        TestScore(good: a.good + b.good, total: a.total + b.total, extras: a.extras + b.extras, disturbed: a.disturbed + b.disturbed,
                  text: [a.text, b.text].filter { !$0.isEmpty }.joined(separator: ". "))
    }

    func isBetter(than other: TestScore) -> Bool {
        let mine = Double(good) / Double(max(1, total)), theirs = Double(other.good) / Double(max(1, other.total))
        return mine == theirs ? extras < other.extras : mine > theirs
    }
}

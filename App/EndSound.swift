import Foundation

/// Dźwięki końca sesji. Nazwa przypadku to nazwa pliku.
enum EndSound: String, CaseIterable, Codable {
    case gong, gongGleboki, misa, dzwonek, dzwonkiWietrzne, wibrafon
    case harfa, gitara, fortepian, kalimba, marimba, flet

    var name: String {
        switch self {
        case .gong: "Łagodny gong"
        case .gongGleboki: "Głęboki gong"
        case .misa: "Misa tybetańska"
        case .dzwonek: "Mały dzwonek"
        case .dzwonkiWietrzne: "Dzwonki wietrzne"
        case .wibrafon: "Wibrafon"
        case .harfa: "Harfa"
        case .gitara: "Gitara"
        case .fortepian: "Fortepian"
        case .kalimba: "Kalimba"
        case .marimba: "Marimba"
        case .flet: "Flet"
        }
    }

    static let mostRepeats = 5
    /// Dla dłuższych plików iOS odtwarza zamiast nich dźwięk domyślny.
    private static let maxSeconds = 29.0
    private static let gap = 0.4

    static func maxRepeats(of wav: Data) -> Int {
        max(1, min(mostRepeats, Int((maxSeconds + gap) / (Wav.seconds(wav) + gap))))
    }

    /// Skleja plik z powtórzeniami, bo powiadomienie odtwarza dźwięk tylko raz.
    static func repeated(_ wav: Data, times: Int) -> Data {
        Wav.joined(Array(repeating: wav, count: times), gap: gap) ?? wav
    }

    private var bundled: Data? {
        Bundle.main.url(forResource: rawValue, withExtension: "wav").flatMap { try? Data(contentsOf: $0) }
    }

    private static let limits = Dictionary(uniqueKeysWithValues: allCases.map { sound in
        (sound, sound.bundled.map { maxRepeats(of: $0) } ?? 1)
    })

    var maxRepeats: Int { Self.limits[self] ?? 1 }

    /// Zapisuje plik tam, gdzie szukają go powiadomienia, i zwraca jego nazwę.
    func prepare(repeats: Int) -> String {
        let original = "\(rawValue).wav"
        guard repeats > 1, let bundled else { return original }
        let name = "\(rawValue)-\(repeats).wav"
        let data = Self.repeated(bundled, times: min(repeats, Self.maxRepeats(of: bundled)))
        return SoundFolder.save(data, as: name) ? name : original
    }
}

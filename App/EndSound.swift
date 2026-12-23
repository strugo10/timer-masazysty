import Foundation

/// Dźwięki końca sesji. Nazwa przypadku to nazwa pliku.
enum EndSound: String, CaseIterable {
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
    /// Pliki są w jednym formacie: 44,1 kHz, 16 bitów, mono, nagłówek 44 bajty.
    private static let headerSize = 44
    private static let bytesPerSecond = 88200.0

    static func seconds(of wav: Data) -> Double { Double(wav.count - headerSize) / bytesPerSecond }

    static func maxRepeats(of wav: Data) -> Int {
        max(1, min(mostRepeats, Int((maxSeconds + gap) / (seconds(of: wav) + gap))))
    }

    /// Skleja plik z powtórzeniami, bo powiadomienie odtwarza dźwięk tylko raz.
    static func repeated(_ wav: Data, times: Int) -> Data {
        let sound = wav.dropFirst(headerSize)
        let silence = Data(count: Int(gap * bytesPerSecond / 2) * 2)
        var samples = Data()
        for index in 0..<times {
            if index > 0 { samples += silence }
            samples += sound
        }
        func bytes(_ value: Int) -> Data { withUnsafeBytes(of: UInt32(value).littleEndian) { Data($0) } }
        var header = Data(wav.prefix(headerSize))
        header.replaceSubrange(4..<8, with: bytes(samples.count + headerSize - 8))
        header.replaceSubrange(40..<44, with: bytes(samples.count))
        return header + samples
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
        guard repeats > 1, let bundled,
              let folder = try? FileManager.default.url(for: .libraryDirectory, in: .userDomainMask,
                                                        appropriateFor: nil, create: true)
                  .appendingPathComponent("Sounds", isDirectory: true)
        else { return original }
        let name = "\(rawValue)-\(repeats).wav"
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Self.repeated(bundled, times: min(repeats, Self.maxRepeats(of: bundled)))
                .write(to: folder.appendingPathComponent(name), options: .atomic)
            return name
        } catch {
            return original
        }
    }
}

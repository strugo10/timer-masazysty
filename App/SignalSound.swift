import Foundation

/// Element sygnału. Jak w zegarku Apple Watch: długie oznaczają większe jednostki, krótkie mniejsze.
enum SignalMark: String, CaseIterable {
    case hour = "g", ten = "d", five = "k", minute = "m"

    /// Czas od początku elementu do początku następnego; taki sam w dźwięku i w wibracji.
    var length: Double {
        switch self {
        case .hour: 1.5
        case .ten: 0.9
        case .five: 0.45
        case .minute: 0.25
        }
    }

    /// Długość samej wibracji.
    var buzz: Double {
        switch self {
        case .hour: 1.2
        case .ten: 0.6
        case .five: 0.18
        case .minute: 0.06
        }
    }
}

/// Barwa sygnałów w trakcie sesji. Każda ma cztery nuty, po jednej na element sygnału.
enum SignalSound: String, CaseIterable, Codable {
    case none, dzwonek, kalimba, marimba, wibrafon, gong, harfa, flet, drewno

    var name: String {
        switch self {
        case .none: "Tylko wibracja"
        case .dzwonek: "Dzwonek"
        case .kalimba: "Kalimba"
        case .marimba: "Marimba"
        case .wibrafon: "Wibrafon"
        case .gong: "Gong"
        case .harfa: "Harfa"
        case .flet: "Flet"
        case .drewno: "Drewienko"
        }
    }

    func noteName(_ mark: SignalMark) -> String { "nuta-\(rawValue)-\(mark.rawValue)" }

    /// Skleja nuty w jeden plik dla powiadomienia i zwraca jego nazwę.
    func prepare(_ marks: [SignalMark]) -> String? {
        guard self != .none, !marks.isEmpty else { return nil }
        let name = "sygnal-\(rawValue)-\(marks.map(\.rawValue).joined()).wav"
        let target = SoundFolder.url.appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: target.path) { return name }
        let notes = marks.compactMap { mark in
            Bundle.main.url(forResource: noteName(mark), withExtension: "wav").flatMap { try? Data(contentsOf: $0) }
        }
        guard notes.count == marks.count, let joined = Wav.joined(notes) else { return nil }
        return SoundFolder.save(joined, as: name) ? name : nil
    }
}

/// Folder, w którym iOS szuka dźwięków powiadomień utworzonych przez aplikację.
enum SoundFolder {
    static let url = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Sounds", isDirectory: true)

    static func save(_ data: Data, as name: String) -> Bool {
        do {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            try data.write(to: url.appendingPathComponent(name), options: .atomic)
            return true
        } catch {
            return false
        }
    }
}

/// Proste operacje na plikach WAV: 16 bitów, mono, nagłówek 44 bajty.
enum Wav {
    static let headerSize = 44

    static func bytesPerSecond(_ wav: Data) -> Double {
        Double(wav.dropFirst(28).prefix(4).reversed().reduce(0) { $0 << 8 | Int($1) })
    }

    static func seconds(_ wav: Data) -> Double {
        wav.count > headerSize ? Double(wav.count - headerSize) / bytesPerSecond(wav) : 0
    }

    /// Łączy pliki o tym samym formacie, z opcjonalną przerwą między nimi.
    static func joined(_ files: [Data], gap: Double = 0) -> Data? {
        guard let first = files.first, files.allSatisfy({ $0.count > headerSize }) else { return nil }
        let silence = Data(count: Int(gap * bytesPerSecond(first) / 2) * 2)
        var samples = Data()
        for (index, file) in files.enumerated() {
            if index > 0 { samples += silence }
            samples += file.dropFirst(headerSize)
        }
        func bytes(_ value: Int) -> Data { withUnsafeBytes(of: UInt32(value).littleEndian) { Data($0) } }
        var header = Data(first.prefix(headerSize))
        header.replaceSubrange(4..<8, with: bytes(samples.count + headerSize - 8))
        header.replaceSubrange(40..<44, with: bytes(samples.count))
        return header + samples
    }
}

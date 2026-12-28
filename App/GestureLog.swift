import Foundation

/// Log prób i adresy zgłoszeń GitHub, które go przenoszą.
enum GestureLog {
    /// Najdłuższy adres zgłoszenia; dłuższe GitHub odrzuca.
    static let maxURLLength = 7000

    static func line(number: Int, inBackground: Bool, expected: Gesture?, attempt: Attempt) -> String {
        let result: String
        switch attempt.outcome {
        case .recognized(let gesture): result = gesture == expected ? "OK" : gesture.id
        case .small: result = "MALY"
        case .noReturn: result = "BRAK_POWROTU"
        case .backwards: result = "NAJPIERW_W_TYL"
        case .turned: result = "OBROT"
        }
        return ([
            "\(number)\(inBackground ? "t" : "")", expected?.id ?? "WSZ", result
        ] + attempt.metrics + [
            "p\(attempt.minFingers)-\(attempt.maxFingers)",
            "t\(attempt.outMs)-\(attempt.backMs)",
            attempt.trace.map(String.init).joined(separator: ",")
        ]).joined(separator: ";")
    }

    /// Ile odczytów czujników dotarło, gdy aplikacja była w tle.
    static func backgroundLine(seconds: Double, samples: Int) -> String {
        "TLO;\(Int(seconds))s;\(samples) z \(Int(seconds * 100))"
    }

    static let legend = "nr, t=w tle;gest, WSZ=wszystkie;wynik;pomiary;p=palce min-max;t=ms tam-powrot;przebieg. "
        + "Obrot: y=kat glowny, x, z, przebieg co 50 ms w dziesiatkach stopni. "
        + "Odchylenie: k=kat, kierunek, s=skret, przebieg jak wyzej. "
        + "Dzgniecie: v, w=predkosc tam i z powrotem w cm/s, d=droga w mm, przebieg co 20 ms po 5 cm/s."

    /// Zwykle jedno zgłoszenie z całym logiem. Dopiero gdy spakowany log nie mieści się w adresie,
    /// dzieli go na możliwie mało równych części.
    static func issueURLs(header: String, lines: [String], title: String = "Log testu gestów") -> [URL] {
        issueURLs(header: header, lines: lines, topics: lines.map { _ in title }) { $0.first ?? title }
    }

    /// Każda część dostaje nazwę z tematów swoich wierszy.
    static func issueURLs(header: String, lines: [String], topics: [String], title: ([String]) -> String) -> [URL] {
        guard !lines.isEmpty else { return [] }
        for count in 1...lines.count {
            let size = (lines.count + count - 1) / count
            let parts = stride(from: 0, to: lines.count, by: size).map { Array(lines[$0..<min($0 + size, lines.count)]) }
            let addresses = parts.enumerated().map { index, part in
                address(header: header, lines: part, title: title(Array(topics[(index * size)..<(index * size + part.count)])) + (parts.count == 1 ? "" : ", część \(index + 1) z \(parts.count)"))
            }
            if addresses.allSatisfy({ $0.count <= maxURLLength }) { return addresses.compactMap { URL(string: $0) } }
        }
        return []
    }

    /// Jedno zgłoszenie albo nic, gdy się nie mieści. Zgłoszenie bez pomiarów mieści się zawsze.
    static func issueURL(header: String, lines: [String], title: String) -> URL? {
        let text = address(header: header, lines: lines, title: title)
        return text.count <= maxURLLength || lines.isEmpty ? URL(string: text) : nil
    }

    /// Log spakowany do formatu xz i zapisany znakami, których adres nie wydłuża.
    static func packed(_ lines: [String]) -> String {
        let data = Data(lines.joined(separator: "\n").utf8)
        guard let packed = try? (data as NSData).compressed(using: .lzma) else { return "" }
        return (packed as Data).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    private static func address(header: String, lines: [String], title: String) -> String {
        let body = "\(header)\nPróby i wpisy: \(lines.count). Log spakowany (xz, base64url):\n\n```\n\(packed(lines))\n```"
        return "https://github.com/strugo10/timer-masazysty/issues/new?title="
            + encode(title) + "&body=" + encode(body)
    }

    private static func encode(_ text: String) -> String {
        let allowed = CharacterSet(charactersIn:
            "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~,;:/")
        return text.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
    }
}

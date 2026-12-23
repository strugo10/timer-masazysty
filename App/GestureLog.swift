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

    /// Dzieli log na zgłoszenia mieszczące się w adresie.
    static func issueURLs(header: String, lines: [String]) -> [URL] {
        var parts: [[String]] = []
        for line in lines {
            if let last = parts.last, address(header: header, lines: last + [line], part: 99).count <= maxURLLength {
                parts[parts.count - 1].append(line)
            } else {
                parts.append([line])
            }
        }
        return parts.enumerated().compactMap { index, lines in
            URL(string: address(header: header, lines: lines, part: index + 1))
        }
    }

    private static func address(header: String, lines: [String], part: Int) -> String {
        let body = "\(header)\n\(legend)\n\n```\n\(lines.joined(separator: "\n"))\n```"
        return "https://github.com/strugo10/timer-masazysty/issues/new?title="
            + encode("Log testu gestów, część \(part)") + "&body=" + encode(body)
    }

    private static func encode(_ text: String) -> String {
        let allowed = CharacterSet(charactersIn:
            "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~,;:/")
        return text.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
    }
}

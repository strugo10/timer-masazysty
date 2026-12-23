import Foundation

/// Log prób i adresy zgłoszeń GitHub, które go przenoszą.
enum GestureLog {
    /// Najdłuższy adres zgłoszenia; dłuższe GitHub odrzuca.
    static let maxURLLength = 7000

    static func line(number: Int, expected: TurnGesture, attempt: TurnAttempt) -> String {
        let result: String
        switch attempt.outcome {
        case .recognized(let gesture): result = gesture == expected ? "OK" : gesture.id
        case .tooSmall: result = "MALY"
        case .noReturn: result = "BRAK_POWROTU"
        }
        return [
            "\(number)", expected.id, result,
            "y\(Int(attempt.peak))", "x\(Int(attempt.peakX))", "z\(Int(attempt.peakZ))",
            "p\(attempt.minFingers)-\(attempt.maxFingers)",
            "t\(attempt.outMs)-\(attempt.backMs)",
            attempt.trace.map(String.init).joined(separator: ",")
        ].joined(separator: ";")
    }

    static let legend = "nr;gest;wynik;y=kat glowny;x;z;p=palce min-max;t=ms tam-powrot;przebieg co 50 ms w dziesiatkach stopni"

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

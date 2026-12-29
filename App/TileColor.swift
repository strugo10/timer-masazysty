import Foundation

/// Kolory przycisków. Każdy ma dużą różnicę jasności z tekstem i ze swoją inwersją, co sprawdzają testy.
enum TileColor: String, CaseIterable, Codable {
    case yellow, blue, maroon, orange, purple, turquoise, lime, brown, pink, green
    case black, sky, red, white, navy, gray, beige, mint, olive

    var name: String {
        switch self {
        case .yellow: "Żółty"
        case .blue: "Niebieski"
        case .maroon: "Bordowy"
        case .orange: "Pomarańczowy"
        case .purple: "Fioletowy"
        case .turquoise: "Turkusowy"
        case .lime: "Limonkowy"
        case .brown: "Brązowy"
        case .pink: "Różowy"
        case .green: "Ciemnozielony"
        case .black: "Czarny"
        case .sky: "Błękitny"
        case .red: "Czerwony"
        case .white: "Biały"
        case .navy: "Granatowy"
        case .gray: "Ciemnoszary"
        case .beige: "Beżowy"
        case .mint: "Miętowy"
        case .olive: "Oliwkowy"
        }
    }

    /// Czerwony, zielony i niebieski od 0 do 1.
    var rgb: [Double] {
        switch self {
        case .yellow: [1, 0.83, 0]
        case .blue: [0.04, 0.31, 0.7]
        case .maroon: [0.5, 0, 0.16]
        case .orange: [1, 0.65, 0.2]
        case .purple: [0.36, 0.1, 0.6]
        case .turquoise: [0.2, 0.95, 0.95]
        case .lime: [0.7, 1, 0.1]
        case .brown: [0.36, 0.2, 0.07]
        case .pink: [1, 0.6, 0.8]
        case .green: [0, 0.36, 0.2]
        case .black: [0, 0, 0]
        case .sky: [0.6, 0.85, 1]
        case .red: [0.8, 0, 0]
        case .white: [1, 1, 1]
        case .navy: [0, 0.05, 0.3]
        case .gray: [0.25, 0.25, 0.25]
        case .beige: [0.95, 0.87, 0.7]
        case .mint: [0.6, 1, 0.75]
        case .olive: [0.3, 0.33, 0]
        }
    }

    var inverse: [Double] { rgb.map { 1 - $0 } }

    /// Ten sam kolor na czarnym tle, w razie potrzeby rozjaśniony. Po odwróceniu kolorów na iPhonie jest równie wyraźny na białym.
    var onBlack: [Double] {
        var result = rgb
        while !Self.isClear(result, on: [0, 0, 0]) { result = result.map { $0 + (1 - $0) * 0.05 } }
        return result
    }

    /// Ten sam kolor na białym tle, w razie potrzeby przyciemniony.
    var onWhite: [Double] {
        var result = rgb
        while !Self.isClear(result, on: [1, 1, 1]) { result = result.map { $0 * 0.95 } }
        return result
    }

    /// Główny przycisk: biały tekst jest na nim czytelny, a po odwróceniu kolorów czarny.
    static let accent = [0, 0.42, 0.45]

    /// Kontrast co najmniej 3 przed odwróceniem kolorów i po nim. Odwrócenie zmienia go nierówno.
    static func isClear(_ rgb: [Double], on ground: [Double]) -> Bool {
        contrast(rgb, ground) >= 3 && contrast(rgb.map { 1 - $0 }, ground.map { 1 - $0 }) >= 3
    }

    /// Kolory na start: dziewięć pierwszych timerów i timer dyktowany.
    static let timers: [TileColor] = [.yellow, .blue, .maroon, .orange, .purple, .turquoise, .lime, .brown, .pink, .green]
    static let stopwatches: [TileColor] = [.black, .sky, .red]

    /// Kolory do wyboru: własny i te, których nie ma żaden inny przycisk.
    /// Gdy timerów jest więcej niż kolorów, wszystkie są do wyboru.
    static func free(own: TileColor, used: [TileColor]) -> [TileColor] {
        let free = allCases.filter { $0 == own || !used.contains($0) }
        return free.count > 1 ? free : allCases
    }

    /// Kolor nowego przycisku: pierwszy, którego jeszcze nie ma, a potem po kolei od początku.
    static func next(used: [TileColor], number: Int) -> TileColor { allCases.first { !used.contains($0) } ?? allCases[number % allCases.count] }

    static func luminance(_ rgb: [Double]) -> Double {
        func linear(_ part: Double) -> Double { part <= 0.04045 ? part / 12.92 : pow((part + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(rgb[0]) + 0.7152 * linear(rgb[1]) + 0.0722 * linear(rgb[2])
    }

    static func contrast(_ a: [Double], _ b: [Double]) -> Double {
        let first = luminance(a), second = luminance(b)
        return (max(first, second) + 0.05) / (min(first, second) + 0.05)
    }

    /// Czy na tym tle lepiej widać czarny tekst niż biały.
    static func needsBlackText(on rgb: [Double]) -> Bool { contrast(rgb, [0, 0, 0]) >= contrast(rgb, [1, 1, 1]) }
}

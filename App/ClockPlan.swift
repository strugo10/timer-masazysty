import Foundation

/// Ustawienia gadającego zegara.
struct ClockSettings: Codable, Equatable {
    enum Quarters: String, CaseIterable, Codable {
        case none, half, all

        var name: String {
            switch self {
            case .none: "Wyłączone"
            case .half: "Tylko w połowie godziny"
            case .all: "Co kwadrans"
            }
        }
    }

    enum Way: String, CaseIterable, Codable {
        case voice, sounds, both, band

        var name: String {
            switch self {
            case .voice: "Głos"
            case .sounds: "Dźwięki"
            case .both: "Dźwięk, a potem głos"
            case .band: "Cisza, tylko wibracja opaski"
            }
        }
    }

    enum Style: String, CaseIterable, Codable {
        case natural, digital

        var name: String {
            switch self {
            case .natural: "Kwadrans po piętnastej"
            case .digital: "Piętnasta 15"
            }
        }
    }

    /// Zegar na ekranie głównym.
    enum Face: String, CaseIterable, Codable {
        case analog, digital, digitalWithAnalog, analogWithDigital
        case rainbow, ocean, sunset, meadow, neon, digitalRainbow

        var name: String {
            switch self {
            case .analog: "wskazówkowa"
            case .digital: "cyfrowa"
            case .digitalWithAnalog: "duża cyfrowa z małą wskazówkową"
            case .analogWithDigital: "duża wskazówkowa z małą cyfrową"
            case .rainbow: "tęczowa, każda godzina w innym kolorze"
            case .ocean: "ocean, niebieska"
            case .sunset: "zachód słońca, czerwono-fioletowa"
            case .meadow: "łąka, zielona"
            case .neon: "neonowa, różowo-zielona"
            case .digitalRainbow: "cyfrowa, każda cyfra w innym kolorze"
            }
        }

        /// Następna lub poprzednia tarcza, w kółko.
        func moved(by step: Int) -> Face {
            let all = Self.allCases, count = all.count
            return all[((all.firstIndex(of: self) ?? 0) + step + count) % count]
        }

        /// Kolory tarcz kolorowych, osobne dla ciemnego i jasnego wyglądu aplikacji. Pozostałe tarcze są w kolorze tekstu.
        func colors(isDark: Bool) -> Colors? { isDark ? darkColors : lightColors }

        private var darkColors: Colors? {
            switch self {
            case .rainbow: Colors(inner: [0.03, 0.03, 0.03], outer: [0, 0, 0], ring: nil, text: [1, 1, 1], hour: [1, 1, 1], minute: [1, 0.85, 0.2])
            case .ocean: Colors(inner: [0, 0.27, 0.5], outer: [0, 0.08, 0.28], ring: [0.35, 0.85, 1], text: [1, 1, 1], hour: [1, 0.85, 0.2], minute: [0.6, 1, 0.9])
            case .sunset: Colors(inner: [0.62, 0.16, 0.08], outer: [0.26, 0.03, 0.33], ring: [1, 0.68, 0.25], text: [1, 0.93, 0.8], hour: [1, 1, 1], minute: [1, 0.83, 0.25])
            case .meadow: Colors(inner: [0.02, 0.27, 0.09], outer: [0, 0.12, 0.05], ring: [0.6, 0.93, 0.35], text: [0.92, 1, 0.78], hour: [1, 0.85, 0.3], minute: [0.75, 1, 0.65])
            case .neon: Colors(inner: [0, 0, 0], outer: [0, 0, 0], ring: [1, 0.45, 0.88], text: [0.4, 1, 0.5], hour: [0.3, 0.95, 1], minute: [1, 1, 0.3])
            default: nil
            }
        }

        private var lightColors: Colors? {
            switch self {
            case .rainbow: Colors(inner: [1, 1, 1], outer: [1, 1, 1], ring: nil, text: [0, 0, 0], hour: [0, 0, 0], minute: [0.55, 0, 0.45])
            case .ocean: Colors(inner: [0.9, 0.97, 1], outer: [0.66, 0.87, 1], ring: [0, 0.3, 0.6], text: [0, 0.1, 0.35], hour: [0.6, 0.12, 0], minute: [0, 0.22, 0.55])
            case .sunset: Colors(inner: [1, 0.95, 0.75], outer: [1, 0.78, 0.63], ring: [0.55, 0.08, 0.22], text: [0.33, 0, 0.24], hour: [0.45, 0, 0.38], minute: [0.55, 0.08, 0.04])
            case .meadow: Colors(inner: [1, 1, 0.8], outer: [0.75, 0.96, 0.62], ring: [0, 0.36, 0.1], text: [0, 0.24, 0.07], hour: [0.6, 0, 0.12], minute: [0, 0.18, 0.5])
            case .neon: Colors(inner: [1, 1, 1], outer: [0.95, 0.95, 1], ring: [0.75, 0, 0.55], text: [0.25, 0, 0.6], hour: [0, 0.3, 0.65], minute: [0.7, 0, 0.32])
            default: nil
            }
        }

        struct Colors {
            /// Środek i brzeg tarczy.
            let inner: [Double], outer: [Double]
            /// Brak oznacza dwanaście kolorów tęczy.
            let ring: [Double]?
            let text: [Double], hour: [Double], minute: [Double]
        }

        static func rainbow(isDark: Bool) -> [[Double]] { isDark ? rainbowColors : darkRainbow }

        /// Te same kolory przyciemnione na białą tarczę.
        private static let darkRainbow: [[Double]] = rainbowColors.map { color in
            var result = color
            while TileColor.contrast(result, [1, 1, 1]) < 4.5 { result = result.map { $0 * 0.95 } }
            return result
        }

        /// Dwanaście kolorów tęczy, po jednym na godzinę. Wszystkie są wyraźne na czarnym tle.
        private static let rainbowColors: [[Double]] = [
            [1, 0.5, 0.5], [1, 0.58, 0.2], [1, 0.68, 0.15], [1, 0.87, 0.2], [0.75, 0.95, 0.2], [0.35, 0.9, 0.35],
            [0.2, 0.9, 0.65], [0.25, 0.88, 0.95], [0.35, 0.7, 1], [0.55, 0.58, 1], [0.8, 0.5, 1], [1, 0.55, 0.85]
        ]
    }

    var face: Face?
    var isOn = false
    var hours = true
    var quarters = Quarters.all
    /// Pierwsza i ostatnia zapowiadana godzina. Równe oznaczają całą dobę.
    var from = 7
    var to = 22
    var duringSession = false
    var way = Way.voice
    /// Identyfikator głosu iOS. Brak oznacza domyślny polski.
    var voice: String?
    /// Procent pełnej prędkości, jak w VoiceOverze.
    var rate = 70
    var style = Style.natural
    var is24h = true
    var sound = ClockSound.kominkowy
    /// Po melodii uderzenia, które mówią, która jest godzina.
    var strikes = true
    /// Głośność dźwięków, w procentach.
    var volume = 100
    /// Głośność głosu syntezatora. Brak oznacza taką samą jak dźwięków, bo do wersji 4.3 była wspólna.
    var voiceVolume: Int?
    var speech: Int { voiceVolume ?? volume }
    var band = true

    static let rates = Array(stride(from: 20, through: 100, by: 5))
    static let volumes = Array(stride(from: 10, through: 100, by: 10))

    private static let key = "clock"

    static var current: ClockSettings {
        get {
            // Pola dodane w nowszej wersji dostają wartości domyślne.
            let saved = UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(JSONValue.self, from: $0) }
            return JSONValue.merged(ClockSettings(), saved) ?? ClockSettings()
        }
        set {
            if let data = try? JSONEncoder().encode(newValue) { UserDefaults.standard.set(data, forKey: key) }
        }
    }
}

/// Zestawy dźwięków zegara. Każdy ma melodię na kwadranse i na pełną godzinę oraz uderzenie, które liczy godziny.
enum ClockSound: String, CaseIterable, Codable {
    case kominkowy, kuranty, kukulka, kalimba, elektroniczny

    var name: String {
        switch self {
        case .kominkowy: "Zegar kominkowy"
        case .kuranty: "Kuranty z wieży"
        case .kukulka: "Kukułka"
        case .kalimba: "Kalimba"
        case .elektroniczny: "Zegarek elektroniczny"
        }
    }

    /// Kolejne pliki do sklejenia.
    func parts(hour: Int, minute: Int, strikes: Bool) -> [String] {
        guard minute / 15 == 0 else { return ["zegar-\(rawValue)-\(minute / 15)"] }
        // Po południu, od dwunastej do północy, melodia schodzi w dół.
        let melody = "zegar-\(rawValue)-\(hour < 12 ? "g" : "p")"
        guard strikes else { return [melody] }
        let marks = ClockPlan.strikes(hour)
        let hits = marks.enumerated().map { index, mark -> String in
            // Ostatnie uderzenie ma pełne wybrzmienie.
            let isLast = index == marks.count - 1
            let end = isLast ? "k" : mark == 1 ? "b" : ""
            return "zegar-\(rawValue)-\(mark == 1 ? "" : "\(mark)")\(end)"
        }
        return [melody] + hits
    }

    /// Tworzy plik dla odtwarzacza i powiadomienia, i zwraca jego nazwę.
    func prepare(hour: Int, minute: Int, strikes: Bool) -> String? {
        let parts = parts(hour: hour, minute: minute, strikes: strikes)
        guard parts.count > 1 else { return parts[0] + ".wav" }
        let name = "zegar-\(rawValue)-rzymska-\(hour % 24).wav"
        if FileManager.default.fileExists(atPath: SoundFolder.url.appendingPathComponent(name).path) { return name }
        let files = parts.compactMap { part in
            Bundle.main.url(forResource: part, withExtension: "wav").flatMap { try? Data(contentsOf: $0) }
        }
        guard files.count == parts.count, let joined = Wav.joined(files) else { return nil }
        return SoundFolder.save(joined, as: name) ? name : nil
    }
}

/// Kiedy zegar się odzywa i co wtedy mówi.
enum ClockPlan {
    struct Slot: Equatable {
        let date: Date
        let hour: Int
        let minute: Int
    }

    static func hour12(_ hour: Int) -> Int { hour % 12 == 0 ? 12 : hour % 12 }

    /// Uderzenia jak rzymskie cyfry, od największej: 12 to dziesięć, jeden, jeden, a 7 to pięć, jeden, jeden.
    /// Bez odejmowania, więc 9 to pięć i cztery razy jeden.
    static func strikes(_ hour: Int) -> [Int] {
        let count = hour12(hour), rest = count % 10
        return Array(repeating: 10, count: count / 10) + Array(repeating: 5, count: rest / 5) + Array(repeating: 1, count: rest % 5)
    }

    static func isActive(hour: Int, minute: Int, _ settings: ClockSettings) -> Bool {
        switch minute {
        case 0: guard settings.hours else { return false }
        case 30: guard settings.quarters != .none else { return false }
        default: guard settings.quarters == .all else { return false }
        }
        let now = hour * 60 + minute, from = settings.from * 60, to = settings.to * 60
        if from == to { return true }
        return from < to ? (from...to).contains(now) : now >= from || now <= to
    }

    /// Najbliższe zapowiedzi po podanej chwili.
    static func slots(after date: Date, count: Int, _ settings: ClockSettings, calendar: Calendar = .current) -> [Slot] {
        var slots: [Slot] = []
        // Strefy czasowe różnią się o wielokrotność kwadransa.
        var time = (date.timeIntervalSince1970 / 900).rounded(.down) * 900
        for _ in 0..<96 * 2 where slots.count < count {
            time += 900
            let next = Date(timeIntervalSince1970: time)
            let parts = calendar.dateComponents([.hour, .minute], from: next)
            guard let hour = parts.hour, let minute = parts.minute, isActive(hour: hour, minute: minute, settings) else { continue }
            slots.append(Slot(date: next, hour: hour, minute: minute))
        }
        return slots
    }

    // MARK: Mowa

    private static let names = [
        "zerowa", "pierwsza", "druga", "trzecia", "czwarta", "piąta", "szósta", "siódma", "ósma", "dziewiąta", "dziesiąta",
        "jedenasta", "dwunasta", "trzynasta", "czternasta", "piętnasta", "szesnasta", "siedemnasta", "osiemnasta", "dziewiętnasta",
        "dwudziesta", "dwudziesta pierwsza", "dwudziesta druga", "dwudziesta trzecia"
    ]

    /// Np. piętnasta albo trzecia.
    static func name(_ hour: Int, is24h: Bool) -> String { names[is24h ? hour % 24 : hour12(hour)] }

    /// Np. po piętnastej, do drugiej.
    static func inflected(_ hour: Int, is24h: Bool) -> String {
        name(hour, is24h: is24h).split(separator: " ").map { word -> String in
            String(word.dropLast()) + (word.hasSuffix("ga") ? "iej" : "ej")
        }.joined(separator: " ")
    }

    static func text(hour: Int, minute: Int, _ settings: ClockSettings) -> String {
        let is24h = settings.is24h
        if minute == 0 { return hour == 0 ? "Północ" : "Godzina \(name(hour, is24h: is24h))" }
        if settings.style == .natural {
            let next = (hour + 1) % 24
            switch minute {
            case 15: return "Kwadrans po \(hour == 0 ? "północy" : inflected(hour, is24h: is24h))"
            case 30: return "Wpół do \(next == 0 ? "północy" : inflected(next, is24h: is24h))"
            case 45: return "Za kwadrans \(next == 0 ? "północ" : name(next, is24h: is24h))"
            default: break
            }
        }
        let start = hour == 0 ? "zero" : name(hour, is24h: is24h)
        return start.prefix(1).uppercased() + start.dropFirst() + (minute < 10 ? " zero \(minute)" : " \(minute)")
    }

    static func digits(hour: Int, minute: Int) -> String { "\(hour):\(minute < 10 ? "0" : "")\(minute)" }

    // MARK: Opaska

    /// Godzina jest zapisana jak minuty w timerze: piątki, a potem jedynki, w zegarze 12-godzinnym.
    /// Kwadrans to stuknięcie i tyle bzyknięć, który to kwadrans. Godzina nigdy się tak nie układa.
    static func beats(hour: Int, minute: Int, _ settings: BandSettings) -> [BandBeat] {
        if minute >= 15 { return [.short, .buzzes(minute / 15)] }
        let hour = hour12(hour)
        return BandPlan.signal(Array(repeating: .five, count: hour / 5) + Array(repeating: .minute, count: hour % 5), settings)
    }
}

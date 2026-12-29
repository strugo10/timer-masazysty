import Foundation

/// Stan opaski. Brak wartości oznacza, że opaska jej nie podała.
struct BandState: Equatable {
    var worn: Bool?
    var charging: Bool?
    /// Odpowiedź na nasze pytanie, a nie zmiana.
    var isAnswer = false
}

/// Poziom baterii w procentach. Opaska nie zawsze mówi, czy się ładuje.
struct BandBattery: Equatable {
    var level: Int
    var isCharging: Bool?

    init?(level: Int, isCharging: Bool? = nil) {
        guard (0...100).contains(level) else { return nil }
        self.level = level
        self.isCharging = isCharging
    }

    var spoken: String { "\(level) procent\(isCharging == true ? ", ładuje się" : "")" }
}

/// Bieżące liczniki opaski, przysyłane mniej więcej co sekundę.
struct BandLive: Equatable {
    var steps: Int?
    var activity: Int?
    var pulse: Int?
}

/// To, co opaska przysyła sama z siebie: dotknięcia przycisków, zdjęcie z ręki i liczniki ruchu.
/// Surowych dotknięć ekranu ani odczytów żyroskopu ten protokół nie zna.
enum BandEvent: Equatable {
    enum Key: String {
        case play, pause, previous, next, louder, quieter

        var name: String {
            switch self {
            case .play: "odtwarzaj"
            case .pause: "wstrzymaj"
            case .previous: "poprzedni utwór"
            case .next: "następny utwór"
            case .louder: "głośniej"
            case .quieter: "ciszej"
            }
        }
    }

    case reject, ignore, dismissed, opened
    case findPhone, findPhoneEnded, foundBand
    case musicOpened, key(Key)
    case silentMode, workout, weather
    case state(BandState), live(BandLive), battery(BandBattery)
    case other(Int, Int)

    var name: String {
        switch self {
        case .reject: "odrzucenie połączenia"
        case .ignore: "wyciszenie połączenia"
        case .dismissed: "usunięcie wiadomości"
        case .opened: "otwórz na telefonie"
        case .findPhone: "szukanie telefonu"
        case .findPhoneEnded: "koniec szukania telefonu"
        case .foundBand: "opaska znaleziona"
        case .musicOpened: "otwarcie ekranu muzyki"
        case .key(let key): "muzyka, \(key.name)"
        case .silentMode: "tryb cichy telefonu"
        case .workout: "trening"
        case .weather: "pytanie opaski o pogodę"
        case .state(let state):
            state.worn == true ? "opaska na ręce" : state.worn == false ? "opaska zdjęta" : "stan opaski"
        case .live: "liczniki ruchu"
        case .battery(let battery): "bateria, \(battery.spoken)"
        case .other(let type, let subtype): "nieznany sygnał \(type)/\(subtype)"
        }
    }

    /// Głośność, którą aplikacja podaje opasce. Opaska odsyła większą albo mniejszą.
    static let volume = 50

    /// Nil dla odpowiedzi na nasze polecenia i dla tego, co obsługuje samo połączenie.
    init?(_ command: [Int: Proto.Value]) {
        guard let type = command.number(1) else { return nil }
        let subtype = command.number(2) ?? 0
        // Samo potwierdzenie polecenia, bez treści.
        if command.number(100) != nil, command.keys.allSatisfy({ [1, 2, 100].contains($0) }) { return nil }
        func part(_ field: Int) -> [Int: Proto.Value]? { command.bytes(field).flatMap(Proto.parse) }
        let system = part(4)
        switch (type, subtype) {
        case (2, 1):
            // 1 oznacza ładowanie, 2 jego brak.
            guard let power = system?.bytes(2).flatMap(Proto.parse)?.bytes(1).flatMap(Proto.parse), let level = power.number(1),
                  let battery = BandBattery(level: level, isCharging: power.number(2).map { $0 == 1 }) else { return nil }
            self = .battery(battery)
        case (1, _), (2, 2): return nil
        case (7, 1): self = .dismissed
        case (7, 2): self = .reject
        case (7, 5): self = .ignore
        case (7, 8): self = .opened
        case (2, 17): self = (system?.number(5) ?? 0) == 0 ? .findPhone : .findPhoneEnded
        case (2, 18): self = .foundBand
        case (2, 43), (2, 45): self = .silentMode
        case (2, 78):
            let state = system?.bytes(48).flatMap(Proto.parse)
            self = .state(BandState(worn: state?.number(3).map { $0 != 0 }, charging: state?.number(1).map { $0 != 0 }, isAnswer: true))
        case (2, 79):
            // 1 oznacza tak, 2 nie. Opaska podaje tylko to, co się zmieniło.
            let state = system?.bytes(49).flatMap(Proto.parse)
            self = .state(BandState(worn: state?.number(2).map { $0 == 1 }, charging: state?.number(1).map { $0 == 1 }))
        case (8, 26), (8, 30): self = .workout
        case (8, 47):
            let live = part(10)?.bytes(39).flatMap(Proto.parse)
            self = .live(BandLive(steps: live?.number(1), activity: live?.number(3), pulse: live?.number(4)))
        case (10, 3): self = .weather
        case (18, 0): self = .musicOpened
        case (18, 2):
            let key = part(20)?.bytes(2).flatMap(Proto.parse)
            switch key?.number(1) ?? 0 {
            case 0: self = .key(.play)
            case 1: self = .key(.pause)
            case 3: self = .key(.previous)
            case 4: self = .key(.next)
            case 5: self = .key((key?.number(2) ?? 0) > Self.volume ? .louder : .quieter)
            default: self = .other(type, subtype)
            }
        default: self = .other(type, subtype)
        }
    }
}

/// Prośby do opaski, które nie są wibracjami.
enum BandRequest {
    /// Czy opaska jest na ręce.
    case state
    /// Liczniki kroków i tętna na bieżąco.
    case live(Bool)
    /// Kończy szukanie telefonu, żeby opaska wróciła do zwykłego ekranu.
    case endFindPhone
    /// Poziom baterii.
    case battery
    /// Opaska wibruje, żeby dało się ją znaleźć, albo przestaje.
    case findBand(Bool)
    /// Treść ekranu muzyki. Bez niej opaska nie pokazuje przycisków.
    case music(isPlaying: Bool, track: String = "tricky timer")

    var name: String {
        switch self {
        case .state: "pytanie o noszenie"
        case .live(let on): on ? "liczniki włączone" : "liczniki wyłączone"
        case .endFindPhone: "koniec szukania telefonu"
        case .battery: "pytanie o baterię"
        case .findBand(let on): on ? "szukanie opaski" : "koniec szukania opaski"
        case .music: "ekran muzyki"
        }
    }

    var body: [UInt8] {
        func command(_ type: Int, _ subtype: Int) -> [UInt8] { Proto.number(1, type) + Proto.number(2, subtype) }
        switch self {
        case .state: return command(2, 78)
        case .live(let on): return command(8, on ? 45 : 46)
        case .endFindPhone: return command(2, 17) + Proto.bytes(4, Proto.number(5, 1))
        case .battery: return command(2, 1)
        case .findBand(let on): return command(2, 18) + Proto.bytes(4, Proto.number(5, on ? 0 : 1))
        case .music(let isPlaying, let track):
            var info: [UInt8] = Proto.number(1, isPlaying ? 1 : 2)
            info += Proto.number(2, BandEvent.volume)
            info += Proto.bytes(4, Array(String(track.prefix(40)).utf8))
            info += Proto.bytes(5, Array("iPhone".utf8))
            info += Proto.number(6, 0)
            info += Proto.number(7, 600)
            return command(18, 1) + Proto.bytes(20, Proto.bytes(1, info))
        }
    }
}

/// To, co można zrobić opaską i czemu można przypisać czynność.
enum BandButton: String, CaseIterable, Codable {
    case reject, ignore, answerReject, answerIgnore, wave, putOn, takenOff, findPhone, play, next, previous

    static let signal: [BandButton] = [.reject, .ignore]
    static let answers: [BandButton] = [.answerReject, .answerIgnore]
    static let moves: [BandButton] = [.wave, .takenOff, .putOn]
    static let others: [BandButton] = [.findPhone, .play, .next, .previous]

    var name: String {
        switch self {
        case .reject, .answerReject: "Stuknięcie w dole ekranu"
        case .ignore, .answerIgnore: "Stuknięcie w górze ekranu"
        case .wave: "Machanie ręką"
        case .putOn: "Założenie opaski"
        case .takenOff: "Zdjęcie opaski"
        case .findPhone: "Szukanie telefonu"
        case .play: "Muzyka: odtwarzaj lub wstrzymaj"
        case .next: "Muzyka: następny"
        case .previous: "Muzyka: poprzedni"
        }
    }

    init?(_ event: BandEvent) {
        switch event {
        case .findPhone: self = .findPhone
        case .reject: self = .reject
        case .ignore: self = .ignore
        case .state(let state):
            guard !state.isAnswer, let worn = state.worn else { return nil }
            self = worn ? .putOn : .takenOff
        case .key(.play), .key(.pause): self = .play
        case .key(.next): self = .next
        case .key(.previous): self = .previous
        default: return nil
        }
    }
}

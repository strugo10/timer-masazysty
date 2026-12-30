import Foundation

/// Opaski firmy Huami, sparowane w Zepp Life albo Zepp: Mi Smart Band 4 i podobne. Wibracje i połączenia przyjmują bez klucza.
/// Tą samą, standardową usługą alarmu steruje się też niektórymi opaskami innych firm. Zapis poleceń za projektem Gadgetbridge i biblioteką miband4.
enum BandHuami {
    static let alertService = "1802", alertLevel = "2A06"
    static let messageService = "1811", newAlert = "2A46"
    static let mainService = "FEE0"
    static let events = "00000010-0000-3512-2118-0009AF100700"
    static let steps = "00000007-0000-3512-2118-0009AF100700"
    static let settings = "00000003-0000-3512-2118-0009AF100700"
    /// Poziom baterii, a w opaskach innych firm jego standardowa cecha.
    static let battery = "00000006-0000-3512-2118-0009AF100700", commonBattery = "2A19"
    /// Służy też do wgrywania oprogramowania, dlatego aplikacja wysyła tu wyłącznie polecenie restartu.
    static let firmware = "00001531-0000-3512-2118-0009AF100700"
    static let restart: [UInt8] = [5]
    static let login = "00000009-0000-3512-2118-0009AF100700"

    /// Jak wywołać wibrację. Opaski tej rodziny różnią się tym, co przyjmują.
    enum Way: String, Codable, CaseIterable {
        /// Jedno polecenie z długością, przerwą i liczbą wibracji.
        case pattern
        /// Włączanie i wyłączanie alarmu. Rytm odmierza iPhone.
        case mild, high, alarm

        var name: String {
            switch self {
            case .pattern: "Wzór w jednym poleceniu"
            case .mild: "Włączanie i wyłączanie, alarm słaby"
            case .high: "Włączanie i wyłączanie, alarm mocny"
            case .alarm: "Włączanie i wyłączanie, szukanie opaski"
            }
        }

        var level: UInt8 {
            switch self {
            case .pattern: 0xFF
            case .mild: 1
            case .high: 2
            case .alarm: 3
            }
        }
    }

    static let stop: [UInt8] = [0]

    /// Znacznik, długość i przerwa od młodszego bajtu, liczba powtórzeń.
    static func pattern(on: Int, off: Int, count: Int) -> [UInt8] {
        let on = min(max(on, 20), 60_000), off = min(max(off, 20), 60_000)
        return [0xFF, UInt8(on & 255), UInt8(on >> 8), UInt8(off & 255), UInt8(off >> 8), UInt8(min(max(count, 1), 255))]
    }

    /// Połączenie na ekranie opaski, które można odrzucić albo wyciszyć.
    static func call(_ text: String) -> [UInt8] { [3, 1] + short(text) }
    static let endCall: [UInt8] = [3, 0]

    /// Wiadomość. Trzy znaki nowej linii zostawiają miejsce na ikonę i godzinę.
    static func message(_ text: String) -> [UInt8] { [5, 1] + short("tricky timer\n\n\n" + text) }

    /// Po znalezieniu telefonu opaska wraca do zwykłego ekranu.
    static let endFindPhone: [UInt8] = [6, 0x14, 0, 1]

    /// Długi napis nie zmieściłby się w jednym zapisie. Cięcie wypada między literami.
    private static func short(_ text: String) -> [UInt8] {
        var result: [UInt8] = []
        for letter in text {
            let bytes = Array(String(letter).utf8)
            if result.count + bytes.count > 100 { break }
            result += bytes
        }
        return result
    }

    // MARK: Zdarzenia

    static func event(_ data: [UInt8]) -> BandEvent? {
        guard let kind = data.first else { return nil }
        switch kind {
        case 4: return .other(4, 0)
        case 6: return .state(BandState(worn: false))
        case 7: return .reject
        case 9: return .ignore
        case 8: return .findPhone
        case 15: return .findPhoneEnded
        case 11: return .other(11, 0)
        case 16: return .silentMode
        case 20: return .workout
        case 0xFE:
            switch data.count > 1 ? data[1] : 255 {
            case 0: return .key(.play)
            case 1: return .key(.pause)
            case 3: return .key(.next)
            case 4: return .key(.previous)
            case 5: return .key(.louder)
            case 6: return .key(.quieter)
            case 0xE0: return .musicOpened
            default: return nil
            }
        // Zaśnięcie, obudzenie, cel kroków, budziki i ustalanie długości pakietów.
        default: return nil
        }
    }

    /// Licznik kroków z dwóch bajtów po znaczniku.
    static func live(_ data: [UInt8]) -> BandLive? { data.count >= 3 ? BandLive(steps: Int(data[1]) | Int(data[2]) << 8) : nil }

    /// Znacznik, procenty i stan: zero to zwykłe działanie, inna wartość ładowanie.
    static func battery(_ data: [UInt8]) -> BandBattery? {
        guard data.count >= 2 else { return nil }
        return BandBattery(level: Int(data[1]), isCharging: data.count > 2 ? data[2] != 0 : nil)
    }

    // MARK: Logowanie, tylko gdy opaska ma zapisany klucz

    enum Login: Equatable { case answer([UInt8]), done, refused }

    static let askNumber: [UInt8] = [0x82, 0, 2, 1, 0]

    static func login(_ data: [UInt8], encrypt: ([UInt8]) -> [UInt8]) -> Login? {
        guard data.count >= 3, data[0] == 0x10 else { return nil }
        switch data[1] & 15 {
        case 2: return data[2] == 1 && data.count >= 19 ? .answer([0x83, 0] + encrypt(Array(data[3..<19]))) : .refused
        case 3: return data[2] == 1 ? .done : .refused
        default: return nil
        }
    }

    /// Bez pomiaru: krótkie bzyknięcia, bo opaska robi je dowolnie długie.
    static let timing = BandTiming(first: 60, period: 550, buzz: 280, lag: 0)
    /// Najkrótsza wibracja, którą dobrze czuć, w milisekundach.
    static let tap = 80
}

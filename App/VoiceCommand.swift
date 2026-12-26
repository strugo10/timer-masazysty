import Foundation

/// Polecenie głosowe po polsku, np. „ustaw timer na 1 godzinę i 35 minut” albo „alarm o 15:30”.
enum VoiceCommand: Equatable {
    case timer(seconds: Int)
    case alarm(hour: Int, minute: Int)
    case extend(seconds: Int)
    case stop, pause, resume, left, clock

    static let longest = 24 * 3600 - 1

    static func parse(_ text: String) -> VoiceCommand? {
        let words = self.words(text)
        func has(_ starts: String...) -> Bool { words.contains { word in starts.contains { word.hasPrefix($0) } } }
        if has("dodaj", "przedłuż", "wydłuż") { return duration(words).map { .extend(seconds: $0) } }
        if has("wstrzym", "pauz") { return .pause }
        if has("wznów", "kontynu") { return .resume }
        if has("zatrzym", "zakończ", "anuluj", "wyłącz") || words.contains("stop") { return .stop }
        if has("ile") { return .left }
        if has("która") { return .clock }
        if let time = clockTime(words) { return .alarm(hour: time.0, minute: time.1) }
        return duration(words).map { .timer(seconds: $0) }
    }

    /// Ile sekund zostało do najbliższej takiej godziny.
    static func seconds(until hour: Int, _ minute: Int, from date: Date, calendar: Calendar = .current) -> Int? {
        calendar.nextDate(after: date, matching: DateComponents(hour: hour, minute: minute, second: 0), matchingPolicy: .nextTime)
            .map { max(1, Int($0.timeIntervalSince(date).rounded())) }
    }

    /// Małe litery, bez znaków przestankowych, z liczbą oddzieloną od jednostki.
    private static func words(_ text: String) -> [String] {
        let letters = Array(text.lowercased())
        var result = ""
        for (index, letter) in letters.enumerated() {
            let before = index > 0 ? letters[index - 1] : " ", after = index + 1 < letters.count ? letters[index + 1] : " "
            if letter.isLetter || letter.isNumber {
                if letter.isLetter && before.isNumber || letter.isNumber && before.isLetter { result += " " }
                result.append(letter)
            } else if before.isNumber, after.isNumber, ":.,".contains(letter) {
                result += letter == ":" ? ":" : "."
            } else {
                result += " "
            }
        }
        return result.split(separator: " ").map(String.init)
    }

    // MARK: Czas trwania

    private static let numbers: [String: Double] = [
        "zero": 0, "jeden": 1, "jedną": 1, "jedna": 1, "jedno": 1, "dwa": 2, "dwie": 2, "trzy": 3, "cztery": 4, "pięć": 5, "sześć": 6,
        "siedem": 7, "osiem": 8, "dziewięć": 9, "dziesięć": 10, "jedenaście": 11, "dwanaście": 12, "trzynaście": 13,
        "czternaście": 14, "piętnaście": 15, "szesnaście": 16, "siedemnaście": 17, "osiemnaście": 18, "dziewiętnaście": 19,
        "dwadzieścia": 20, "trzydzieści": 30, "czterdzieści": 40, "pięćdziesiąt": 50, "sześćdziesiąt": 60, "siedemdziesiąt": 70,
        "osiemdziesiąt": 80, "dziewięćdziesiąt": 90, "sto": 100, "pół": 0.5, "półtorej": 1.5, "półtora": 1.5
    ]

    private static func number(_ word: String) -> Double? { numbers[word] ?? Double(word).flatMap { $0.isFinite ? $0 : nil } }

    private static func seconds(in word: String) -> Double? {
        if word.hasPrefix("godz") || word == "h" { return 3600 }
        if word.hasPrefix("kwadrans") { return 900 }
        if word == "min" || word == "m" || word.hasPrefix("minut") && !word.hasPrefix("minutni") { return 60 }
        if word == "s" || word.hasPrefix("sek") { return 1 }
        return nil
    }

    private static func duration(_ words: [String]) -> Int? {
        var total = 0.0, current: Double?, last: Double?
        for word in words {
            if let value = number(word) {
                current = (current ?? 0) + value
            } else if let unit = seconds(in: word) {
                // „Godzinę” bez liczby to jedna godzina.
                total += (current ?? 1) * unit
                current = nil
                last = unit
            }
        }
        if let current {
            if current == 0.5, let last {
                // Godzinę i pół.
                total += last / 2
            } else {
                // Sama liczba to minuty, a po minutach sekundy.
                total += current * (last == 60 ? 1 : 60)
            }
        }
        let seconds = Int(total.rounded())
        return (1...longest).contains(seconds) ? seconds : nil
    }

    // MARK: Godzina

    private static func clockTime(_ words: [String]) -> (Int, Int)? {
        let isLater = words.contains("wieczorem") || words.contains("południu")
        func result(_ hour: Int, _ minute: Int) -> (Int, Int)? {
            guard (0..<24).contains(hour), (0..<60).contains(minute) else { return nil }
            return (isLater && hour < 12 ? hour + 12 : hour, minute)
        }
        func pair(_ word: String, _ separator: Character) -> (Int, Int)? {
            let parts = word.split(separator: separator)
            guard parts.count == 2, parts[1].count == 2, let hour = Int(parts[0]), let minute = Int(parts[1]) else { return nil }
            return result(hour, minute)
        }
        for word in words { if let time = pair(word, ":") { return time } }
        /// Liczba minut zapisana od podanego słowa.
        func minutes(from index: Int) -> Int {
            var total = 0.0
            for word in words.dropFirst(index) {
                guard let value = number(word), value >= 1 || value == 0 else { break }
                total += value
            }
            return Int(total)
        }
        for index in words.indices where ["o", "na", "do"].contains(words[index]) {
            var next = index + 1
            if next < words.count, words[next].hasPrefix("godzin") { next += 1 }
            guard next < words.count else { continue }
            if let spoken = ordinal(words, at: next) {
                // Wpół do ósmej.
                if words[index] == "do", index > 0, words[index - 1].hasSuffix("pół") { return result((spoken.hour + 23) % 24, 30) }
                if words[index] != "do" { return result(spoken.hour, minutes(from: next + spoken.length)) }
            }
            guard words[index] == "o" else { continue }
            if let time = pair(words[next], ".") { return time }
            if let hour = Int(words[next]), next + 1 == words.count || seconds(in: words[next + 1]) == nil { return result(hour, minutes(from: next + 1)) }
        }
        return nil
    }

    /// Godzina słowami: o siódmej, na dwudziestą pierwszą.
    private static func ordinal(_ words: [String], at index: Int) -> (hour: Int, length: Int)? {
        for length in [2, 1] where index + length <= words.count {
            let spoken = words[index..<index + length].joined(separator: " ")
            for hour in 0..<24 {
                let name = ClockPlan.name(hour, is24h: true)
                let object = name.split(separator: " ").map { String($0.dropLast()) + "ą" }.joined(separator: " ")
                if spoken == ClockPlan.inflected(hour, is24h: true) || spoken == object { return (hour, length) }
            }
        }
        return nil
    }
}

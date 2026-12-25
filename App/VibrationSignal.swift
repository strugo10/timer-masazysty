import Foundation

// Analiza wibracji opaski odczytanej przez iPhone'a. Bez czujników, żeby dało się ją sprawdzić w testach.

/// Skąd pochodzi odczyt: z czujnika ruchu albo z jednego z pasm mikrofonu.
enum VibrationChannel: String, CaseIterable, Codable {
    case motion, low, middle, high
    /// Wąskie pasmo dokładnie na tonie silnika tej opaski, znalezionym przy ustawianiu czułości.
    case tuned

    var name: String {
        switch self {
        case .motion: "czujnik ruchu"
        case .low: "mikrofon, niskie tony"
        case .middle: "mikrofon, średnie tony"
        case .high: "mikrofon, wyższe tony"
        case .tuned: "mikrofon dostrojony do opaski"
        }
    }

    /// Środek pasma w hercach. Silniki opasek drgają zwykle od 130 do 300 razy na sekundę.
    var center: Double? {
        switch self {
        case .motion, .tuned: nil
        case .low: 150
        case .middle: 215
        case .high: 310
        }
    }

    /// Najmniejsze tło, poniżej którego odczyt to tylko zaokrąglenia czujnika.
    var floor: Double { self == .motion ? 0.0005 : 0.000002 }
}

/// Siła wibracji w krótkim odcinku. Czas liczony od uruchomienia telefonu, wspólny dla czujników i poleceń opaski.
struct VibrationFrame {
    let time: Double
    let value: Double
}

/// Filtr przepuszczający wąskie pasmo.
struct BandPass {
    private let b0, a1, a2: Double
    private var x1 = 0.0, x2 = 0.0, y1 = 0.0, y2 = 0.0

    init(center: Double, width q: Double, rate: Double) {
        let angle = 2 * .pi * center / rate, alpha = sin(angle) / (2 * q), a0 = 1 + alpha
        b0 = alpha / a0
        a1 = -2 * cos(angle) / a0
        a2 = (1 - alpha) / a0
    }

    mutating func next(_ x: Double) -> Double {
        let y = b0 * (x - x2) - a1 * y1 - a2 * y2
        (x2, x1, y2, y1) = (x1, x, y1, y)
        return y
    }
}

/// Zamienia dźwięk na siłę w pasmach co 10 ms. Samego dźwięku nigdzie nie zapisuje.
struct MicrophoneBands {
    private struct Band {
        let channel: VibrationChannel
        var first, second: BandPass
        var sum = 0.0
    }

    private let rate: Double
    private let size: Int
    private var bands: [Band]
    private var count = 0

    init(rate: Double, tuned: Double? = nil) {
        self.rate = rate
        size = max(1, Int(rate * VibrationAnalysis.step))
        bands = VibrationChannel.allCases.compactMap { channel in
            (channel == .tuned ? tuned : channel.center).map {
                let filter = BandPass(center: $0, width: channel == .tuned ? 6 : 2.5, rate: rate)
                return Band(channel: channel, first: filter, second: filter)
            }
        }
    }

    /// `time` to chwila pierwszej próbki.
    mutating func add(_ samples: UnsafeBufferPointer<Float>, time: Double) -> [(VibrationChannel, VibrationFrame)] {
        var output: [(VibrationChannel, VibrationFrame)] = []
        for (position, sample) in samples.enumerated() {
            for index in bands.indices {
                let value = bands[index].second.next(bands[index].first.next(Double(sample)))
                bands[index].sum += value * value
            }
            count += 1
            guard count == size else { continue }
            let end = time + Double(position) / rate
            for index in bands.indices {
                output.append((bands[index].channel, VibrationFrame(time: end, value: (bands[index].sum / Double(size)).squareRoot())))
                bands[index].sum = 0
            }
            count = 0
        }
        return output
    }
}

/// Siła poszczególnych tonów co 50 ms, do znalezienia tonu silnika opaski.
struct ToneMeter {
    static let tones = Array(stride(from: 100.0, through: 1500, by: 20))

    private let rate: Double
    private let size: Int
    private let factors: [Double]
    private var older, newer: [Double]
    private var count = 0

    init(rate: Double) {
        self.rate = rate
        size = Int(rate * 0.05)
        factors = Self.tones.map { 2 * cos(2 * .pi * $0 / rate) }
        older = Array(repeating: 0, count: factors.count)
        newer = older
    }

    mutating func add(_ samples: UnsafeBufferPointer<Float>, time: Double) -> [(time: Double, levels: [Double])] {
        var output: [(time: Double, levels: [Double])] = []
        for (position, sample) in samples.enumerated() {
            for index in factors.indices {
                let next = Double(sample) + factors[index] * newer[index] - older[index]
                older[index] = newer[index]
                newer[index] = next
            }
            count += 1
            guard count == size else { continue }
            let levels = factors.indices.map { index in
                let power = newer[index] * newer[index] + older[index] * older[index] - factors[index] * newer[index] * older[index]
                return max(0, power).squareRoot() / Double(size)
            }
            output.append((time + Double(position) / rate, levels))
            for index in factors.indices { older[index] = 0; newer[index] = 0 }
            count = 0
        }
        return output
    }

    /// Ton, który przy wibracji najbardziej wyrasta ponad ciszę, i przewaga wszystkich tonów w decybelach.
    static func motor(silence: [[Double]], signal: [[Double]]) -> (tone: Double, gains: [Double])? {
        guard silence.count > 20, signal.count > 20 else { return nil }
        let gains = tones.indices.map { index -> Double in
            let quiet = max(0.0000005, VibrationAnalysis.percentile(silence.map { $0[index] }, 0.95))
            return 20 * log10(max(1, VibrationAnalysis.percentile(signal.map { $0[index] }, 0.85) / quiet))
        }
        guard let best = gains.indices.max(by: { gains[$0] < gains[$1] }), gains[best] > 3 else { return nil }
        return (tones[best], gains)
    }
}

/// Wynik ustawiania czułości.
struct VibrationCalibration: Codable, Equatable {
    var channel: VibrationChannel
    var noise: Double
    var signal: Double
    /// Ton silnika opaski w hercach.
    var frequency: Double?

    /// Ile razy wibracja jest silniejsza od tła, w decybelach.
    var decibels: Double { 20 * log10(max(1, signal / noise)) }

    /// Od 0 do 100, wygodniejsze do słuchania niż decybele.
    var strength: Int { VibrationAnalysis.strength(decibels) }

    var isUsable: Bool { decibels >= 5 }

    var quality: String {
        switch decibels {
        case 14...: "bardzo dobry"
        case 9..<14: "dobry"
        case 5..<9: "słaby"
        default: "za słaby"
        }
    }

    /// Próg między tłem a wibracją. Im mniejsze `position`, tym większa czułość.
    func threshold(_ position: Double) -> Double { noise * pow(max(1, signal / noise), position) }
}

struct Buzz: Equatable {
    var start: Double
    var end: Double
    var length: Double { end - start }
}

/// Połączenie wysłane do opaski i to, co iPhone odczytał.
struct CallTrial {
    /// Chwila, gdy opaska potwierdziła początek, oraz wysłanie i potwierdzenie końca.
    var began, endSent, ended: Double
    var buzzes: [Buzz]
}

/// Zmierzony rytm opaski, w milisekundach.
struct BandTiming: Codable, Equatable {
    /// Od potwierdzenia początku do pierwszego bzyknięcia.
    var first: Int
    /// Od początku bzyknięcia do początku następnego.
    var period: Int
    var buzz: Int
    /// Od wysłania końca do potwierdzenia.
    var lag: Int

    /// Zmierzone na Redmi Band Pro, dla opasek bez własnego pomiaru.
    static let typical = BandTiming(first: 40, period: 780, buzz: 320, lag: 295)

    /// Jak długo czekać z wysłaniem końca, żeby wypadł w środku przerwy po ostatnim bzyknięciu.
    /// Opaska odbiera polecenia tylko co 360 ms, licząc od potwierdzenia początku, więc koniec celuje w taką chwilę.
    func length(buzzes: Int) -> Int {
        let quiet = first + period * (buzzes - 1) + buzz, next = first + period * buzzes
        let wanted = (quiet + next) / 2 - Self.reaction
        let moments = stride(from: Self.listening, through: max(next, Self.listening), by: Self.listening)
        return (moments.min { abs($0 - wanted) < abs($1 - wanted) } ?? Self.listening) - Self.listening / 2
    }

    /// Od odebrania końca do ucichnięcia silnika mija jeszcze około ćwierć sekundy.
    static let reaction = 250

    /// Co ile milisekund opaska odbiera polecenia.
    static let listening = 360
}

/// Odczyt jednej serii w miejscach, w których bzyknięcia powinny być. Dźwięki pomiędzy nimi nie mają znaczenia.
struct SeriesReading: Equatable {
    var expected: Int
    var counted = 0
    /// Bzyknięcie, które się zaczęło, ale nie trwało do końca.
    var cut = false
    /// Obcy dźwięk zagłusza przerwy, więc wynik jest niepewny.
    var noisy = false
    /// O ile milisekund seria zaczęła się inaczej niż zwykle.
    var delay = 0
    /// Zmierzona długość pojedynczej wibracji, w milisekundach.
    var length = 0

    var good: Bool { counted == expected && !cut && !noisy }
    /// Dodatni, gdy wibracja trwała za długo, ujemny, gdy za krótko.
    var error: Int { noisy ? 0 : counted - expected + (cut && counted >= expected ? 1 : 0) }

    /// Krótka albo długa wibracja: liczy się jej długość.
    init(_ buzzes: [Buzz], start: Double, limit: Double, beat: BandBeat) {
        expected = 1
        var joined: [Buzz] = []
        for buzz in buzzes where buzz.end > start - 0.1 && buzz.start < limit {
            // Przy wznawianiu połączenia silnik na chwilę zwalnia.
            if let last = joined.last, buzz.start - last.end < 0.13 { joined[joined.count - 1].end = buzz.end } else { joined.append(buzz) }
        }
        let allowed: ClosedRange<Double> = switch beat {
        case .long(let length): Double(length) * 0.0007...Double(length) * 0.0016
        default: 0.05...0.22
        }
        let longest = joined.max { $0.length < $1.length }
        guard let found = joined.first(where: { allowed.contains($0.length) }) ?? longest else { return }
        length = Int((found.length * 1000).rounded())
        delay = Int(((found.start - start) * 1000).rounded())
        counted = allowed.contains(found.length) ? 1 : 0
    }

    /// `start` to potwierdzenie początku połączenia, `limit` początek następnej serii albo koniec nagrania.
    init(_ frames: [VibrationFrame], start: Double, limit: Double, expected: Int, timing: BandTiming, threshold: Double) {
        self.expected = expected
        let period = Double(timing.period) / 1000, buzz = Double(timing.buzz) / 1000, first = start + Double(timing.first) / 1000
        let part = VibrationAnalysis.smooth(frames.filter { $0.time >= start - 0.5 && $0.time <= limit })
        // Suma od początku pozwala szybko policzyć, jaka część odcinka była głośna.
        var sums = [0]
        for frame in part { sums.append(sums[sums.count - 1] + (frame.value > threshold ? 1 : 0)) }
        func index(_ time: Double) -> Int {
            var low = 0, high = part.count
            while low < high {
                let middle = (low + high) / 2
                if part[middle].time < time { low = middle + 1 } else { high = middle }
            }
            return low
        }
        func loud(_ from: Double, _ to: Double) -> Double {
            let a = index(from), b = index(to)
            return b > a ? Double(sums[b] - sums[a]) / Double(b - a) : 0
        }
        func slot(_ number: Int, _ shift: Double) -> Double { first + shift + Double(number) * period }
        func body(_ begin: Double) -> Double { loud(begin + 0.04, begin + buzz - 0.04) }
        func gap(_ begin: Double) -> Double { loud(begin + buzz + 0.07, min(limit, begin + period - 0.05)) }

        var best = (score: -Double.infinity, shift: 0.0)
        for shift in stride(from: -0.25, through: 0.95, by: 0.01) {
            let score = (0..<expected).map { body(slot($0, shift)) - gap(slot($0, shift)) }.reduce(0, +) - abs(shift) * 0.1
            if score > best.score { best = (score, shift) }
        }
        delay = Int((best.shift * 1000).rounded())
        for number in 0..<expected + 2 {
            let begin = slot(number, best.shift)
            guard begin + buzz * 0.5 < limit else { break }
            let level = body(begin), between = gap(begin)
            // Bez cichej przerwy nie wiadomo, czy to bzyknięcie, czy obcy dźwięk.
            if number < expected || level > 0.6, between > 0.6 { noisy = true }
            if level >= 0.65 { counted += 1 } else if loud(begin, begin + 0.07) > 0.7 { cut = true }
        }
    }
}

extension BandBeat {
    /// Do kiedy wibracja może trwać, w sekundach od potwierdzenia.
    func end(_ timing: BandTiming) -> Double {
        switch self {
        case .short: 0.9
        case .buzzes(let count): Double(timing.first + timing.period * (count - 1) + timing.buzz) / 1000 + 0.2
        case .long(let length): Double(length) / 1000 + 0.6
        }
    }
}

enum VibrationAnalysis {
    /// Wibracje, których opaska nie miała wykonać: poza oczekiwanym czasem i tak silne jak prawdziwe.
    static func extras(_ buzzes: [Buzz], frames: [VibrationFrame], beats: [BandBeat], starts: [Double],
                       timing: BandTiming, loudness: Double) -> [Buzz] {
        buzzes.filter { buzz in
            let middle = (buzz.start + buzz.end) / 2
            // Początek następnego bzyknięcia, ucięty dopiero przez spóźniony koniec. Bywa cichy, ale czuć go na ręce.
            if zip(beats, starts).contains(where: { beat, start in
                guard case .buzzes(let count) = beat else { return false }
                let next = start + Double(timing.first + timing.period * count) / 1000 - 0.2
                return buzz.start >= next && buzz.start < next + 0.6
                    && !starts.contains { $0 > start && $0 - 0.05 <= buzz.start }
            }) { return true }
            if zip(beats, starts).contains(where: { middle > $1 - 0.1 && middle < $1 + $0.end(timing) }) { return false }
            return percentile(frames.filter { $0.time >= buzz.start && $0.time <= buzz.end }.map(\.value), 0.5) >= loudness
        }
    }
    /// Co ile sekund powstaje odczyt.
    static let step = 0.01

    static func strength(_ decibels: Double) -> Int { Int(min(100, max(0, decibels * 2.5)).rounded()) }

    static func percentile(_ values: [Double], _ part: Double) -> Double {
        guard !values.isEmpty else { return 0 }
        let sorted = values.sorted()
        return sorted[min(sorted.count - 1, Int(Double(sorted.count) * part))]
    }

    static func median(_ values: [Double]) -> Double { percentile(values, 0.5) }

    /// Średnia moc z pięciu odczytów, żeby pojedynczy trzask nie udawał wibracji.
    static func smooth(_ frames: [VibrationFrame]) -> [VibrationFrame] {
        frames.indices.map { index in
            let part = frames[max(0, index - 2)...min(frames.count - 1, index + 2)]
            let power = part.map { $0.value * $0.value }.reduce(0, +) / Double(part.count)
            return VibrationFrame(time: frames[index].time, value: power.squareRoot())
        }
    }

    /// Od najlepszego czujnika. Opaska bzyka z przerwami, więc siłę wyznacza najgłośniejsza część nagrania.
    static func calibrations(silence: [VibrationChannel: [VibrationFrame]],
                             signal: [VibrationChannel: [VibrationFrame]]) -> [VibrationCalibration] {
        VibrationChannel.allCases.compactMap { channel in
            guard let quiet = silence[channel], let loud = signal[channel], quiet.count > 50, loud.count > 50 else { return nil }
            return VibrationCalibration(channel: channel,
                                        noise: max(channel.floor, percentile(smooth(quiet).map(\.value), 0.95)),
                                        signal: percentile(smooth(loud).map(\.value), 0.85))
        }.sorted { $0.decibels > $1.decibels }
    }

    static func buzzes(_ frames: [VibrationFrame], threshold: Double) -> [Buzz] {
        var output: [Buzz] = [], current: Buzz?
        for frame in smooth(frames) {
            if var buzz = current {
                buzz.end = frame.time
                current = buzz
                if frame.value < threshold * 0.7 { output.append(buzz); current = nil }
            } else if frame.value > threshold {
                current = Buzz(start: frame.time, end: frame.time)
            }
        }
        if let current { output.append(current) }
        // Krótkie zaniki należą do tego samego bzyknięcia.
        var joined: [Buzz] = []
        for buzz in output {
            if let last = joined.last, buzz.start - last.end < 0.07 { joined[joined.count - 1].end = buzz.end } else { joined.append(buzz) }
        }
        return joined.filter { $0.length >= 0.06 }
    }

    /// Dzieli na serie tam, gdzie do następnego bzyknięcia mija więcej niż `gap` sekund.
    static func groups(_ buzzes: [Buzz], gap: Double) -> [[Buzz]] {
        var output: [[Buzz]] = []
        for buzz in buzzes {
            if let last = output.last?.last, buzz.start - last.start <= gap { output[output.count - 1].append(buzz) } else { output.append([buzz]) }
        }
        return output
    }

    /// Rytm z kilku długich połączeń. Nil, gdy bzyknięcia nie są regularne.
    static func timing(_ trials: [CallTrial]) -> BandTiming? {
        // Obce dźwięki zwykle mają inną długość niż bzyknięcia.
        let usual = median(trials.flatMap { $0.buzzes.map(\.length) })
        let good = trials.map { trial in
            var trial = trial
            trial.buzzes.removeAll { abs($0.length - usual) > usual * 0.35 }
            return trial
        }.filter { $0.buzzes.count >= 3 }
        guard good.count >= 2 else { return nil }
        let steps = good.flatMap { trial in zip(trial.buzzes.dropFirst(), trial.buzzes).map { $0.start - $1.start } }
        let period = median(steps)
        // Zgubione pojedyncze bzyknięcie nie psuje wyniku, ale większość odstępów musi się zgadzać.
        guard period > 0.25, period < 4,
              steps.filter({ abs($0 - period) < period * 0.15 }).count * 4 >= steps.count * 3 else { return nil }
        func ms(_ values: [Double]) -> Int { Int((median(values) * 1000).rounded()) }
        return BandTiming(first: max(0, ms(good.map { $0.buzzes[0].start - $0.began })), period: Int((period * 1000).rounded()),
                          // Ostatnie bywa ucięte końcem połączenia.
                          buzz: ms(good.flatMap { $0.buzzes.dropLast().map(\.length) }), lag: max(0, ms(good.map { $0.ended - $0.endSent })))
    }

    /// Przebieg do logu: co 50 ms cyfra od 0 (tło) do 9, co 4 decybele.
    static func trace(_ frames: [VibrationFrame], noise: Double) -> String {
        stride(from: 0, to: frames.count, by: 5).map { start in
            let loudest = frames[start..<min(start + 5, frames.count)].map(\.value).max() ?? 0
            return String(min(9, max(0, Int(20 * log10(max(1, loudest / noise)) / 4))))
        }.joined()
    }
}

/// Krótkie tony, którymi aplikacja mówi, jak silny jest odczyt. Leżą powyżej pasm mikrofonu.
enum Tone {
    /// Plik WAV: 16 bitów, mono, 44100 Hz, z łagodnym początkiem i końcem.
    static func wav(_ frequencies: [Double], length: Double) -> Data {
        let rate = 44100.0, size = Int(rate * length)
        var samples: [Int16] = []
        for frequency in frequencies {
            for index in 0..<size {
                let edge = min(1, Double(min(index, size - 1 - index)) / (rate * 0.01))
                samples.append(Int16(sin(2 * .pi * frequency * Double(index) / rate) * edge * 16000))
            }
        }
        func bytes(_ value: Int, _ count: Int) -> Data { Data((0..<count).map { UInt8(value >> (8 * $0) & 255) }) }
        var data = Data("RIFF".utf8) + bytes(36 + samples.count * 2, 4) + Data("WAVEfmt ".utf8)
        data += bytes(16, 4) + bytes(1, 2) + bytes(1, 2) + bytes(44100, 4) + bytes(88200, 4) + bytes(2, 2) + bytes(16, 2)
        data += Data("data".utf8) + bytes(samples.count * 2, 4)
        for sample in samples { data += bytes(Int(sample) & 0xFFFF, 2) }
        return data
    }

    /// Im silniejszy odczyt, tym wyższy ton: od 700 do 2800 Hz.
    static func frequency(strength: Int) -> Double { 700 * pow(4, Double(strength) / 100) }
}

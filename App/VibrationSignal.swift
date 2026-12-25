import Foundation

// Analiza wibracji opaski odczytanej przez iPhone'a. Bez czujników, żeby dało się ją sprawdzić w testach.

/// Skąd pochodzi odczyt: z czujnika ruchu albo z jednego z pasm mikrofonu.
enum VibrationChannel: String, CaseIterable, Codable {
    case motion, low, middle, high

    var name: String {
        switch self {
        case .motion: "czujnik ruchu"
        case .low: "mikrofon, niskie tony"
        case .middle: "mikrofon, średnie tony"
        case .high: "mikrofon, wyższe tony"
        }
    }

    /// Środek pasma w hercach. Silniki opasek drgają zwykle od 130 do 300 razy na sekundę.
    var center: Double? {
        switch self {
        case .motion: nil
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

    init(rate: Double) {
        self.rate = rate
        size = max(1, Int(rate * VibrationAnalysis.step))
        bands = VibrationChannel.allCases.compactMap { channel in
            channel.center.map {
                let filter = BandPass(center: $0, width: 2.5, rate: rate)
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

/// Wynik ustawiania czułości.
struct VibrationCalibration: Codable, Equatable {
    var channel: VibrationChannel
    var noise: Double
    var signal: Double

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
    func length(buzzes: Int) -> Int { max(100, first + period * (buzzes - 1) + (period + buzz) / 2 - lag) }
}

/// Porównanie odczytu z tym, co miało zagrać.
struct SeriesCheck: Equatable {
    var good: Bool
    /// Pełne bzyknięcia w kolejnych seriach.
    var counted: [Int]
    /// Bzyknięcia krótsze niż połowa zwykłej długości, czyli ucięte.
    var cut: Int
    /// Ile bzyknięć ponad oczekiwane; ujemne, gdy zabrakło.
    var error: Int

    init(_ buzzes: [Buzz], series: [Int], timing: BandTiming) {
        let half = Double(timing.buzz) / 2000
        let full = buzzes.filter { $0.length >= half }, wanted = series.filter { $0 > 0 }
        counted = VibrationAnalysis.groups(full, gap: Double(timing.period) * 1.45 / 1000).map(\.count)
        cut = buzzes.count - full.count
        good = counted == wanted && cut == 0
        error = full.count - wanted.reduce(0, +)
        // Ucięty początek następnego bzyknięcia to też za długa wibracja.
        if error == 0, cut > 0 { error = 1 }
    }
}

enum VibrationAnalysis {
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
        let good = trials.filter { $0.buzzes.count >= 3 }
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

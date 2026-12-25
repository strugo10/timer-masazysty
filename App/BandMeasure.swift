import AVFoundation
import Network
import SwiftUI

/// Pomiar wibracji opaski iPhone'em, który na niej leży. Po rozpoczęciu wszystko dzieje się samo:
/// przed każdą próbą aplikacja czeka na spokój, a próbę zakłóconą ruchem lub stuknięciem powtarza.
@MainActor
final class BandMeasure: ObservableObject {
    enum Kind: String {
        case place = "Szukanie miejsca", sensitivity = "Czułość", all = "Pomiar rytmu", signals = "Próba sygnałów", timer = "Cały timer"
        case lengths = "Długości wibracji", everything = "Wszystkie pomiary"
    }

    enum Sensor: String, CaseIterable, Codable {
        case automatic, motion, microphone

        var name: String {
            switch self {
            case .automatic: "Najlepszy automatycznie"
            case .motion: "Tylko czujnik ruchu"
            case .microphone: "Tylko mikrofon"
            }
        }

        func allows(_ channel: VibrationChannel) -> Bool {
            self == .automatic || (self == .motion) == (channel == .motion)
        }
    }

    private struct Stopped: Error {}
    /// Pomiar nie może trwać dalej; tekst usłyszy użytkownik.
    private struct Failure: Error { let text: String }

    private struct Trial {
        let buzzes: [Buzz]
        let frames: [VibrationFrame]
        let end: Double
        let disturbance: VibrationRecorder.Disturbance?
    }

    @Published private(set) var kind: Kind?
    @Published private(set) var status = "Gotowy"
    /// Gra sygnał końca, dopóki ktoś nie weźmie telefonu do ręki.
    @Published private(set) var ringing = false
    /// Podsumowania dla użytkownika, od najnowszego.
    @Published private(set) var results: [String] = []
    @Published private(set) var lines: [String]
    @Published private(set) var issueURLs: [URL] = []
    @Published private(set) var calibration: VibrationCalibration?
    @Published var sensor: Sensor { didSet { UserDefaults.standard.set(sensor.rawValue, forKey: "measureSensor") } }
    /// Położenie progu między tłem a wibracją. Zero oznacza dobór automatyczny.
    @Published var position: Double { didSet { UserDefaults.standard.set(position, forKey: "measurePosition2") } }

    static let positions = [0, 0.7, 0.6, 0.5, 0.4, 0.3]
    static let legend = "Bzyknięcia: początek od potwierdzenia opaski lub od startu próby + długość, w ms. "
        + "Przebieg: R=ruch, M=mikrofon, co 50 ms cyfra 0-9, po 4 dB nad tłem."

    /// Przy silnym odczycie próg może leżeć wysoko, poza zasięgiem przypadkowych odgłosów.
    private var usedPosition: Double {
        position > 0 ? position : (calibration?.decibels ?? 0) >= 14 ? 0.55 : 0.4
    }

    private let link = BandLink.shared
    private let recorder = VibrationRecorder()
    private let speaker = Speaker()
    private var player: AVAudioPlayer?
    private var task: Task<Void, Never>?
    private var hasMicrophone = false
    private var tapLimit = 0.12
    private var moveLimit = 0.05
    private var rest: Vector?
    /// Tło obu rodzajów czujników do przebiegów w logu.
    private var noises: [VibrationChannel: Double] = [:]
    private var microphoneChannel = VibrationChannel.middle

    init() {
        let defaults = UserDefaults.standard
        lines = defaults.stringArray(forKey: "measureLog") ?? []
        sensor = defaults.string(forKey: "measureSensor").flatMap { Sensor(rawValue: $0) } ?? .automatic
        position = defaults.object(forKey: "measurePosition2") as? Double ?? 0
        calibration = defaults.data(forKey: "measureCalibration").flatMap { try? JSONDecoder().decode(VibrationCalibration.self, from: $0) }
        refreshURLs()
    }

    // MARK: Sterowanie

    func start(_ kind: Kind, preset: TimerPreset? = nil, speed: Double = 1) {
        guard self.kind == nil, !ringing else { return stop() }
        guard link.state == .ready else {
            link.connect()
            return speaker.say("Opaska nie jest połączona. \(link.state.text)")
        }
        self.kind = kind
        link.silence()
        log("--- \(kind.rawValue)")
        link.listener = { [weak self] in self?.log("  \($0)") }
        ScreenAwake.set(.measure, true)
        GestureMonitor.shared.suspend()
        task = Task {
            var message: String, end = End.good
            do {
                try await prepare(kind)
                message = switch kind {
                case .place: try await findPlace()
                case .sensitivity: try await calibrate()
                case .all: try await measureAll()
                case .signals: try await checkSignals(BandSettings.current)
                case .timer: try await checkTimer(preset ?? TimerPreset(minutes: 30), speed: speed)
                case .lengths: try await checkLengths()
                case .everything: try await measureEverything(preset ?? TimerPreset(minutes: 30), speed: speed)
                }
            } catch let failure as Failure {
                message = failure.text
                end = .bad
            } catch {
                message = "Przerwano"
                end = .stopped
            }
            finish(message)
            // Kto sam zatrzymał pomiar, ma telefon pod ręką.
            if end != .stopped, !Task.isCancelled { await ring(good: end == .good) }
            speaker.say(message)
        }
    }

    private enum End { case good, bad, stopped }

    /// Powtarza melodię, także w trybie cichym: rosnącą, gdy się udało, i opadającą, gdy nie.
    /// Milknie po podniesieniu telefonu, stuknięciu, na przycisk albo po kwadransie.
    private func ring(good: Bool) async {
        ringing = true
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default, options: .mixWithOthers)
        try? AVAudioSession.sharedInstance().setActive(true)
        ScreenAwake.set(.measure, true)
        _ = recorder.start(microphone: false)
        player = try? AVAudioPlayer(data: Tone.wav(good ? [880, 1175, 1568, 0, 0, 0, 0, 0] : [784, 587, 440, 0, 0, 0, 0, 0], length: 0.22))
        player?.numberOfLoops = -1
        player?.play()
        try? await Task.sleep(for: .seconds(1))
        let began = VibrationRecorder.now, position = recorder.gravity()
        while ringing, VibrationRecorder.now - began < 900 {
            try? await Task.sleep(for: .milliseconds(200))
            let now = VibrationRecorder.now
            // Sam głośnik też lekko porusza telefonem, dlatego granice są wyższe niż w pomiarze.
            let touch = recorder.disturbance(from: max(began, now - 0.5), to: now, rest: position, tapLimit: 0.4, moveLimit: 0.1)
            if now - began > 0.6, touch == .moved || touch == .tapped { break }
        }
        player?.stop()
        recorder.stop()
        ringing = false
        ScreenAwake.set(.measure, false)
        restoreAudio()
    }

    private func restoreAudio() {
        let audio = AVAudioSession.sharedInstance()
        if KeepAlive.isOn {
            try? audio.setCategory(.playback, mode: .default, options: .mixWithOthers)
        } else {
            try? audio.setCategory(.ambient, mode: .default)
        }
    }

    func stop() {
        ringing = false
        guard kind != nil else { return }
        status = "Zatrzymuję"
        task?.cancel()
        link.silence()
    }

    private func finish(_ message: String) {
        link.silence()
        link.listener = nil
        recorder.stop()
        KeepAlive.recording = false
        restoreAudio()
        GestureMonitor.shared.unsuspend()
        ScreenAwake.set(.measure, false)
        kind = nil
        status = message
        results.insert(message, at: 0)
        log("Wynik: \(message)")
        refreshURLs()
    }

    private func prepare(_ kind: Kind) async throws {
        hasMicrophone = false
        if sensor != .motion {
            if await AVAudioApplication.requestRecordPermission() {
                KeepAlive.recording = true
                let audio = AVAudioSession.sharedInstance()
                try? audio.setCategory(.playAndRecord, mode: .measurement, options: [.mixWithOthers, .defaultToSpeaker, .allowBluetoothA2DP])
                try? audio.setAllowHapticsAndSystemSoundsDuringRecording(true)
                try? audio.setActive(true)
                hasMicrophone = true
            } else if sensor == .microphone {
                throw Failure(text: "Brak zgody na mikrofon. Włącz ją w Ustawieniach iPhone'a")
            }
        }
        try check()
        recorder.tuned = calibration?.frequency
        hasMicrophone = recorder.start(microphone: hasMicrophone)
        log("Czujnik: \(sensor.name), mikrofon: \(hasMicrophone ? "działa" : "nie działa"), próg \(position > 0 ? "\(position)" : "automatyczny")")
        log("Warunki: \(await conditions())")
        if sensor == .microphone, !hasMicrophone { throw Failure(text: "Mikrofon nie działa") }
        try await announce(kind == .place
            ? "Połóż iPhone'a na opasce i nie dotykaj. Po dwóch sekundach ciszy zacznie się szukanie"
            : "Połóż iPhone'a na opasce i nie dotykaj. Zacznę, gdy będzie leżał spokojnie")
    }

    private func check() throws {
        if Task.isCancelled { throw Stopped() }
        guard link.state == .ready else { throw Failure(text: "Opaska się rozłączyła. \(link.state.text)") }
    }

    private func pause(_ seconds: Double) async throws {
        try? await Task.sleep(for: .seconds(seconds))
        try check()
    }

    // MARK: Spokój przed próbą

    /// Czeka, aż telefon leży bez ruchu. Gdy użytkownik weźmie go do ręki, pomiar sam się wstrzymuje i wznawia.
    private func waitForCalm(_ seconds: Double = 1.5) async throws {
        let began = VibrationRecorder.now
        var told = false
        while true {
            try await pause(0.25)
            let now = VibrationRecorder.now
            let position = recorder.gravity()
            if now - began >= seconds,
               recorder.disturbance(from: now - seconds, to: now, rest: position, tapLimit: 0.12) == nil {
                rest = position
                if told {
                    beep([1000, 1300])
                    try await pause(0.6)
                }
                return
            }
            if !told, now - began > 6 {
                told = true
                status = "Wstrzymano, czekam na spokój"
                beep([600, 450])
                try await pause(0.4)
                try await announce("Wstrzymano. Połóż iPhone'a na opasce, a pomiar sam ruszy dalej")
            }
        }
    }

    /// Jedna próba. Zakłóconą powtarza do trzech razy; potem oddaje ją z zaznaczonym zakłóceniem.
    private func trial(_ name: String, repeats: Int = 3, _ action: () async -> Double?) async throws -> Trial {
        for attempt in 1...repeats {
            status = name
            try await waitForCalm()
            let start = VibrationRecorder.now
            guard let zero = await action() else {
                try check()
                throw Failure(text: "Opaska nie potwierdza poleceń. Połącz ją ponownie")
            }
            // Mikrofon oddaje dane z opóźnieniem.
            try await pause(1)
            let end = VibrationRecorder.now - 0.3
            let disturbance = recorder.disturbance(from: start, to: end, rest: rest, tapLimit: tapLimit, moveLimit: moveLimit)
            let recorded = recorder.frames(from: start - 0.2, to: end)
            let buzzes = found(in: recorded)
            let list = buzzes.map { "\(ms($0.start - zero))+\(ms($0.length))" }.joined(separator: " ")
            log("\(name); \(disturbance.map { "ZAKŁÓCONE \($0.rawValue)" } ?? "czysto"); \(buzzes.count): \(list); \(trace(recorded))")
            if disturbance == nil || attempt == repeats { return Trial(buzzes: buzzes, frames: calibration.flatMap { recorded[$0.channel] } ?? [], end: end, disturbance: disturbance) }
            beep([600])
            try await pause(0.5)
        }
        throw Stopped()
    }

    private func found(in recorded: [VibrationChannel: [VibrationFrame]]) -> [Buzz] {
        guard let calibration, let frames = recorded[calibration.channel] else { return [] }
        return VibrationAnalysis.buzzes(frames, threshold: calibration.threshold(usedPosition))
    }

    private func trace(_ recorded: [VibrationChannel: [VibrationFrame]]) -> String {
        [("R", VibrationChannel.motion), ("M", microphoneChannel)].compactMap { letter, channel in
            guard let frames = recorded[channel] else { return nil }
            let trace = VibrationAnalysis.trace(frames, noise: noises[channel] ?? channel.floor)
            // Czujnik ruchu zwykle nic nie widzi, a zajmuje połowę logu.
            return channel == .motion && !trace.contains(where: { $0 > "2" }) ? nil : letter + trace
        }.joined(separator: " ")
    }

    // MARK: Szukanie miejsca

    /// Opaska bzyka bez przerwy, a wysokość tonu mówi, jak dobrze ją słychać. Ton gra między odczytami, więc im nie szkodzi.
    private func findPlace() async throws -> String {
        try await waitForCalm(2)
        let quiet = recorder.frames(from: VibrationRecorder.now - 1.5, to: VibrationRecorder.now).mapValues { frames in
            VibrationAnalysis.percentile(VibrationAnalysis.smooth(frames).map(\.value), 0.95)
        }
        var best = (strength: 0, channel: VibrationChannel.motion), last = 0
        let limit = VibrationRecorder.now + 180
        // Stan się nie zmienia, bo VoiceOver czytałby go i zagłuszał pomiar.
        status = "Szukam miejsca, słuchaj tonów"
        while VibrationRecorder.now < limit, !Task.isCancelled {
            guard await link.beginCall() != nil else { try check(); throw Failure(text: "Opaska nie potwierdza poleceń") }
            // Opaska sama kończy zbyt długie połączenie, dlatego co kilkanaście sekund zaczyna się nowe.
            for _ in 0..<10 where !Task.isCancelled {
                let start = VibrationRecorder.now
                try? await Task.sleep(for: .seconds(1.1))
                let end = VibrationRecorder.now - 0.12
                if recorder.disturbance(from: start, to: end, rest: nil, tapLimit: 0.6, moveLimit: 0.15) != nil {
                    beep([350], length: 0.06)
                } else {
                    let levels = recorder.frames(from: start, to: end).compactMap { channel, frames -> (Int, VibrationChannel)? in
                        guard sensor.allows(channel) else { return nil }
                        let loud = VibrationAnalysis.percentile(VibrationAnalysis.smooth(frames).map(\.value), 0.85)
                        let noise = max(channel.floor, quiet[channel] ?? 0)
                        return (VibrationAnalysis.strength(20 * log10(max(1, loud / noise))), channel)
                    }
                    guard let level = levels.max(by: { $0.0 < $1.0 }) else { continue }
                    last = level.0
                    log("Miejsce: \(levels.sorted { $0.1.rawValue < $1.1.rawValue }.map { "\($0.1.rawValue) \($0.0)" }.joined(separator: ", "))")
                    let tone = Tone.frequency(strength: last)
                    // Podwójny ton oznacza najlepszy wynik do tej pory.
                    if last > best.strength { best = level; beep([tone, tone * 1.25]) } else { beep([tone]) }
                }
                try? await Task.sleep(for: .seconds(0.35))
            }
            _ = await link.endCall()
            if link.state != .ready { break }
        }
        guard best.strength > 0 else { return "Nie słychać wibracji. Przyłóż opaskę do dolnej krawędzi iPhone'a, przy mikrofonie, i spróbuj ponownie" }
        return "Najlepsza siła \(best.strength) na 100, \(best.channel.name). Ostatnia \(last)"
    }

    // MARK: Czułość

    private func calibrate() async throws -> String {
        try await setSensitivity()
        guard let calibration else { throw Stopped() }
        var expected = "Próba kontrolna się nie udała"
        let control = try await trial("Próba kontrolna") { await self.call(3000)?.began }
        if control.disturbance == nil { expected = "W próbie kontrolnej bzyknięć: \(control.buzzes.count)" }
        return "Odczyt \(calibration.quality), siła \(calibration.strength) na 100, \(calibration.channel.name). \(expected)"
    }

    private func setSensitivity() async throws {
        if hasMicrophone { try await findTone() }
        for attempt in 1...3 {
            status = "Mierzę ciszę"
            try await waitForCalm()
            let start = VibrationRecorder.now
            try await pause(3)
            let middle = VibrationRecorder.now
            status = "Mierzę wibrację"
            guard let times = await call(4000) else { try check(); throw Failure(text: "Opaska nie potwierdza poleceń. Połącz ją ponownie") }
            try await pause(0.6)
            if let disturbance = recorder.disturbance(from: start, to: times.ended, rest: rest, tapLimit: 0.6, moveLimit: 0.15) {
                log("Czułość, próba \(attempt): ZAKŁÓCONE \(disturbance.rawValue)")
                beep([600])
                try await pause(0.5)
                continue
            }
            let silence = recorder.frames(from: start, to: middle - 0.1)
            let signal = recorder.frames(from: times.began, to: times.endSent)
            let all = VibrationAnalysis.calibrations(silence: silence, signal: signal)
            for item in all { log("Czułość: \(item.channel.rawValue), tło \(short(item.noise)), sygnał \(short(item.signal)), \(Int(item.decibels)) dB") }
            noises = Dictionary(all.map { ($0.channel, $0.noise) }) { first, _ in first }
            microphoneChannel = all.first { $0.channel != .motion }?.channel ?? .middle
            tapLimit = max(0.12, recorder.shake(from: times.began, to: times.endSent) * 3)
            moveLimit = max(0.05, recorder.sway(from: times.began, to: times.endSent) * 2)
            log("Przebieg: \(trace(signal)); stuknięcie od \(short(tapLimit)) g, ruch od \(short(moveLimit)) g")
            guard let best = all.first(where: { sensor.allows($0.channel) }), best.isUsable else {
                throw Failure(text: "Odczyt jest za słaby. Znajdź lepsze miejsce albo zmień czujnik")
            }
            var saved = best
            saved.frequency = recorder.tuned
            calibration = saved
            if let data = try? JSONEncoder().encode(saved) { UserDefaults.standard.set(data, forKey: "measureCalibration") }
            return
        }
        throw Failure(text: "Telefon ciągle się rusza, nie udało się ustawić czułości")
    }

    /// Szuka tonu silnika opaski i dostraja do niego mikrofon.
    private func findTone() async throws {
        for _ in 1...3 {
            status = "Szukam tonu opaski"
            try await waitForCalm()
            let start = VibrationRecorder.now
            try await pause(2.5)
            let middle = VibrationRecorder.now
            guard let times = await call(3500) else { try check(); throw Failure(text: "Opaska nie potwierdza poleceń. Połącz ją ponownie") }
            try await pause(0.6)
            guard recorder.disturbance(from: start, to: times.ended, rest: rest, tapLimit: 0.6, moveLimit: 0.15) == nil else { continue }
            guard let motor = ToneMeter.motor(silence: recorder.tones(from: start, to: middle - 0.1),
                                              signal: recorder.tones(from: times.began, to: times.endSent)) else {
                return log("Ton opaski: nie znaleziono")
            }
            log("Ton opaski: \(Int(motor.tone)) Hz; tony od 100 Hz co 20, przewaga co 4 dB: \(motor.gains.map { String(min(9, Int($0 / 4))) }.joined())")
            recorder.tuned = motor.tone
            // Nowy filtr musi się napełnić.
            return try await pause(0.5)
        }
    }

    private func call(_ length: Int) async -> CallTimes? {
        guard let began = await link.beginCall() else { return nil }
        try? await Task.sleep(for: .milliseconds(length))
        let sent = VibrationRecorder.now
        guard let ended = await link.endCall() else { return nil }
        return CallTimes(began: began, endSent: sent, ended: ended)
    }

    private struct CallTimes { let began, endSent, ended: Double }

    // MARK: Wszystko po kolei

    /// Nieudany etap nie zatrzymuje następnych.
    private func measureEverything(_ preset: TimerPreset, speed: Double) async throws -> String {
        var parts: [String] = []
        let steps: [(String, () async throws -> String)] = [
            ("Rytm", { try await self.measureAll() }), ("Długości wibracji", { try await self.checkLengths() }),
            ("Sygnały", { try await self.checkSignals(BandSettings.current) }), ("Timer", { try await self.checkTimer(preset, speed: speed) })
        ]
        for (name, step) in steps {
            log("-- \(name)")
            do {
                parts.append(try await step())
            } catch let failure as Failure {
                try check()
                parts.append("\(name): \(failure.text)")
            }
            log("-- Etap: \(parts.last ?? "")")
        }
        return parts.joined(separator: ". ")
    }

    // MARK: Długości wibracji

    /// Czy opaska umie wibrować krócej i dłużej niż zwykłe bzyknięcie. Każdy sposób mierzony jest dwa razy.
    private func checkLengths() async throws -> String {
        if calibration == nil || noises.isEmpty { try await setSensitivity() }
        let timing = BandSettings.current.usedTiming
        var ways: [(String, () async -> Double?)] = [80, 150, 220].map { target in
            ("Urwane po \(target) ms", { await self.link.shortCall(max(0, timing.first + target - timing.lag)) })
        }
        ways += [250, 350, 500].map { every in
            ("Wznawiane 5 razy co \(every) ms", { await self.link.renewedCall(times: 5, every: every) })
        }
        ways.append(("Powiadomienie", { await self.link.notification() }))
        var shortest = (length: Int.max, name: ""), longest = (length: 0, name: "")
        for (name, action) in ways {
            var lengths: [Int] = []
            for number in 1...2 {
                let trial = try await trial("\(name), \(number)", action)
                if trial.disturbance == nil { lengths += trial.buzzes.map { ms($0.length) } }
            }
            log("  długości: \(lengths.map(String.init).joined(separator: ", "))")
            // Dwa podobne odczyty chronią przed obcym dźwiękiem.
            let sorted = lengths.sorted()
            guard sorted.count >= 2 else { continue }
            if sorted[1] - sorted[0] < 60, sorted[1] < shortest.length { shortest = (sorted[1], name) }
            let top = sorted[sorted.count - 2]
            if sorted[sorted.count - 1] - top < 200, top > longest.length { longest = (top, name) }
        }
        guard longest.length > 0, shortest.length < Int.max else { return "Nie udało się zmierzyć długości wibracji" }
        return "Wibracja najkrótsza \(seconds(shortest.length)), \(shortest.name.lowercased()), najdłuższa \(seconds(longest.length)), \(longest.name.lowercased())"
    }

    // MARK: Pomiar rytmu i ustawienia

    private func measureAll() async throws -> String {
        try await setSensitivity()
        var settings = BandSettings.current
        settings.method = .call
        settings.trim = 0
        settings.singleByCall = true
        settings.wake = .call

        var calls: [CallTrial] = []
        for number in 1...6 where calls.count < 3 {
            var times: CallTimes?
            let trial = try await trial("Rytm, próba \(number)") {
                times = await self.call(5000)
                return times?.began
            }
            if trial.disturbance == nil, let times {
                calls.append(CallTrial(began: times.began, endSent: times.endSent, ended: times.ended, buzzes: trial.buzzes))
            }
        }
        guard let timing = VibrationAnalysis.timing(calls) else {
            throw Failure(text: "Bzyknięcia są nieregularne albo słabo słyszalne. Popraw miejsce lub czułość i wyślij wyniki")
        }
        settings.timing = timing
        log("Rytm: pierwsze po \(timing.first), co \(timing.period), długość \(timing.buzz), opóźnienie końca \(timing.lag) ms")

        // Liczba bzyknięć. Poprawkę zmienia tylko błąd powtarzający się w tę samą stronę, bo pojedyncze są przypadkowe.
        settings.pause = 1500
        var best = (good: -1, trim: 0)
        for round in 1...4 {
            var good = 0, long = 0, short = 0
            for number in 1...3 {
                let result = try await matches([2, 1, 3, 4], settings, "Serie, runda \(round), \(number)")
                good += result.good ? 1 : 0
                long += result.error > 0 ? 1 : 0
                short += result.error < 0 ? 1 : 0
            }
            if good > best.good { best = (good, settings.trim ?? 0) }
            if good == 3 || long == short { break }
            guard max(long, short) >= 2 else { break }
            settings.trim = (settings.trim ?? 0) + (long > short ? -100 : 100)
        }
        settings.trim = best.trim

        // Po dłuższej ciszy opaska zasypia i zaczyna z opóźnieniem. Wygrywa pierwszy sposób budzenia, który działa zawsze.
        var woken = (good: -1, way: BandWake.call)
        for way in [BandWake.call, .ping, .none] {
            settings.wake = way
            var good = 0
            for number in 1...3 {
                status = "Czekam, aż opaska zaśnie"
                try await pause(20)
                good += try await matches([3], settings, "Po ciszy, \(way.name), \(number)").good ? 1 : 0
            }
            if good > woken.good { woken = (good, way) }
            if good == 3 { break }
        }
        settings.wake = woken.way

        // Najkrótsza przerwa, przy której serie są wyraźnie osobne. Zapas chroni przed wahaniami opóźnień.
        var shortest = 1500
        for pause in [1000, 700, 500, 300] {
            settings.pause = pause
            guard try await matches([2, 2, 2], settings, "Przerwa \(pause) ms").good else { break }
            shortest = pause
        }
        settings.pause = BandSettings.seriesPauses.first { $0 > shortest } ?? shortest

        let summary = "Bzyknięcie co \(seconds(timing.period)), trwa \(seconds(timing.buzz)). Przerwa między seriami \(seconds(settings.pause)). "
            + "Równych prób \(max(0, best.good)) z 3, po ciszy \(max(0, woken.good)) z 3"
        guard best.good >= 2, woken.good >= 2 else { return "\(summary). To za mało, więc nie zmieniam ustawień. Wyślij wyniki" }
        BandSettings.current = settings
        log("Ustawienia: poprawka \(settings.trim ?? 0), przerwa \(settings.pause), budzenie \(woken.way.name)")
        return "\(summary). Ustawienia zapisane"
    }

    private struct Outcome {
        var readings: [SeriesReading]
        var disturbed = false

        var good: Bool { !disturbed && !readings.isEmpty && readings.allSatisfy(\.good) }
        var noisy: Bool { readings.contains(where: \.noisy) }
        var counted: [Int] { readings.map(\.counted) }
        var error: Int { disturbed ? 0 : readings.map(\.error).reduce(0, +) }
    }

    /// Gra serie i sprawdza bzyknięcia tam, gdzie powinny być. Próbę zagłuszoną obcym dźwiękiem powtarza.
    private func matches(_ series: [Int], _ settings: BandSettings, _ name: String) async throws -> Outcome {
        var result = Outcome(readings: [])
        for attempt in 1...3 {
            let trial = try await trial("\(name) [\(series.map(String.init).joined(separator: ","))]") { await self.play(series, settings) }
            result = read(trial.frames, end: trial.end, series: series, settings)
            result.disturbed = trial.disturbance != nil
            log("  \(describe(result))")
            await checkSilence(trial.buzzes, series)
            if !result.noisy || result.disturbed || attempt == 3 { break }
        }
        return result
    }

    private func read(_ frames: [VibrationFrame], end: Double, series: [Int], _ settings: BandSettings) -> Outcome {
        let starts = link.starts, wanted = series.filter { $0 > 0 }
        guard let calibration, starts.count == wanted.count else { return Outcome(readings: []) }
        let threshold = calibration.threshold(usedPosition)
        return Outcome(readings: wanted.indices.map { index in
            SeriesReading(frames, start: starts[index], limit: index + 1 < starts.count ? starts[index + 1] - 0.05 : end,
                          expected: wanted[index], timing: settings.usedTiming, threshold: threshold)
        })
    }

    private func describe(_ result: Outcome) -> String {
        let cut = result.readings.filter(\.cut).count
        return "policzone \(result.counted.map(String.init).joined(separator: ","))\(cut > 0 ? ", ucięte \(cut)" : ""), "
            + "przesunięcia \(result.readings.map { String($0.delay) }.joined(separator: ",")): "
            + (result.noisy ? "zagłuszone" : result.good ? "dobrze" : "źle")
    }

    /// Opaska potwierdziła polecenia, a milczała: do logu trafia jej bateria.
    private func checkSilence(_ buzzes: [Buzz], _ series: [Int]) async {
        guard buzzes.isEmpty, series.contains(where: { $0 > 0 }) else { return }
        log("  Opaska milczała, sprawdzam ją")
        await link.askBattery()
        try? await Task.sleep(for: .milliseconds(500))
    }

    private func play(_ series: [Int], _ settings: BandSettings) async -> Double? {
        await link.perform(series, settings) ? link.starts.first : nil
    }

    // MARK: Próby gotowych ustawień

    private func checkSignals(_ settings: BandSettings) async throws -> String {
        if calibration == nil || noises.isEmpty { try await setSensitivity() }
        let signals = [("25 minut", BandPlan.signalSeries(SignalPlan.elapsed(25), settings)),
                       ("finisz", BandPlan.finishSeries(settings)), ("koniec", BandPlan.endSeries(settings))]
        var parts: [String] = []
        for (name, series) in signals {
            let result = try await matches(series, settings, name)
            parts.append("\(name): \(result.good ? "dobrze" : result.noisy ? "zagłuszone" : "powinno być \(spoken(series)), jest \(spoken(result.counted))")")
        }
        return parts.joined(separator: ". ")
    }

    /// Wszystkie sygnały timera w przyspieszonym tempie. Zakłócony sygnał nie jest powtarzany, żeby zegar biegł dalej.
    private func checkTimer(_ preset: TimerPreset, speed: Double) async throws -> String {
        if calibration == nil || noises.isEmpty { try await setSensitivity() }
        let settings = BandSettings.current
        let events = BandPlan.events(for: preset, settings).filter { !$0.series.isEmpty }
        log("Timer \(preset.minutes) min, \(speed) razy szybciej")
        try await announce("Ruszył timer \(durationText(preset.minutes))")
        let start = VibrationRecorder.now
        var good = 0, disturbed = 0, noisy = 0
        for event in events {
            status = "Czekam na sygnał po \(shortTime(Int(event.second)))"
            while VibrationRecorder.now < start + event.second / speed { try await pause(0.2) }
            let position = recorder.gravity(), began = VibrationRecorder.now
            guard let zero = await play(event.series, settings) else { try check(); throw Failure(text: "Opaska nie potwierdza poleceń") }
            try await pause(1)
            let end = VibrationRecorder.now - 0.3
            let disturbance = recorder.disturbance(from: began, to: end, rest: position, tapLimit: tapLimit, moveLimit: moveLimit)
            let recorded = recorder.frames(from: began, to: end)
            let buzzes = found(in: recorded)
            let result = read(calibration.flatMap { recorded[$0.channel] } ?? [], end: end, series: event.series, settings)
            if disturbance != nil { disturbed += 1 } else if result.noisy { noisy += 1 } else if result.good { good += 1 }
            log("\(shortTime(Int(event.second))) [\(event.series.map(String.init).joined(separator: ","))]; \(disturbance.map { "ZAKŁÓCONE \($0.rawValue)" } ?? describe(result)); \(buzzes.map { "\(ms($0.start - zero))+\(ms($0.length))" }.joined(separator: " ")); \(trace(recorded))")
            await checkSilence(buzzes, event.series)
        }
        return "Timer \(durationText(preset.minutes)): dobrze \(good) z \(events.count) sygnałów" + (disturbed > 0 ? ", zakłócone ruchem \(disturbed)" : "") + (noisy > 0 ? ", zagłuszone \(noisy)" : "")
    }

    // MARK: Dźwięk i mowa

    private func beep(_ frequencies: [Double], length: Double = 0.12) {
        player = try? AVAudioPlayer(data: Tone.wav(frequencies, length: length))
        player?.play()
    }

    /// Mówi i czeka do końca wypowiedzi, żeby głos nie trafił do mikrofonu.
    private func announce(_ text: String) async throws {
        status = text
        var finished = false
        let observer = NotificationCenter.default.addObserver(forName: UIAccessibility.announcementDidFinishNotification, object: nil, queue: .main) { _ in
            finished = true
        }
        defer { NotificationCenter.default.removeObserver(observer) }
        speaker.say(text, after: 0.5)
        guard UIAccessibility.isVoiceOverRunning else { return try await pause(1) }
        for _ in 0..<40 where !finished { try await pause(0.2) }
        try await pause(0.3)
    }

    // MARK: Warunki

    /// iOS nie mówi wprost, czy działa tryb samolotowy, ale widać po nim brak sieci.
    private func conditions() async -> String {
        let monitor = NWPathMonitor()
        let path = await withCheckedContinuation { (done: CheckedContinuation<NWPath, Never>) in
            var answered = false
            monitor.pathUpdateHandler = { path in
                guard !answered else { return }
                answered = true
                done.resume(returning: path)
            }
            monitor.start(queue: .main)
        }
        monitor.cancel()
        let network = path.status != .satisfied ? "brak, czyli tryb samolotowy albo brak zasięgu"
            : path.usesInterfaceType(.wifi) ? "Wi-Fi" : path.usesInterfaceType(.cellular) ? "komórkowa" : "inna"
        UIDevice.current.isBatteryMonitoringEnabled = true
        let battery = Int((UIDevice.current.batteryLevel * 100).rounded())
        return "\(Date().formatted(date: .numeric, time: .shortened)), sieć: \(network), bateria iPhone'a \(battery)%, "
            + "oszczędzanie: \(ProcessInfo.processInfo.isLowPowerModeEnabled ? "tak" : "nie"), "
            + "głośność \(Int(AVAudioSession.sharedInstance().outputVolume * 100))%"
    }

    // MARK: Log

    /// Ostatni pomiar, bez starszych.
    var lastRun: [String] { Array(lines[(lines.lastIndex { $0.hasPrefix("--- ") } ?? 0)...]) }
    var lastLog: String { ([header] + lastRun).joined(separator: "\n") }

    func copyLast() { UIPasteboard.general.string = lastLog }

    var header: String { "\(AppInfo.header), opaska \(link.model ?? "nieznana")\n\(Self.legend)" }
    var fullLog: String { ([header] + lines).joined(separator: "\n") }

    func copyLog() { UIPasteboard.general.string = fullLog }

    func clear() {
        lines = []
        results = []
        UserDefaults.standard.removeObject(forKey: "measureLog")
        refreshURLs()
    }

    private func log(_ line: String) {
        lines = lines.suffix(600) + [line]
        UserDefaults.standard.set(lines, forKey: "measureLog")
    }

    private func refreshURLs() {
        issueURLs = GestureLog.issueURLs(header: header, lines: lastRun, title: "Pomiar wibracji opaski")
    }

    private func ms(_ seconds: Double) -> Int { Int((seconds * 1000).rounded()) }
    private func short(_ value: Double) -> String { String(format: "%.5f", value) }
    private func seconds(_ ms: Int) -> String { "\((Double(ms) / 1000).formatted(.number.precision(.fractionLength(0...2)).locale(Locale(identifier: "pl")))) s" }
    private func spoken(_ series: [Int]) -> String {
        let list = series.filter { $0 > 0 }
        return list.isEmpty ? "nic" : list.map(String.init).joined(separator: ", ")
    }
}

import AVFoundation
import Network
import SwiftUI

/// Pomiar wibracji opaski iPhone'em, który na niej leży. Po rozpoczęciu wszystko dzieje się samo:
/// przed każdą próbą aplikacja czeka na spokój, a próbę zakłóconą ruchem lub stuknięciem powtarza.
@MainActor
final class BandMeasure: ObservableObject {
    enum Kind: String {
        case place = "Szukanie miejsca", sensitivity = "Czułość", all = "Pomiar rytmu", signals = "Próba sygnałów", timer = "Cały timer"
        case lengths = "Długości wibracji", everything = "Wszystkie pomiary", session = "Test prawdziwej sesji", auto = "Test automatyczny"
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
    /// Zgłoszenie do otwarcia po teście, gdy aplikacja nie może wysłać wyników sama.
    @Published var pendingURL: URL?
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

    func start(_ kind: Kind, preset: TimerPreset? = nil, speed: Double = 1, in session: MassageSession? = nil) {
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
                case .session: try await checkSession(preset ?? TimerPreset(minutes: 30), speed: speed, session).text
                case .auto: try await runPlans(preset ?? TimerPreset(minutes: 30), session)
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
            guard kind == .auto, end != .stopped, GitHubReport.token == nil else { return }
            // Najpierw wynik ma wybrzmieć.
            try? await Task.sleep(for: .seconds(2 + Double(message.count) * 0.07))
            pendingURL = issueURLs.first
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
            log("\(name); \(disturbance.map { "ZAKŁÓCONE \($0.rawValue)" } ?? "czysto"); \(buzzes.count): \(list)\(endings(link.plays.last)); \(trace(recorded))")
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

    /// Trzy rodzaje wibracji osobno, a potem cały sygnał 27 minut złożony z nich.
    private func checkLengths() async throws -> String {
        if calibration == nil || noises.isEmpty { try await setSensitivity() }
        var settings = BandSettings.current
        settings.style = .lengths
        var parts: [String] = [], good = 0
        for (name, beat) in [("krótka", BandBeat.short), ("średnia", .long(BandSettings.middleWave)), ("długa", .long(settings.longWave ?? 2000))] {
            var lengths: [Double] = []
            for number in 1...3 {
                let result = try await matches([beat], settings, "Wibracja \(name), \(number)")
                good += result.good ? 1 : 0
                if let length = result.readings.first?.length, length > 0 { lengths.append(Double(length)) }
            }
            parts.append("\(name) \(lengths.isEmpty ? "nie wyszła" : seconds(Int(VibrationAnalysis.median(lengths))))")
        }
        var whole = 0
        for number in 1...2 where try await matches(BandPlan.signal(SignalPlan.elapsed(27), settings), settings, "Trzy długości, 27 minut, \(number)").good { whole += 1 }
        return "Trzy rodzaje wibracji: \(parts.joined(separator: ", ")). Pojedynczo dobrze \(good) z 9, w całym sygnale \(whole) z 2"
    }

    // MARK: Pomiar rytmu i ustawienia

    private func measureAll() async throws -> String {
        try await setSensitivity()
        var settings = BandSettings.current
        settings.trim = 0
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
                let result = try await matches([2, 1, 3, 4].map(BandBeat.buzzes), settings, "Serie, runda \(round), \(number)")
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
        for way in [BandWake.ping, .call, .none] {
            settings.wake = way
            var good = 0
            for number in 1...3 {
                status = "Czekam, aż opaska zaśnie"
                try await pause(20)
                good += try await matches([.buzzes(3)], settings, "Po ciszy, \(way.name), \(number)").good ? 1 : 0
            }
            if good > woken.good { woken = (good, way) }
            if good == 3 { break }
        }
        settings.wake = woken.way

        // Krótsza cisza niż głęboki sen: do logu, czy pierwsza seria jest wtedy cała i bez dodatkowego bzyknięcia.
        for rest in [4, 7] {
            for number in 1...2 {
                try await pause(Double(rest))
                _ = try await matches([.buzzes(2)], settings, "Po ciszy \(rest) s, \(number)")
            }
        }

        // Najkrótsza przerwa, przy której serie są wyraźnie osobne. Zapas chroni przed wahaniami opóźnień.
        var shortest = 1500
        for pause in [1000, 700, 500, 300] {
            settings.pause = pause
            guard try await matches([2, 2, 2].map(BandBeat.buzzes), settings, "Przerwa \(pause) ms").good else { break }
            shortest = pause
        }
        settings.pause = BandSettings.pauses.first { $0 > shortest } ?? shortest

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
    private func matches(_ series: [BandBeat], _ settings: BandSettings, _ name: String) async throws -> Outcome {
        var result = Outcome(readings: [])
        for attempt in 1...3 {
            let trial = try await trial("\(name) [\(series.map(\.code).joined(separator: ","))]") { await self.play(series, settings) }
            result = read(trial.frames, trial.buzzes, end: trial.end, series: series, settings)
            result.disturbed = trial.disturbance != nil
            log("  \(describe(result))")
            if let first = link.starts.first, trial.buzzes.contains(where: { first - 2.2...first - 0.5 ~= $0.start && 0.2...0.4 ~= $0.length }) {
                log("  Uwaga: bzyknięcie przy budzeniu opaski")
            }
            await checkSilence(trial.buzzes)
            if !result.noisy || result.disturbed || attempt == 3 { break }
        }
        return result
    }

    private func read(_ frames: [VibrationFrame], _ buzzes: [Buzz], end: Double, series: [BandBeat], _ settings: BandSettings, starts: [Double]? = nil) -> Outcome {
        let starts = starts ?? link.starts
        guard let calibration, starts.count == series.count else { return Outcome(readings: []) }
        let threshold = calibration.threshold(usedPosition)
        return Outcome(readings: series.indices.map { index in
            let limit = index + 1 < starts.count ? starts[index + 1] - 0.05 : end
            guard case .buzzes(let count) = series[index] else {
                return SeriesReading(buzzes, start: starts[index], limit: limit, beat: series[index])
            }
            return SeriesReading(frames, start: starts[index], limit: limit, expected: count, timing: settings.usedTiming, threshold: threshold)
        })
    }

    private func describe(_ result: Outcome) -> String {
        let cut = result.readings.filter(\.cut).count
        let lengths = result.readings.filter { $0.length > 0 }.map { String($0.length) }
        return "policzone \(result.counted.map(String.init).joined(separator: ","))\(cut > 0 ? ", ucięte \(cut)" : ""), "
            + "przesunięcia \(result.readings.map { String($0.delay) }.joined(separator: ","))"
            + (lengths.isEmpty ? ": " : ", długości \(lengths.joined(separator: ",")): ")
            + (result.noisy ? "zagłuszone" : result.good ? "dobrze" : "źle")
    }

    /// Kiedy opaska potwierdziła koniec każdego elementu.
    private func endings(_ play: BandLink.Play?) -> String {
        guard let play, !play.ends.isEmpty else { return "" }
        return "; koniec po " + zip(play.starts, play.ends).map { String(ms($1 - $0)) }.joined(separator: ",")
    }

    /// Opaska potwierdziła polecenia, a milczała: do logu trafia jej bateria.
    private func checkSilence(_ buzzes: [Buzz]) async {
        guard buzzes.isEmpty else { return }
        log("  Opaska milczała, sprawdzam ją")
        await link.askBattery()
        try? await Task.sleep(for: .milliseconds(500))
    }

    private func play(_ series: [BandBeat], _ settings: BandSettings) async -> Double? {
        await link.perform(series, settings) ? link.starts.first : nil
    }

    // MARK: Próby gotowych ustawień

    private func checkSignals(_ settings: BandSettings) async throws -> String {
        if calibration == nil || noises.isEmpty { try await setSensitivity() }
        let signals = [("27 minut", BandPlan.signal(SignalPlan.elapsed(27), settings)),
                       ("finisz", BandPlan.finish(settings)), ("koniec", BandPlan.end(settings))]
        var parts: [String] = []
        for (name, series) in signals {
            let result = try await matches(series, settings, name)
            parts.append("\(name): \(result.good ? "dobrze" : result.noisy ? "zagłuszone" : "powinno być \(spoken(series)), jest \(result.counted.map(String.init).joined(separator: ", "))")")
        }
        return parts.joined(separator: ". ")
    }

    /// Wszystkie sygnały timera w przyspieszonym tempie. Zakłócony sygnał nie jest powtarzany, żeby zegar biegł dalej.
    private func checkTimer(_ preset: TimerPreset, speed: Double) async throws -> String {
        if calibration == nil || noises.isEmpty { try await setSensitivity() }
        let settings = BandSettings.current
        let events = BandPlan.events(for: preset, settings)
        log("Timer \(preset.minutes) min, \(speed) razy szybciej")
        try await announce("Ruszył timer \(durationText(preset.minutes))")
        let start = VibrationRecorder.now
        var good = 0, disturbed = 0, noisy = 0
        for event in events {
            status = "Czekam na sygnał po \(shortTime(Int(event.second)))"
            while VibrationRecorder.now < start + event.second / speed { try await pause(0.2) }
            let position = recorder.gravity(), began = VibrationRecorder.now
            guard let zero = await play(event.beats, settings) else { try check(); throw Failure(text: "Opaska nie potwierdza poleceń") }
            try await pause(1)
            let end = VibrationRecorder.now - 0.3
            let disturbance = recorder.disturbance(from: began, to: end, rest: position, tapLimit: tapLimit, moveLimit: moveLimit)
            let recorded = recorder.frames(from: began, to: end)
            let buzzes = found(in: recorded)
            let result = read(calibration.flatMap { recorded[$0.channel] } ?? [], buzzes, end: end, series: event.beats, settings)
            if disturbance != nil { disturbed += 1 } else if result.noisy { noisy += 1 } else if result.good { good += 1 }
            log("\(shortTime(Int(event.second))) [\(event.beats.map(\.code).joined(separator: ","))]; \(disturbance.map { "ZAKŁÓCONE \($0.rawValue)" } ?? describe(result)); \(buzzes.map { "\(ms($0.start - zero))+\(ms($0.length))" }.joined(separator: " ")); \(trace(recorded))")
            await checkSilence(buzzes)
        }
        return "Timer \(durationText(preset.minutes)): dobrze \(good) z \(events.count) sygnałów" + (disturbed > 0 ? ", zakłócone ruchem \(disturbed)" : "") + (noisy > 0 ? ", zagłuszone \(noisy)" : "")
    }

    // MARK: Prawdziwa sesja

    /// Uruchamia zwykłą sesję ze wszystkimi ustawieniami i zapisuje każdą wibrację opaski, także taką, której nie powinno być.
    private func checkSession(_ original: TimerPreset, speed: Double, _ session: MassageSession?) async throws -> TestScore {
        guard let session else { throw Stopped() }
        if calibration == nil || noises.isEmpty || kind == .session { try await setSensitivity() }
        let settings = BandSettings.current, timing = settings.usedTiming
        var preset = original
        // Alarm systemowy zagłuszyłby ostatnie wibracje.
        preset.endsWithAlarm = false
        if let data = try? JSONEncoder().encode(preset) { log("Timer: \(String(decoding: data, as: UTF8.self))") }
        if let data = try? JSONEncoder().encode(settings) { log("Opaska: \(String(decoding: data, as: UTF8.self))") }
        log("Tempo: \(Int(speed)). Dźwięki iPhone'a wyłączone na czas testu")
        try await waitForCalm()

        let oldSpeed = session.testSpeed
        session.isQuiet = true
        session.testSpeed = speed
        defer {
            session.stop()
            session.isQuiet = false
            session.testSpeed = oldSpeed
        }
        let first = link.plays.count
        var from = VibrationRecorder.now
        await session.start(preset, index: 0)
        guard let resumed = session.running?.resumed else { throw Failure(text: "Sesja nie ruszyła") }
        let began = VibrationRecorder.now - Date().timeIntervalSince(resumed)
        let events = BandPlan.events(for: preset, settings)
        let names = ["start"] + events.map { $0.id == "finish" ? "finisz" : $0.id == "end" ? "koniec" : shortTime(Int($0.second)) }
        let dates = [began] + events.map { began + $0.second / speed }

        var good = 0, disturbed = 0, noisy = 0, added = 0, missing = 0
        for index in names.indices {
            status = "Test trwa"
            // Sygnał może się spóźnić, gdy opaska musi się połączyć.
            while link.plays.count <= first + index || link.isPlaying {
                if link.plays.count <= first + index, VibrationRecorder.now > dates[index] + 4 { break }
                try await pause(0.2)
            }
            guard link.plays.count > first + index else {
                missing += 1
                log("\(names[index]): SYGNAŁ NIE WYSZEDŁ")
                continue
            }
            // Do następnego sygnału słychać też wszystko, co przyszło po drodze.
            let next = index + 1 < dates.count ? dates[index + 1] - 2.2 : VibrationRecorder.now + 5
            while VibrationRecorder.now < next + 0.4 { try await pause(0.1) }
            let to = VibrationRecorder.now - 0.3, play = link.plays[first + index]
            let disturbance = recorder.disturbance(from: from, to: to, rest: nil, tapLimit: tapLimit, moveLimit: moveLimit)
            let recorded = recorder.frames(from: from, to: to)
            let frames = calibration.flatMap { recorded[$0.channel] } ?? [], buzzes = found(in: recorded)
            let result = read(frames, buzzes, end: min(to, (play.starts.last ?? to) + (play.beats.last?.end(timing) ?? 0) + 0.9), series: play.beats, settings, starts: play.starts)
            let extras = VibrationAnalysis.extras(buzzes, frames: frames, beats: play.beats, starts: play.starts,
                                                  timing: timing, loudness: (calibration?.signal ?? 0) * 0.5)
            let zero = play.starts.first ?? from, clean = disturbance == nil && result.good && extras.isEmpty
            if disturbance != nil { disturbed += 1 } else if result.noisy { noisy += 1 } else {
                if clean { good += 1 }
                added += extras.count
            }
            let list = extras.map { "\(ms($0.start - zero))+\(ms($0.length))" }.joined(separator: " ")
            log("\(names[index]) [\(play.beats.map(\.code).joined(separator: ","))]; opóźnienie \(ms(zero - dates[index])); "
                + "\(disturbance.map { "ZAKŁÓCONE \($0.rawValue)" } ?? describe(result))\(extras.isEmpty ? "" : "; DODATKOWE \(list)"); "
                + "\(buzzes.map { "\(ms($0.start - zero))+\(ms($0.length))" }.joined(separator: " "))\(endings(play))"
                // Przebieg tylko wtedy, gdy jest co wyjaśniać.
                + (clean ? "" : "; od \(ms(from - zero)) \(trace(recorded))"))
            from = to
        }
        let text = "Test \(durationText(preset.minutes)): dobrze \(good) z \(names.count) sygnałów"
            + (added > 0 ? ", dodatkowe wibracje \(added)" : ", bez dodatkowych wibracji")
            + (missing > 0 ? ", nie wyszło \(missing)" : "") + (disturbed > 0 ? ", zakłócone ruchem \(disturbed)" : "")
            + (noisy > 0 ? ", zagłuszone \(noisy)" : "")
        return TestScore(good: good, total: names.count, extras: added, disturbed: disturbed + noisy, text: text)
    }

    // MARK: Plan testów

    /// Wykonuje plan z repozytorium, wysyła wyniki i czeka na następny, dopóki plan tego chce.
    private func runPlans(_ preset: TimerPreset, _ session: MassageSession?) async throws -> String {
        var plan = await GitHubReport.plan()
        log(plan == nil ? "Plan z aplikacji, bez połączenia z GitHubem" : "Plan z GitHuba")
        if plan == nil { plan = GitHubReport.bundledPlan() }
        guard var current = plan else { throw Failure(text: "Brak planu testów") }
        var message = ""
        while true {
            log("Plan \(current.id): \(current.title)")
            var last = ""
            for step in current.steps {
                let score = try await run(step, preset, session)
                if step.action == .session || last.isEmpty { last = score.text }
            }
            if !current.steps.isEmpty {
                let settings = BandSettings.current
                message = "Zapis minut: \((settings.style ?? .series).name.lowercased()). \(last)"
                if let data = try? JSONEncoder().encode(settings) { log("Ustawienia po planie: \(String(decoding: data, as: UTF8.self))") }
                log("Koniec planu \(current.id): \(message)")
                if GitHubReport.token != nil {
                    status = "Wysyłam wyniki"
                    let sent = await GitHubReport.send(title: "Test automatyczny, plan \(current.id)", header: header, lines: lastRun)
                    message += sent ? ". Wyniki wysłane" : ". Wyniki wyślę, gdy wróci internet"
                }
            }
            guard GitHubReport.token != nil, let next = try await nextPlan(after: current) else { return message }
            current = next
            log("--- \(Kind.auto.rawValue), kolejny plan")
        }
    }

    private func nextPlan(after current: TestPlan) async throws -> TestPlan? {
        guard let minutes = current.waitMinutes, minutes > 0, !current.steps.isEmpty else { return nil }
        status = "Czekam na następny plan testów"
        let limit = VibrationRecorder.now + min(minutes, 60) * 60
        while VibrationRecorder.now < limit {
            // Opaska może się w tym czasie rozłączyć, więc liczy się tylko przerwanie.
            try? await Task.sleep(for: .seconds(30))
            if Task.isCancelled { throw Stopped() }
            if let plan = await GitHubReport.plan(), plan.id != current.id { return plan }
        }
        return nil
    }

    /// Nieudany lub zakłócony krok jest powtarzany raz, w razie potrzeby po ponownym połączeniu.
    private func run(_ step: TestPlan.Step, _ preset: TimerPreset, _ session: MassageSession?) async throws -> TestScore {
        log("-- \(step.name ?? step.action.rawValue)")
        var score = TestScore()
        for attempt in 1...2 {
            if link.state != .ready {
                _ = await link.reconnect()
                noises = [:]
            }
            do {
                score = try await perform(step, preset, session)
                if score.disturbed == 0 || score.isPerfect || step.action == .choose { break }
            } catch let failure as Failure {
                log("Krok nieudany: \(failure.text)")
                score = TestScore(total: 1, text: failure.text)
                if attempt == 2 { break }
                try? await Task.sleep(for: .seconds(5))
            }
            if Task.isCancelled { throw Stopped() }
        }
        log("-- Wynik kroku: dobrze \(score.good) z \(score.total), dodatkowe \(score.extras), zakłócone \(score.disturbed)")
        return score
    }

    private func perform(_ step: TestPlan.Step, _ preset: TimerPreset, _ session: MassageSession?) async throws -> TestScore {
        let settings = BandSettings.current
        switch step.action {
        case .sensitivity:
            try await setSensitivity()
            return TestScore()
        case .rhythm:
            return TestScore(text: try await measureAll())
        case .apply:
            guard let new = JSONValue.merged(settings, step.settings) else { throw Failure(text: "Błędne ustawienia w planie") }
            BandSettings.current = new
            return TestScore()
        case .beats:
            guard let beats = step.beats.flatMap(TestPlan.beats) else { throw Failure(text: "Błędny sygnał w planie") }
            return try await checkBeats(beats, times: min(10, max(1, step.times ?? 1)), rest: min(60, max(0, step.rest ?? 0)))
        case .session:
            let base = step.timer == nil ? preset : TimerPreset(minutes: 15)
            guard let timer = JSONValue.merged(base, step.timer), (1...TimerPreset.longest).contains(timer.minutes) else { throw Failure(text: "Błędny timer w planie") }
            return try await checkSession(timer, speed: min(5, max(1, step.speed ?? (timer.minutes > 20 ? 5 : 3))), session)
        case .choose:
            var best: (score: TestScore, settings: BandSettings)?
            defer { BandSettings.current = best?.settings ?? settings }
            for variant in step.variants ?? [] {
                guard let changed = JSONValue.merged(settings, variant) else { throw Failure(text: "Błędne ustawienia w planie") }
                BandSettings.current = changed
                if let data = try? JSONEncoder().encode(variant) { log("Wariant \(String(decoding: data, as: UTF8.self))") }
                var score = TestScore()
                for inner in step.steps ?? [] { score = score + (try await run(inner, preset, session)) }
                if best == nil || score.isBetter(than: best!.score) { best = (score, changed) }
                if score.isPerfect { break }
            }
            return best?.score ?? TestScore()
        }
    }

    /// Ten sam sygnał kilka razy po podanej ciszy, razem ze zbędnymi wibracjami.
    private func checkBeats(_ beats: [BandBeat], times: Int, rest: Double) async throws -> TestScore {
        if calibration == nil || noises.isEmpty { try await setSensitivity() }
        let settings = BandSettings.current, code = beats.map(\.code).joined(separator: ",")
        var score = TestScore(total: times)
        for number in 1...times {
            try await pause(rest)
            let trial = try await trial("Sygnał [\(code)] po \(Int(rest)) s, \(number)") { await self.play(beats, settings) }
            var result = read(trial.frames, trial.buzzes, end: trial.end, series: beats, settings)
            result.disturbed = trial.disturbance != nil
            let extras = VibrationAnalysis.extras(trial.buzzes, frames: trial.frames, beats: beats, starts: link.starts,
                                                  timing: settings.usedTiming, loudness: (calibration?.signal ?? 0) * 0.5)
            log("  \(describe(result))\(extras.isEmpty ? "" : ", DODATKOWE \(extras.count)")")
            if result.disturbed || result.noisy { score.disturbed += 1 } else {
                score.extras += extras.count
                if result.good, extras.isEmpty { score.good += 1 }
            }
        }
        return score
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
    private func spoken(_ beats: [BandBeat]) -> String { beats.map(\.name).joined(separator: ", ") }
}

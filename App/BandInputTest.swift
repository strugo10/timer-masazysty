import AVFoundation
import MediaPlayer
import SwiftUI

/// Test na żywo: co iPhone odbiera z opaski. Aplikacja sama mówi, co zrobić, i od razu odpowiada na każdy sygnał.
@MainActor
final class BandInputTest: ObservableObject {
    enum Step: String, CaseIterable, Identifiable {
        case call, message, wear, wave, touch, taps, find, music, free

        var id: String { rawValue }

        /// Kolejność testu krok po kroku: najpierw to, co da się zrobić bez wzroku.
        static let guided: [Step] = [.call, .message, .wear, .wave, .touch, .taps, .find, .music]

        var title: String {
            switch self {
            case .call: "Połączenie na opasce"
            case .message: "Wiadomość na opasce"
            case .wear: "Zdjęcie i założenie opaski"
            case .wave: "Machanie ręką"
            case .touch: "Dotykanie ekranu jednym i dwoma palcami"
            case .taps: "Liczenie stuknięć w opaskę"
            case .find: "Szukanie telefonu"
            case .music: "Przyciski muzyki"
            case .free: "Nasłuch na żywo"
            }
        }

        var needsSight: Bool { self == .find || self == .music }

        /// To słychać na początku kroku i widać na ekranie.
        var instruction: String {
            switch self {
            case .call:
                "Opaska zacznie bzyczeć tak, jakby ktoś dzwonił. Na jej ekranie pojawi się wtedy przycisk odrzucenia. "
                    + "Stukaj jednym palcem w dolną część ekranu opaski: najpierw po lewej, potem pośrodku, potem po prawej. "
                    + "Gdy trafisz, bzyczenie ustanie, a iPhone powie, co odebrał."
            case .message:
                "Opaska stuknie raz i pokaże wiadomość. Dotknij środka jej ekranu, potem przesuń palcem z dołu do góry i stuknij w dolną część. "
                    + "Na koniec przesuń palcem w bok, żeby usunąć wiadomość."
            case .wear:
                "Zdejmij opaskę z ręki i połóż ją na stole ekranem do góry. Policz do dziesięciu, a potem załóż ją z powrotem. iPhone powie, gdy zauważy każdą zmianę."
            case .wave:
                "Opaska ma być na ręce. Po sygnale machaj tą ręką w przód i w tył, jak przy szybkim marszu, przez dwadzieścia sekund. Przy każdej zmianie licznika iPhone zagra dźwięk."
            case .touch:
                "Po sygnale stuknij ekran opaski trzy razy jednym palcem, potem trzy razy dwoma palcami, a na końcu przesuń palcem w górę, w dół i w bok. "
                    + "Opaski tej rodziny zwykle tego nie wysyłają, więc cisza też jest wynikiem."
            case .taps:
                "Sprawdzę, czy opaska odróżnia jedno, dwa, trzy i cztery stuknięcia. Przed każdą próbą powiem, ile razy stuknąć. Stukaj energicznie jednym palcem w środek ekranu opaski, a potem trzymaj rękę bez ruchu."
            case .find:
                "Ten krok wymaga wzroku albo pomocy. Na ekranie opaski z zegarem przesuń palcem z dołu do góry, żeby otworzyć listę funkcji. "
                    + "Znajdź na niej pozycję Znajdź telefon, czasem ukrytą pod Więcej, i stuknij ją. Żeby pominąć krok, stuknij ekran iPhone'a dwa razy dwoma palcami."
            case .music:
                "Ten krok wymaga wzroku albo pomocy. Otwórz na opasce ekran Muzyka: jest na liście funkcji albo obok zegara, po przesunięciu w bok. "
                    + "Naciśnij po kolei odtwarzanie, następny, poprzedni i głośność. Żeby pominąć krok, stuknij ekran iPhone'a dwa razy dwoma palcami."
            case .free:
                "Rób z opaską, co chcesz. iPhone powie o wszystkim, co odbierze, a przyciski z przypisaną czynnością od razu ją wykonają. "
                    + "Żeby zakończyć, stuknij ekran iPhone'a dwa razy dwoma palcami."
            }
        }

        /// Ile sekund czekać po instrukcji.
        var time: Double {
            switch self {
            case .call: 40
            case .message: 30
            case .wear: 45
            case .wave: 25
            case .touch: 25
            // Ten krok ma własny przebieg.
            case .taps: 0
            case .find: 60
            case .music: 75
            case .free: 1800
            }
        }
    }

    @Published private(set) var step: Step?
    @Published private(set) var status = "Gotowy"
    /// Co odebrano w każdym wykonanym kroku. Pusta lista oznacza, że nic nie przyszło.
    @Published private(set) var results: [Step: [String]] = [:]
    /// Raport zbiera wszystkie kroki, aż do wysłania albo wyczyszczenia, także po wyjściu z ekranu.
    @Published private(set) var lines: [String] = UserDefaults.standard.stringArray(forKey: BandInputTest.linesKey) ?? [] {
        didSet { UserDefaults.standard.set(lines, forKey: Self.linesKey) }
    }
    private static let linesKey = "bandInputLog"

    var isOn: Bool { task != nil }

    private let link = BandLink.shared
    private let speaker = Speaker()
    private let sounds = SoundPlayer()
    private let haptics = Haptics()
    private let remote = NowPlaying()
    @Published private var task: Task<Void, Never>?
    private var wantsNext = false, wantsRepeat = false
    private var began = Date()
    private var isCalling = false
    private var worn: Bool?, wearChanges = 0
    private var arrived = 0
    private var live: BandLive?, startSteps: Int?
    private var volume: NSKeyValueObservation?

    // MARK: Sterowanie

    func start(_ steps: [Step]) {
        guard task == nil else { return }
        began = Date()
        if !lines.isEmpty { lines.append("") }
        results = steps.count > 1 ? [:] : results.filter { $0.key != steps.first }
        ScreenAwake.set(.bandInput, true)
        task = Task {
            let message = await run(steps)
            finish()
            say(message)
            log("Wynik: \(message)")
        }
    }

    /// Kończy bieżący krok i przechodzi dalej.
    func next() { wantsNext = true }
    func again() { wantsRepeat = true }

    func stop() {
        guard let task else { return }
        task.cancel()
        wantsNext = true
        status = "Zatrzymuję"
    }

    private func finish() {
        if isCalling { link.silence() }
        isCalling = false
        link.onEvent = nil
        link.listener = nil
        volume = nil
        remote.stop()
        ScreenAwake.set(.bandInput, false)
        step = nil
        task = nil
        BandControl.shared.linkReady()
    }

    func clear() {
        lines = []
        results = [:]
    }

    // MARK: Przebieg

    private func run(_ steps: [Step]) async -> String {
        if link.state != .ready {
            say("Łączę z opaską")
            link.connect()
            for _ in 0..<60 where link.state != .ready && !Task.isCancelled { await pause(0.25) }
        }
        if Task.isCancelled { return "Przerwano" }
        guard link.state == .ready else { return "Opaska nie jest połączona. \(link.state.text)" }
        link.onEvent = { [weak self] in self?.received($0) }
        link.listener = { [weak self] in self?.log("  \($0)") }
        watchVolume()
        worn = nil
        link.request(.state)
        for (index, current) in steps.enumerated() {
            repeat {
                wantsRepeat = false
                await perform(current, number: steps.count > 1 ? "Krok \(index + 1) z \(steps.count). " : "")
            } while wantsRepeat && !Task.isCancelled
            if Task.isCancelled { return "Przerwano" }
        }
        return summary(steps)
    }

    private func perform(_ current: Step, number: String) async {
        step = current
        wantsNext = false
        results[current] = []
        wearChanges = 0
        live = nil
        startSteps = nil
        log("--- \(current.title)")
        // Inna aplikacja mogła w tym czasie przejąć opaskę.
        if link.state != .ready {
            link.connect()
            for _ in 0..<40 where link.state != .ready && !isOver { await pause(0.25) }
        }
        status = current.title
        await speaker.sayAndWait("\(number)\(current.title). \(current.instruction)") { [weak self] in self?.isOver ?? true }
        guard !isOver else { return }
        sounds.play("panelWlaczony")
        await pause(0.6)
        await begin(current)
        let limit = Date().addingTimeInterval(current.time)
        var renewal = Date().addingTimeInterval(12)
        while Date() < limit, !isOver, !isDone(current) {
            await pause(0.2)
            guard current == .call, !isOver else { continue }
            if !isCalling, !isDone(.call) {
                // Pierwszy przycisk już znamy, więc drugie połączenie służy do znalezienia następnego.
                await pause(3.5)
                if !isOver, await link.beginCall() != nil { isCalling = true }
                renewal = Date().addingTimeInterval(12)
            } else if Date() > renewal {
                // Opaska sama kończy zbyt długie połączenie.
                _ = await link.endCall()
                await pause(0.8)
                if isCalling, !isOver { _ = await link.beginCall() }
                renewal = Date().addingTimeInterval(12)
            }
        }
        await end(current)
        guard !wantsRepeat, !Task.isCancelled else { return }
        await report(current)
    }

    private var isOver: Bool { wantsNext || wantsRepeat || Task.isCancelled }

    private func isDone(_ step: Step) -> Bool {
        let count = results[step]?.count ?? 0
        return switch step {
        case .call, .message: count >= 2
        case .wear: wearChanges >= 2
        case .find: count >= 1
        case .music: count >= 6
        case .wave, .touch, .taps, .free: false
        }
    }

    private func begin(_ step: Step) async {
        switch step {
        case .call: isCalling = await link.beginCall() != nil
        case .message: link.showMessage("Dotknij mnie albo przesuń")
        case .wear: link.request(.state)
        case .wave: link.request(.live(true))
        case .music, .free:
            remote.start { [weak self] in self?.add("\(BandEvent.key($0).name), przez iOS") }
            link.request(.music(isPlaying: true))
        case .taps: await countTaps()
        case .touch, .find: break
        }
    }

    /// Cztery próby po osiem sekund. Do raportu trafia wszystko, co przyszło, razem z licznikiem ruchu.
    private func countTaps() async {
        link.request(.live(true))
        await pause(2)
        for count in 1...4 {
            guard !isOver else { return }
            let words = ["raz", "dwa razy", "trzy razy", "cztery razy"][count - 1]
            await speaker.sayAndWait("Po sygnale stuknij \(words)") { [weak self] in self?.isOver ?? true }
            log("Próba, stuknięcia: \(count)")
            arrived = 0
            sounds.play("etap1")
            for _ in 0..<40 where !isOver { await pause(0.2) }
            log("Koniec próby \(count), zdarzenia: \(arrived)")
        }
    }

    private func end(_ step: Step) async {
        switch step {
        case .call:
            if isCalling { _ = await link.endCall(); _ = await link.endCall() }
            isCalling = false
        case .message: link.hideMessage()
        case .wave:
            link.request(.live(false))
            if let first = startSteps, let last = live?.steps, last > first { results[.wave] = ["kroki, przybyło \(last - first)"] }
        case .taps: link.request(.live(false))
        case .music, .free: remote.stop()
        case .wear, .touch, .find: break
        }
        sounds.play("panelWylaczony")
        await pause(0.6)
    }

    private func report(_ step: Step) async {
        let found = results[step] ?? []
        log(found.isEmpty ? "Nic nie przyszło" : "Odebrano: \(found.joined(separator: "; "))")
        await speaker.sayAndWait(found.isEmpty ? "Z opaski nic nie przyszło" : "Ten krok działa. Odebrano: \(found.joined(separator: ", "))") { [weak self] in
            self?.isOver ?? true
        }
        // Opaska potwierdza stuknięciem, że rozmowa działa w obie strony.
        if !found.isEmpty, step != .free, !Task.isCancelled, link.state == .ready {
            link.play([.short])
            await pause(1.5)
        }
    }

    private func summary(_ steps: [Step]) -> String {
        if steps == [.free] { return "Koniec nasłuchu" }
        var good: [String] = [], bad: [String] = []
        for step in steps {
            if let found = results[step], !found.isEmpty { good.append(step.title) } else { bad.append(step.title) }
        }
        if good.isEmpty { return "Koniec testu. Nic nie zadziałało" }
        let text = "Koniec testu. Działa: \(good.joined(separator: ", "))"
        return bad.isEmpty ? text : "\(text). Bez odpowiedzi: \(bad.joined(separator: ", "))"
    }

    // MARK: Zdarzenia

    private func received(_ event: BandEvent) {
        switch event {
        case .live(let new):
            received(new)
        case .state(let state):
            guard let now = state.worn else { return }
            let before = worn
            worn = now
            // Odpowiedź na pytanie to stan sprzed testu. Część opasek nie odpowiada, więc pierwsza zmiana też się liczy.
            guard !state.isAnswer, before != now else { return }
            wearChanges += 1
            add(event.name)
        case .reject, .ignore:
            // Połączenie zakończyła już sama aplikacja.
            isCalling = false
            add(event.name)
        // To skutki naszych poleceń albo innych zdarzeń, a nie osobne dotknięcia.
        case .findPhoneEnded: break
        default: add(event.name)
        }
        if step == .free, let done = BandControl.shared.handle(event) { log("Wykonano: \(done)") }
    }

    private func received(_ new: BandLive) {
        defer { live = new }
        if step == .taps, let old = live, new.steps != old.steps || new.activity != old.activity {
            arrived += 1
            log("Kroki: \(new.steps ?? 0), ruch: \(new.activity ?? 0)")
        }
        guard step == .wave, let steps = new.steps else { return }
        guard let old = live?.steps else { return startSteps = steps }
        guard steps > old else { return }
        log("Kroki: \(steps - (startSteps ?? old)), ruch: \(new.activity ?? 0)")
        sounds.play("etap2")
        haptics.playReturn()
        results[.wave] = ["kroki"]
    }

    private func add(_ name: String) {
        guard let step else { return }
        arrived += 1
        log("Odebrano: \(name)")
        if results[step]?.contains(name) == false { results[step]?.append(name) }
        sounds.play("etap2")
        haptics.playReturn()
        say("Odebrano: \(name)", after: 0.5)
    }

    /// Pilot aparatu i część opasek zmieniają głośność iPhone'a, zamiast wysyłać osobny sygnał.
    private func watchVolume() {
        volume = AVAudioSession.sharedInstance().observe(\.outputVolume, options: [.old, .new]) { [weak self] _, change in
            guard let old = change.oldValue, let new = change.newValue, old != new else { return }
            Task { @MainActor in
                guard let self, let step = self.step, [.find, .music, .free].contains(step) else { return }
                self.add("głośność iPhone'a, \(new > old ? "głośniej" : "ciszej")")
            }
        }
    }

    // MARK: Raport

    var header: String { "\(AppInfo.header), opaska \(link.model ?? "nieznana")\nTest przycisków i ruchów opaski. Czas w sekundach od początku." }
    var report: String { ([header] + lines).joined(separator: "\n") }
    var issueURL: URL? {
        var part = lines
        while true {
            if let url = GestureLog.issueURL(header: header, lines: part, title: "Test przycisków opaski") { return url }
            if part.isEmpty { return nil }
            part = Array(part.suffix(part.count * 3 / 4))
        }
    }

    func send() async {
        say("Wysyłam")
        let sent = await GitHubReport.send(title: "Test przycisków opaski", header: header, lines: lines)
        if sent { lines = [] }
        say(sent ? "Wyniki wysłane" : "Wyniki wyślę, gdy wróci internet")
    }

    private func log(_ line: String) {
        let time = String(format: "%.1f", Date().timeIntervalSince(began))
        lines.append("\(time) \(line)")
        if lines.count > 1500 { lines.removeFirst(lines.count - 1500) }
    }

    private func say(_ text: String, after delay: Double = 0.2) {
        status = text
        speaker.say(text, after: delay)
    }

    private func pause(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }
}

/// Na czas testu aplikacja udaje odtwarzacz, bo tylko wtedy iOS oddaje jej przyciski muzyki z opaski.
@MainActor
final class NowPlaying {
    private var player: AVAudioPlayer?
    private var targets: [(MPRemoteCommand, Any)] = []

    func start(_ pressed: @escaping @MainActor (BandEvent.Key) -> Void) {
        stop()
        guard !KeepAlive.recording, let url = Bundle.main.url(forResource: "silence", withExtension: "wav") else { return }
        let audio = AVAudioSession.sharedInstance()
        // Bez mieszania z innymi, inaczej iOS nie uzna aplikacji za odtwarzacz.
        try? audio.setCategory(.playback, mode: .default)
        try? audio.setActive(true)
        player = try? AVAudioPlayer(contentsOf: url)
        player?.numberOfLoops = -1
        player?.play()
        let center = MPRemoteCommandCenter.shared()
        let commands: [(MPRemoteCommand, BandEvent.Key)] = [
            (center.playCommand, .play), (center.pauseCommand, .pause), (center.togglePlayPauseCommand, .play),
            (center.nextTrackCommand, .next), (center.previousTrackCommand, .previous)
        ]
        for (command, key) in commands {
            command.isEnabled = true
            let target: Any = command.addTarget { (_: MPRemoteCommandEvent) -> MPRemoteCommandHandlerStatus in
                Task { @MainActor in pressed(key) }
                return .success
            }
            targets.append((command, target))
        }
        let info: [String: Any] = [
            MPMediaItemPropertyTitle: "tricky timer", MPMediaItemPropertyArtist: "Test opaski",
            MPMediaItemPropertyPlaybackDuration: 600.0, MPNowPlayingInfoPropertyElapsedPlaybackTime: 0.0, MPNowPlayingInfoPropertyPlaybackRate: 1.0
        ]
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    func stop() {
        guard player != nil else { return }
        for (command, target) in targets { command.removeTarget(target) }
        targets = []
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        player?.stop()
        player = nil
        KeepAlive.restoreAudio()
    }
}

struct BandInputView: View {
    @EnvironmentObject private var session: MassageSession
    @ObservedObject private var link = BandLink.shared
    @StateObject private var test = BandInputTest()
    @Environment(\.openURL) private var openURL

    var body: some View {
        Form {
            controls
            if let step = test.step {
                Section(step.title) { Text(step.instruction) }
            }
            stepList
            if !test.lines.isEmpty, !test.isOn { sending }
            BandButtonRows()
        }
        .navigationTitle("Przyciski i ruchy opaski")
        .navigationBarTitleDisplayMode(.inline)
        .contextHelp(.bandInput)
        .accessibilityAction(.magicTap) {
            let steps: [BandInputTest.Step] = session.running == nil ? BandInputTest.Step.guided : [.free]
            if test.isOn { test.next() } else { test.start(steps) }
        }
        .task { if BandSettings.current.mode == .direct { link.connect() } }
        .onDisappear { test.stop() }
    }

    private var controls: some View {
        Section {
            LabeledContent("Opaska", value: link.state.text)
            Text(test.status)
            if test.isOn {
                if test.step != .free {
                    Button("Dalej") { test.next() }
                    Button("Powtórz ten krok") { test.again() }
                }
                Button("Zatrzymaj test", role: .destructive) { test.stop() }
            } else {
                Button("Rozpocznij test krok po kroku") { test.start(BandInputTest.Step.guided) }.disabled(session.running != nil)
                Button("Nasłuch na żywo") { test.start([.free]) }
            }
        } footer: {
            Text(session.running == nil ? "iPhone powie, co zrobić, i od razu odpowie na każdy sygnał z opaski. Stuknięcie ekranu dwa razy dwoma palcami rozpoczyna test, a potem przechodzi dalej."
                 : "Trwa timer, więc działa tylko nasłuch na żywo. Przyciski opaski sterują timerem.")
        }
    }

    private var stepList: some View {
        Section("Pojedyncze kroki") {
            ForEach(BandInputTest.Step.guided) { step in
                Button { test.start([step]) } label: {
                    VStack(alignment: .leading) {
                        Text(step.title + (step.needsSight ? ", potrzebny wzrok" : ""))
                        if let found = test.results[step], test.step != step {
                            Text(found.isEmpty ? "Nic nie przyszło" : "Działa: \(found.joined(separator: ", "))").font(.subheadline).foregroundStyle(Color.secondary)
                        }
                    }
                }
                .disabled(test.isOn || session.running != nil)
            }
        }
    }

    private var sending: some View {
        Section {
            Button("Wyślij wyniki na GitHub") {
                if GitHubReport.token != nil { Task { await test.send() } } else if let url = test.issueURL {
                    UIPasteboard.general.string = test.report
                    openURL(url)
                }
            }
            Button("Kopiuj wyniki") { UIPasteboard.general.string = test.report }
            ShareLink("Udostępnij wyniki", item: test.report)
            Button("Wyczyść wyniki", role: .destructive) { test.clear() }
        } header: {
            Text("Wyniki")
        } footer: {
            Text("Raport zbiera wszystkie wykonane kroki, więc wystarczy wysłać go raz, na końcu. Zgłoszenie na GitHubie jest publiczne. Bez tokenu trzeba je zatwierdzić na stronie przyciskiem Create.")
        }
    }
}

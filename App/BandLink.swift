import CoreBluetooth

/// Rodzina opaski, rozpoznana po usługach Bluetooth. Każda ma inny język poleceń.
enum BandFamily: String, Codable {
    /// Usługa FE95 z szyfrowaniem, np. Redmi Band Pro. Wymaga klucza.
    case xiaomi
    /// Zwykła usługa alarmu, np. Mi Smart Band 4. Działa bez klucza.
    case huami

    var name: String {
        switch self {
        case .xiaomi: "Xiaomi, sterowanie z kluczem"
        case .huami: "Huami lub zgodna, sterowanie bez klucza"
        }
    }
}

/// Bezpośrednie połączenie z jedną opaską. Korzysta z tego, że opaska jest już połączona z iPhone'em przez aplikację
/// producenta, więc sama jej nie paruje. Listę opasek i Bluetooth prowadzi `BandHub`.
@MainActor
final class BandLink: NSObject, ObservableObject {
    let id: String
    @Published private(set) var name: String
    @Published private(set) var family: BandFamily?
    /// Wibracje tej opaski.
    @Published var settings: BandSettings { didSet { settings.saveOwn(id) } }
    /// Przyciski i ruchy tej opaski.
    let control: BandControl

    init(id: String, name: String, family: BandFamily?) {
        self.id = id
        self.name = name
        self.family = family
        settings = BandSettings.own(id) ?? (family == .huami ? .huami : .current)
        control = BandControl(id: id)
        super.init()
        control.link = self
    }

    var isHuami: Bool { family == .huami }
    var hasKey: Bool { BandKey.load(id) != nil }

    enum State: Equatable {
        case idle, bluetoothOff, denied, unsupported, searching, notFound, connecting, noAnswer, ready, noAlert
        case noKey, wrongKey, loggingIn, noLogin, taken

        var text: String {
            switch self {
            case .idle: "Niepołączona"
            case .bluetoothOff: "Bluetooth jest wyłączony"
            case .denied: "Brak zgody na Bluetooth. Włącz ją w Ustawieniach iPhone'a"
            case .unsupported: "Ten telefon nie obsługuje Bluetooth"
            case .notFound: "Nie znaleziono opaski. Sprawdź, czy jest połączona w aplikacji producenta"
            case .searching: "Szukam opaski"
            case .connecting: "Łączenie"
            case .noAnswer: "Znaleziono opaskę, ale nie odpowiada"
            case .ready: "Połączona"
            case .noKey: "Ta opaska wymaga klucza. Dodaj go w części Połączenie"
            case .wrongKey: "Opaska odrzuciła klucz. Pobierz go jeszcze raz"
            case .loggingIn: "Loguję się do opaski"
            case .noLogin: "Opaska nie odpowiada na logowanie. Zamknij aplikację producenta i połącz ponownie"
            case .taken: "Aplikacja producenta przejęła opaskę. Zaloguję się ponownie przy następnej wibracji"
            case .noAlert: "Ta opaska nie pozwala sterować wibracją bezpośrednio. Użyj powiadomień"
            }
        }

        /// Próba połączenia jeszcze trwa.
        var isPending: Bool { [.searching, .connecting, .loggingIn].contains(self) }
    }

    private static let connectTime = 12.0
    private static let xiaomiService = CBUUID(string: "FE95")
    private static let loginTime = 8.0
    private static let answerTime = 3.0

    /// Wynik ostatniego polecenia wibracji. Nil, dopóki opaska nie odpowie.
    enum Outcome: String {
        case accepted = "Opaska przyjęła polecenie"
        case refused = "Opaska odrzuciła polecenie"
        case unsupported = "Opaska nie wykonała polecenia"
        case silent = "Opaska nie odpowiedziała"
    }

    @Published private(set) var state = State.idle { didSet { if state != oldValue { BandHub.shared.stateChanged(self) } } }
    /// Ostatnio odczytany poziom. Zostaje po rozłączeniu.
    @Published private(set) var battery: BandBattery?
    private var batteryDate = Date.distantPast
    /// Opaska wibruje, żeby ją znaleźć.
    @Published private(set) var isCalled = false
    private var calling: Task<Void, Never>?
    /// Przebieg ostatniej próby, do przesłania autorowi.
    @Published private(set) var log: [String] = []

    private(set) var peripheral: CBPeripheral?
    /// Usługi, których cechy jeszcze nie przyszły.
    private var unread: Set<CBUUID> = []
    /// Cechy opaski Huami, po ich numerach.
    private var parts: [CBUUID: CBCharacteristic] = [:]
    private var playing: Task<Void, Never>?
    private var timeout: Task<Void, Never>?
    private var session: BandSession?
    private var channels: [BandSession.Channel: CBCharacteristic] = [:]
    private var answer: Task<Void, Never>?
    private var outcome: Outcome?
    private var playingUntil = Date.distantPast
    /// Licznik potwierdzeń odbioru poleceń.
    private var confirmations = 0
    private var confirmedAt = 0.0
    private var lastActivity = Date.distantPast
    /// Kiedy opaska potwierdziła początek kolejnych serii.
    private(set) var starts: [Double] = []
    struct Play {
        let beats: [BandBeat]
        var starts: [Double]
        /// Kiedy opaska potwierdziła koniec każdego elementu.
        var ends: [Double] = []
    }

    /// Wszystko, co opaska miała zagrać, do porównania z tym, co zagrała.
    private(set) var plays: [Play] = []
    var isPlaying: Bool { playingUntil > Date() }
    /// Pomiar dopisuje do swojego logu zdarzenia z opaski.
    var listener: ((String) -> Void)?
    /// Test przycisków przejmuje zdarzenia. Bez niego sterują one aplikacją.
    var onEvent: ((BandEvent) -> Void)?
    /// Model opaski, znany po pytaniu o urządzenie.
    private(set) var model: String?
    /// Sposób, którym ostatnio wywołano wibrację.
    private var active = BandTrigger.call
    /// Polecenie czekające na zalogowanie i chwila, od której czeka.
    private var waiting: (send: () -> Void, since: Date)?
    /// Ostatnie polecenie, do powtórzenia po ponownym logowaniu.
    private var last: (() -> Void)?
    private var loginRetries = 0

    func connect() { BandHub.shared.connect() }

    /// Bluetooth jest wyłączony albo trwa szukanie. Dotyczy wszystkich opasek naraz.
    func report(_ new: State) { state = new }

    /// Czy trzeba zaczynać od nowa.
    /// Sam napis „Łączenie” nie wystarcza, bo pojawia się też, zanim telefon włączy Bluetooth.
    var needsConnection: Bool {
        guard let peripheral, [.connected, .connecting].contains(peripheral.state) else { return true }
        return state != .ready && !state.isPending
    }

    /// Łączy od nowa i czeka na wynik.
    func reconnect() async -> State {
        disconnect()
        note("--- Nowa próba połączenia")
        loginRetries = 0
        state = .searching
        // Potwierdzenie rozłączenia przychodzi z opóźnieniem i nie może trafić na nowe połączenie.
        try? await Task.sleep(for: .seconds(1))
        connect()
        // Zgoda na Bluetooth może czekać na odpowiedź, dlatego limit jest dłuższy niż szukanie i łączenie.
        for _ in 0..<120 {
            if !state.isPending { break }
            try? await Task.sleep(for: .milliseconds(250))
        }
        return state
    }

    /// Zrywa tylko nasze połączenie; aplikacja Xiaomi zachowuje swoje.
    func disconnect() {
        playing?.cancel()
        playingUntil = .distantPast
        timeout?.cancel()
        let old = peripheral
        peripheral = nil
        forget()
        waiting = nil
        isCalled = false
        calling?.cancel()
        state = .idle
        if let old { BandHub.shared.cancel(old) }
    }

    private func forget() {
        channels = [:]
        parts = [:]
        unread = []
        endSession()
    }

    /// Zwraca fałsz, gdy opaska nie jest gotowa. Gdy połączenia nie ma, sygnał poczeka na nie kilka sekund.
    @discardableResult
    func play(_ beats: [BandBeat]) -> Bool {
        // Sygnał timera jest ważniejszy niż pytanie.
        if control.endQuestion(), state == .ready { endCallNow() }
        playing?.cancel()
        note("Sygnał: \(beats.map(\.code).joined(separator: ", "))")
        return order { [weak self] in
            guard let self else { return }
            self.run(beats, self.settings)
        }
    }

    /// Gra sygnał z podanymi ustawieniami i czeka do końca. Fałsz oznacza, że się nie udało.
    func perform(_ beats: [BandBeat], _ settings: BandSettings) async -> Bool {
        guard state == .ready else { return false }
        note("Pomiar, sygnał: \(beats.map(\.code).joined(separator: ", "))")
        run(beats, settings)
        await playing?.value
        return completed && state == .ready
    }

    /// Zaczyna połączenie i oddaje chwilę potwierdzenia, liczoną od uruchomienia telefonu.
    func beginCall(_ text: String = "Sygnał") async -> Double? {
        guard state == .ready else { return nil }
        playing?.cancel()
        active = .call
        playingUntil = .distantFuture
        if isHuami { return write(BandHuami.call(text), to: BandHuami.newAlert) ? ProcessInfo.processInfo.systemUptime : nil }
        return await confirmed { $0.begin(.call, time: Self.timestamp(), text: text) } ? confirmedAt : nil
    }

    func endCall() async -> Double? {
        playingUntil = .distantPast
        lastActivity = Date()
        if isHuami { return write(BandHuami.endCall, to: BandHuami.newAlert) ? ProcessInfo.processInfo.systemUptime : nil }
        return await confirmed { $0.end(.call) } ? confirmedAt : nil
    }

    private func endCallNow() { if isHuami { write(BandHuami.endCall, to: BandHuami.newAlert) } else { session?.end(.call) } }

    /// Bzyczenie bez końca, do szukania najlepszego miejsca pomiaru.
    func beginHum() async -> Bool {
        guard isHuami else { return await beginCall() != nil }
        guard state == .ready else { return false }
        run([.buzzes(40)], settings)
        return true
    }

    func endHum() async { if isHuami { silence() } else { _ = await endCall() } }

    private func run(_ beats: [BandBeat], _ settings: BandSettings) {
        playing?.cancel()
        playingUntil = .distantFuture
        completed = false
        starts = []
        plays = plays.suffix(300) + [Play(beats: beats, starts: [])]
        playing = Task {
            // Powiadomienie budzi opaskę samo.
            if beats.first != .short, !isHuami { await wakeIfNeeded(settings.wake ?? .call) }
            for beat in beats {
                if Task.isCancelled { return }
                guard await play(beat, settings) else {
                    // Bez tego po zerwanym połączeniu opaska wyglądałaby na wiecznie zajętą.
                    if !Task.isCancelled { playingUntil = .distantPast }
                    return
                }
                lastActivity = Date()
                try? await Task.sleep(for: .milliseconds(settings.pause))
            }
            if !Task.isCancelled {
                playingUntil = .distantPast
                completed = true
                if isHuami { outcome = .accepted }
            }
        }
    }

    /// Czy ostatni sygnał wyszedł w całości.
    private var completed = false

    /// Czas biegnie od potwierdzenia, bo polecenia docierają z różnym opóźnieniem. Fałsz oznacza przerwanie.
    private func play(_ beat: BandBeat, _ settings: BandSettings) async -> Bool {
        if isHuami { return await buzz(beat, settings) }
        let trigger = beat == .short ? BandTrigger.notification : .call
        active = trigger
        guard await confirmed({ $0.begin(trigger, time: Self.timestamp()) }) else { return false }
        let began = confirmedAt
        starts.append(began)
        plays[plays.count - 1].starts.append(began)
        switch beat {
        case .short: try? await Task.sleep(for: .milliseconds(900))
        case .buzzes(let count): try? await Task.sleep(for: .milliseconds(settings.callLength(buzzes: count)))
        case .long(let length):
            // Nowe połączenie zaczyna bzyknięcie od początku, więc wznawiane od razu daje jedną długą wibrację.
            let step = BandTiming.listening
            let renewals = Int((Double(length - settings.usedTiming.buzz) / Double(step)).rounded())
            for number in 0..<max(0, renewals) {
                let left = began + Double(number * step + 60) / 1000 - ProcessInfo.processInfo.systemUptime
                try? await Task.sleep(for: .seconds(max(0, left)))
                if Task.isCancelled { return false }
                guard await confirmed({ $0.begin(.call, time: Self.timestamp()) }) else { return false }
            }
            // Koniec dopiero po ostatnim bzyknięciu, żeby go nie uciął.
            try? await Task.sleep(for: .milliseconds(settings.callLength(buzzes: 1)))
        }
        if Task.isCancelled { return false }
        guard await confirmed({ $0.end(trigger) }) else { return false }
        plays[plays.count - 1].ends.append(confirmedAt)
        // Opaska zdarza się pominąć koniec i bzyka dalej, więc dostaje go dwa razy.
        return trigger == .notification ? true : await confirmed { $0.end(.call) }
    }

    /// Opaska Huami robi wibracje dowolnej długości, więc iPhone podaje jej dokładny czas.
    private func buzz(_ beat: BandBeat, _ settings: BandSettings) async -> Bool {
        let timing = settings.usedTiming, way = settings.way ?? .pattern
        let (on, off, count) = switch beat {
        case .short: (BandHuami.tap, 200, 1)
        case .buzzes(let count): (timing.buzz, max(60, timing.period - timing.buzz), count)
        case .long(let length): (length, 200, 1)
        }
        let began = ProcessInfo.processInfo.systemUptime
        func wait(until moment: Int) async { try? await Task.sleep(for: .seconds(max(0, began + Double(moment) / 1000 - ProcessInfo.processInfo.systemUptime))) }
        if way == .pattern {
            guard write(BandHuami.pattern(on: on, off: off, count: count), to: BandHuami.alertLevel) else { return false }
            starts.append(began)
            plays[plays.count - 1].starts.append(began)
            await wait(until: (on + off) * count)
        } else {
            for number in 0..<count {
                guard write([way.level], to: BandHuami.alertLevel) else { return false }
                if number == 0 {
                    starts.append(began)
                    plays[plays.count - 1].starts.append(began)
                }
                await wait(until: (on + off) * number + on)
                // Także po przerwaniu, żeby opaska nie bzyczała dalej.
                write(BandHuami.stop, to: BandHuami.alertLevel)
                if Task.isCancelled { return false }
                await wait(until: (on + off) * (number + 1))
            }
        }
        plays[plays.count - 1].ends.append(ProcessInfo.processInfo.systemUptime)
        return !Task.isCancelled
    }

    /// Po tylu sekundach ciszy opaska może już spać; po pięciu zdarzało się to w pomiarach.
    private static let restTime = 3.0

    /// Dopiero uśpiona opaska przyjmuje budzące połączenie po cichu. Wcześniej bzyknęłaby, więc dostaje samo pytanie, które śpiącej nie budzi.
    private static let deepRest = 5.0

    private func wakeIfNeeded(_ way: BandWake) async {
        let rest = Date().timeIntervalSince(lastActivity)
        guard way != .none, rest > Self.restTime else { return }
        await wake(rest > Self.deepRest ? way : .ping)
    }

    private func wake(_ way: BandWake) async {
        switch way {
        case .none: return
        case .ping: _ = await confirmed { $0.askBattery() }
        case .call:
            _ = await confirmed { $0.begin(.call, time: Self.timestamp()) }
            _ = await confirmed { $0.end(.call) }
        }
        try? await Task.sleep(for: .milliseconds(900))
    }

    // MARK: Bateria, przywołanie i restart

    /// Zwraca świeży odczyt, a gdy opaska nie odpowie w porę, ostatni znany.
    func readBattery() async -> BandBattery? {
        guard state == .ready else { return battery }
        let before = Date()
        request(.battery)
        for _ in 0..<15 where batteryDate < before { try? await Task.sleep(for: .milliseconds(100)) }
        return battery
    }

    private func received(_ new: BandBattery) {
        var new = new
        // Zwykła cecha baterii nie podaje, czy opaska się ładuje.
        if new.isCharging == nil { new.isCharging = battery?.isCharging }
        batteryDate = Date()
        if new != battery { battery = new }
        BandHub.shared.batteryChanged(self, new)
    }

    /// Tyle sekund wibruje przywołana opaska.
    private static let callTime = 15.0

    /// Drugie użycie kończy. Fałsz, gdy opaska nie jest połączona.
    @discardableResult
    func callBand() -> Bool {
        if isCalled { stopCalling(); return true }
        guard state == .ready else { return false }
        if isHuami {
            run([.buzzes(Int(Self.callTime * 1000) / max(100, settings.usedTiming.period))], settings)
        } else {
            request(.findBand(true))
        }
        isCalled = true
        calling = Task {
            try? await Task.sleep(for: .seconds(Self.callTime))
            if !Task.isCancelled { stopCalling() }
        }
        return true
    }

    func stopCalling() {
        guard isCalled else { return }
        isCalled = false
        calling?.cancel()
        if isHuami { silence() } else { request(.findBand(false)) }
    }

    /// Znany jest tylko restart opasek Huami. Fałsz, gdy opaska go nie przyjmuje.
    func restart() -> Bool {
        guard isHuami, state == .ready else { return false }
        return write(BandHuami.restart, to: BandHuami.firmware)
    }

    func askBattery() async { _ = await confirmed { $0.askBattery() } }

    /// Wysyła polecenie i czeka, aż opaska je odbierze. Fałsz oznacza przerwanie.
    private func confirmed(_ send: (BandSession) -> Void) async -> Bool {
        guard let session else { return false }
        let before = confirmations
        send(session)
        for _ in 0..<100 where confirmations == before {
            try? await Task.sleep(for: .milliseconds(10))
            if Task.isCancelled { return false }
        }
        // Bez potwierdzenia czas liczy się od teraz, a nie od poprzedniego polecenia.
        if confirmations == before { confirmedAt = ProcessInfo.processInfo.systemUptime }
        return !Task.isCancelled
    }

    // MARK: Zdarzenia z opaski

    /// Fałsz, gdy opaska nie jest połączona.
    @discardableResult
    func request(_ request: BandRequest) -> Bool {
        if isHuami {
            guard state == .ready else { return false }
            switch request {
            case .live(let on):
                guard let steps = parts[CBUUID(string: BandHuami.steps)] else { return false }
                peripheral?.setNotifyValue(on, for: steps)
                if on { peripheral?.readValue(for: steps) }
            case .endFindPhone: write(BandHuami.endFindPhone, to: BandHuami.settings)
            case .battery:
                guard let part = parts[CBUUID(string: BandHuami.battery)] ?? parts[CBUUID(string: BandHuami.commonBattery)] else { return false }
                peripheral?.readValue(for: part)
            case .findBand: return false
            // Noszenia ta opaska na pytanie nie podaje, a muzykę iPhone obsługuje na niej sam.
            case .state, .music: break
            }
            return true
        }
        guard let session, state == .ready else { return false }
        session.ask(request)
        return true
    }

    func showMessage(_ text: String) {
        guard state == .ready else { return }
        if isHuami { write(BandHuami.message(text), to: BandHuami.newAlert) } else { session?.showMessage(text, time: Self.timestamp()) }
    }
    func hideMessage() { if state == .ready { session?.hideMessage() } }

    private func received(_ event: BandEvent) {
        if case .battery(let battery) = event { return received(battery) }
        if event == .foundBand { isCalled = false; calling?.cancel() }
        if case .live = event {} else { note("Opaska przysłała: \(event.name)") }
        switch event {
        // Dotknięcie kończy cały sygnał, także jego dalsze części.
        case .reject, .ignore: silence()
        case .findPhone: request(.endFindPhone)
        case .musicOpened: if onEvent != nil || control.usesMusic {
            let music = MusicControl.shared
            request(onEvent == nil ? .music(isPlaying: music.isPlaying, track: music.track ?? "Muzyka") : .music(isPlaying: true))
        }
        default: break
        }
        if let onEvent { onEvent(event) } else { control.handle(event) }
    }

    private static func timestamp() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd'T'HHmmss"
        return formatter.string(from: Date())
    }

    /// Czeka na odpowiedź na ostatnie polecenie.
    func result() async -> String {
        for _ in 0..<60 {
            if let outcome { return outcome.rawValue }
            if [.noKey, .wrongKey, .noLogin, .noAnswer].contains(state) { return state.text }
            try? await Task.sleep(for: .milliseconds(200))
        }
        return Outcome.silent.rawValue
    }

    /// Przerywa trwające wibracje.
    func silence() {
        playing?.cancel()
        waiting = nil
        if isHuami, state == .ready, playingUntil > Date() {
            playingUntil = .distantPast
            write(BandHuami.stop, to: BandHuami.alertLevel)
            if active == .call { write(BandHuami.endCall, to: BandHuami.newAlert) }
        } else if let session, state == .ready, playingUntil > Date() {
            playingUntil = .distantPast
            session.end(active)
            // Opaska zdarza się pominąć koniec połączenia.
            if active == .call { session.end(.call) }
        }
    }

    // MARK: Opaski z kluczem

    /// Wysyła polecenie od razu albo po ponownym zalogowaniu.
    private func order(_ send: @escaping () -> Void) -> Bool {
        outcome = nil
        last = send
        if state == .ready {
            send()
            awaitAnswer()
            return true
        }
        guard ![.noKey, .wrongKey, .noAlert, .denied, .unsupported, .bluetoothOff].contains(state) else { return false }
        waiting = (send, Date())
        if !state.isPending { connect() }
        return true
    }

    private func awaitAnswer() {
        answer?.cancel()
        // Opaska Huami nie potwierdza poleceń.
        guard !isHuami else { return }
        answer = Task {
            try? await Task.sleep(for: .seconds(Self.answerTime))
            guard !Task.isCancelled else { return }
            note("Brak potwierdzenia polecenia")
            failed(.silent)
        }
    }

    /// Najczęstszy powód to nowe logowanie aplikacji Xiaomi, dlatego raz próbujemy od nowa.
    private func failed(_ result: Outcome) {
        answer?.cancel()
        guard let last, loginRetries == 0 else {
            outcome = result
            return
        }
        loginRetries = 1
        waiting = (last, Date())
        login()
    }

    private func login() {
        endSession()
        guard let peripheral, peripheral.state == .connected, channels.count == 2 else { return lost(.noAnswer) }
        guard let key = BandKey.load(id) else {
            note("Brak klucza")
            return lost(.noKey)
        }
        let size = peripheral.maximumWriteValueLength(for: writeType(channels[.toBand]))
        note("Logowanie, pakiet do \(size) B")
        state = .loggingIn
        // Odpowiedzi poprzedniej sesji nie mogą trafić do nowej.
        let id = UUID()
        sessionID = id
        let new = BandSession(secret: key, maxWrite: min(size, 244)) { [weak self] channel, data in
            MainActor.assumeIsolated { self?.write(data, to: channel) }
        } report: { [weak self] event in
            MainActor.assumeIsolated {
                if self?.sessionID == id { self?.handle(event) }
            }
        }
        session = new
        new.start()
        after(Self.loginTime) { [weak self] in
            self?.note("Brak odpowiedzi na logowanie")
            self?.endSession()
            self?.lost(.noLogin)
        }
    }

    private func sendWaiting() {
        if let waiting, waiting.since.timeIntervalSinceNow > -10 {
            waiting.send()
            awaitAnswer()
        }
        waiting = nil
        control.linkReady()
        request(.battery)
    }

    private var sessionID: UUID?

    private func endSession() {
        answer?.cancel()
        sessionID = nil
        session = nil
    }

    private func writeType(_ characteristic: CBCharacteristic?) -> CBCharacteristicWriteType {
        characteristic?.properties.contains(.writeWithoutResponse) == true ? .withoutResponse : .withResponse
    }

    private func write(_ data: [UInt8], to channel: BandSession.Channel) {
        guard let peripheral, let characteristic = channels[channel] else { return }
        note("-> \(channel.rawValue) \(Self.outline(data))")
        peripheral.writeValue(Data(data), for: characteristic, type: writeType(characteristic))
    }

    /// Sam nagłówek i długość: treść logowania nie może trafić do raportu.
    private static func outline(_ data: [UInt8]) -> String {
        "\(data.prefix(4).map { String(format: "%02x", $0) }.joined()), \(data.count) B"
    }

    private func handle(_ event: BandSession.Event) {
        switch event {
        case .note(let text):
            note(text)
            if text.hasPrefix(BandSession.modelNote) { model = String(text.dropFirst(BandSession.modelNote.count)) }
        case .received(let event): received(event)
        case .ready:
            timeout?.cancel()
            note("Zalogowano")
            state = .ready
            if model == nil { session?.askModel() }
            sendWaiting()
        case .wrongKey:
            timeout?.cancel()
            note("Podpis opaski nie pasuje do klucza")
            endSession()
            lost(.wrongKey)
        case .takenOver:
            note("Ktoś inny loguje się do opaski")
            endSession()
            lost(.taken)
        case .accepted(let name):
            note("Przyjęte: \(name)")
            confirmations += 1
            confirmedAt = ProcessInfo.processInfo.systemUptime
            guard state == .ready else { return }
            answer?.cancel()
            loginRetries = 0
            // Odmowa wykonania przychodzi osobno, tuż po potwierdzeniu odbioru.
            answer = Task {
                try? await Task.sleep(for: .milliseconds(700))
                if !Task.isCancelled, outcome == nil { outcome = .accepted }
            }
        case .unsupported(let what):
            note("Opaska nie wykonała polecenia \(what)")
            outcome = .unsupported
        case .refused(let name):
            note("Odrzucone: \(name)")
            if state == .ready { failed(.refused) }
        }
    }

    // MARK: Opaski Huami

    @discardableResult
    private func write(_ data: [UInt8], to id: String) -> Bool {
        guard let peripheral, peripheral.state == .connected, let part = parts[CBUUID(string: id)] else {
            note("Brak cechy \(id.prefix(8))")
            return false
        }
        // Treść wiadomości i logowania nie trafia do raportu, a wibracja tak.
        note("-> \(id.prefix(8)) \(id == BandHuami.alertLevel ? data.map { String(format: "%02x", $0) }.joined() : "\(data.count) B")")
        peripheral.writeValue(Data(data), for: part, type: writeType(part))
        return true
    }

    private func startHuami() {
        for id in [BandHuami.events, BandHuami.battery, BandHuami.commonBattery] { if let part = parts[CBUUID(string: id)] { peripheral?.setNotifyValue(true, for: part) } }
        if let login = parts[CBUUID(string: BandHuami.login)], hasKey {
            state = .loggingIn
            peripheral?.setNotifyValue(true, for: login)
            after(Self.loginTime) { [weak self] in
                self?.note("Brak odpowiedzi na logowanie, próbuję bez niego")
                self?.huamiReady()
            }
        } else {
            huamiReady()
        }
    }

    private func huamiReady() {
        timeout?.cancel()
        model = name
        state = .ready
        sendWaiting()
    }

    private func receivedHuami(_ part: CBUUID, _ data: [UInt8]) {
        switch part {
        case CBUUID(string: BandHuami.login):
            guard let key = BandKey.load(id) else { return }
            switch BandHuami.login(data, encrypt: { BandCrypto.block(key, $0) }) {
            case .answer(let answer)?: write(answer, to: BandHuami.login)
            case .done?:
                note("Zalogowano")
                huamiReady()
            case .refused?:
                timeout?.cancel()
                note("Opaska odrzuciła klucz")
                lost(.wrongKey)
            case nil: break
            }
        case CBUUID(string: BandHuami.steps): if let live = BandHuami.live(data) { received(.live(live)) }
        case CBUUID(string: BandHuami.battery): if let battery = BandHuami.battery(data) { received(.battery(battery)) }
        case CBUUID(string: BandHuami.commonBattery):
            if let level = data.first, let battery = BandBattery(level: Int(level)) { received(.battery(battery)) }
        case CBUUID(string: BandHuami.events):
            note("Opaska: zdarzenie \(data.prefix(4).map { String(format: "%02x", $0) }.joined(separator: " "))")
            if let event = BandHuami.event(data) { received(event) }
        default: break
        }
    }

    // MARK: Łączenie

    private func lost(_ new: State) {
        state = new
    }

    func note(_ line: String) {
        if let listener, ["Opaska", "Treść", "Brak", "Odrzucone", "Ktoś", "Nieczytelny", "Rozłączono"].contains(where: { line.hasPrefix($0) }) { listener(line) }
        log = log.suffix(400) + ["\(Date().formatted(Self.clock)) \(line)"]
    }

    private static let clock = Date.VerbatimFormatStyle(
        format: "\(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\(minute: .twoDigits):\(second: .twoDigits).\(secondFraction: .fractional(3))",
        timeZone: .current, calendar: .current)

    private func after(_ seconds: Double, _ action: @escaping @MainActor () -> Void) {
        timeout?.cancel()
        timeout = Task {
            try? await Task.sleep(for: .seconds(seconds))
            if !Task.isCancelled { action() }
        }
    }

    /// Hub znalazł opaskę w iPhonie.
    func open(_ found: CBPeripheral, _ central: CBCentralManager) {
        if found.state == .connected, found == peripheral, channels.count == 2 { return login() }
        note("Łączę z: \(found.name ?? name)")
        peripheral = found
        forget()
        found.delegate = self
        lost(.connecting)
        central.connect(found)
        // Samo łączenie trwa dalej, więc opaska może się jeszcze odezwać.
        after(Self.connectTime) { [weak self] in
            self?.note("Brak odpowiedzi")
            self?.lost(.noAnswer)
        }
    }

    func connected(_ peripheral: CBPeripheral) {
        if let new = peripheral.name, new != name {
            name = new
            BandHub.shared.save()
        }
        note("Połączono")
        // Wszystkie usługi, żeby raport pokazał, co opaska udostępnia.
        peripheral.discoverServices(nil)
    }

    func failed(_ error: Error?) {
        timeout?.cancel()
        note("Błąd łączenia: \(error?.localizedDescription ?? "nieznany")")
        lost(.noAnswer)
    }

    func disconnected(_ error: Error?) {
        timeout?.cancel()
        note("Rozłączono: \(error?.localizedDescription ?? "bez błędu")")
        isCalled = false
        calling?.cancel()
        forget()
        lost(.noAnswer)
    }

    /// Po poznaniu wszystkich cech wiadomo, jakim językiem mówi opaska.
    private func recognize() {
        timeout?.cancel()
        let new: BandFamily
        if channels.count == 2 { new = .xiaomi } else if parts[CBUUID(string: BandHuami.alertLevel)] != nil { new = .huami } else { return lost(.noAlert) }
        channels = new == .xiaomi ? channels : [:]
        let isFirst = BandSettings.own(id) == nil
        family = new
        BandHub.shared.save()
        if isFirst {
            // Dotychczasowe ustawienia i klucz należały do opaski Xiaomi.
            if new == .xiaomi { BandKey.adoptFirst(for: id) }
            settings = new == .huami ? .huami : .current
        }
        note("Rodzina: \(new.name)")
        guard new == .xiaomi else { return startHuami() }
        for characteristic in channels.values { peripheral?.setNotifyValue(true, for: characteristic) }
        after(Self.connectTime) { [weak self] in
            self?.note("Opaska nie włączyła odpowiedzi")
            self?.lost(.noLogin)
        }
    }
}

// Kolejka główna jest podana przy tworzeniu CBCentralManager, więc wywołania przychodzą na głównym wątku.
extension BandLink: CBPeripheralDelegate {
    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        MainActor.assumeIsolated {
            guard peripheral == self.peripheral else { return }
            let services = peripheral.services ?? []
            note("Usługi: \(services.map(\.uuid.uuidString).joined(separator: ", "))")
            guard !services.isEmpty else {
                timeout?.cancel()
                return lost(.noAlert)
            }
            unread = Set(services.map(\.uuid))
            // Cechy wszystkich usług trafiają do raportu.
            for service in services { peripheral.discoverCharacteristics(nil, for: service) }
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        MainActor.assumeIsolated {
            guard peripheral == self.peripheral, unread.remove(service.uuid) != nil else { return }
            let found = service.characteristics ?? []
            note("Usługa \(service.uuid.uuidString): \(found.map { "\($0.uuid.uuidString) (\($0.properties.rawValue))" }.joined(separator: ", "))")
            if let error { note("Błąd: \(error.localizedDescription)") }
            // Ta sama cecha jest też w usłudze utraty połączenia, gdzie nie wywołuje wibracji.
            for characteristic in found where characteristic.uuid != CBUUID(string: BandHuami.alertLevel) || service.uuid == CBUUID(string: BandHuami.alertService) {
                parts[characteristic.uuid] = characteristic
            }
            if service.uuid == Self.xiaomiService {
                for channel in [BandSession.Channel.fromBand, .toBand] {
                    channels[channel] = found.first { $0.uuid == CBUUID(string: channel.rawValue) }
                }
            }
            if unread.isEmpty { recognize() }
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        MainActor.assumeIsolated {
            guard peripheral == self.peripheral else { return }
            note("Odpowiedzi z \(characteristic.uuid.uuidString): \(error?.localizedDescription ?? (characteristic.isNotifying ? "włączone" : "wyłączone"))")
            if isHuami {
                if characteristic.uuid == CBUUID(string: BandHuami.login), characteristic.isNotifying, state == .loggingIn { write(BandHuami.askNumber, to: BandHuami.login) }
                return
            }
            guard session == nil, channels.count == 2, channels.values.allSatisfy(\.isNotifying) else { return }
            timeout?.cancel()
            login()
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        MainActor.assumeIsolated {
            guard peripheral == self.peripheral, let value = characteristic.value else { return }
            if isHuami { return receivedHuami(characteristic.uuid, Array(value)) }
            guard let channel = channels.first(where: { $0.value.uuid == characteristic.uuid })?.key else { return }
            note("<- \(channel.rawValue) \(Self.outline(Array(value)))")
            session?.receive(channel, Array(value))
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        let result = error?.localizedDescription ?? "przyjęte"
        MainActor.assumeIsolated { note("Zapis \(characteristic.uuid.uuidString): \(result)") }
    }
}

#if DEBUG
extension BandLink {
    /// Stan na niby, do zrzutów ekranu.
    func showSample() {
        battery = BandBattery(level: 72)
        state = .ready
    }
}
#endif

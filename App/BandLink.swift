import CoreBluetooth

/// Bezpośrednie połączenie z opaską Xiaomi z usługą FE95, np. Redmi Band Pro. Korzysta z tego, że opaska jest już
/// połączona z iPhone'em przez aplikację Xiaomi, więc sama jej nie paruje. Logowanie kluczem obsługuje `BandSession`.
@MainActor
final class BandLink: NSObject, ObservableObject {
    static let shared = BandLink()

    enum State: Equatable {
        case idle, bluetoothOff, denied, unsupported, searching, notFound, connecting, noAnswer, ready, noAlert
        case noKey, wrongKey, loggingIn, noLogin, taken

        var text: String {
            switch self {
            case .idle: "Niepołączona"
            case .bluetoothOff: "Bluetooth jest wyłączony"
            case .denied: "Brak zgody na Bluetooth. Włącz ją w Ustawieniach iPhone'a"
            case .unsupported: "Ten telefon nie obsługuje Bluetooth"
            case .notFound: "Nie znaleziono opaski. Sprawdź, czy jest połączona w aplikacji Xiaomi"
            case .searching: "Szukam opaski"
            case .connecting: "Łączenie"
            case .noAnswer: "Znaleziono opaskę, ale nie odpowiada"
            case .ready: "Połączona"
            case .noKey: "Ta opaska wymaga klucza. Dodaj go na ekranie Sterowanie przez Bluetooth"
            case .wrongKey: "Opaska odrzuciła klucz. Pobierz go jeszcze raz"
            case .loggingIn: "Loguję się do opaski"
            case .noLogin: "Opaska nie odpowiada na logowanie. Zamknij aplikację Xiaomi i połącz ponownie"
            case .taken: "Aplikacja Xiaomi przejęła opaskę. Zaloguję się ponownie przy następnej wibracji"
            case .noAlert: "Opaska nie udostępnia sterowania wibracją"
            }
        }

        /// Próba połączenia jeszcze trwa.
        var isPending: Bool { [.searching, .connecting, .loggingIn].contains(self) }
    }

    /// iOS oddaje połączone urządzenia tylko po usługach, więc pytamy o wszystkie, które opaska może mieć.
    private static let bandServices = ["FEE0", "FEE1", "FE95", "FDAB"].map { CBUUID(string: $0) }
    private static let commonServices = ["1802", "1811", "180D", "180A", "180F", "1812", "1800", "1801", "1805"].map { CBUUID(string: $0) }
    private static let searchTime = 12.0
    private static let connectTime = 12.0
    private static let xiaomiService = CBUUID(string: "FE95")
    private static let loginTime = 8.0
    private static let answerTime = 3.0
    private static let key = "bandID"

    /// Wynik ostatniego polecenia wibracji. Nil, dopóki opaska nie odpowie.
    enum Outcome: String {
        case accepted = "Opaska przyjęła polecenie"
        case refused = "Opaska odrzuciła polecenie"
        case unsupported = "Opaska nie wykonała polecenia"
        case silent = "Opaska nie odpowiedziała"
    }

    @Published private(set) var state = State.idle
    /// Przebieg ostatniej próby, do przesłania autorowi.
    @Published private(set) var log: [String] = []

    private var central: CBCentralManager?
    private var peripheral: CBPeripheral?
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
    private var waiting: (send: (BandSession) -> Void, since: Date)?
    /// Ostatnie polecenie, do powtórzenia po ponownym logowaniu.
    private var last: ((BandSession) -> Void)?
    private var loginRetries = 0

    func connect() {
        guard let central else {
            state = .connecting
            central = CBCentralManager(delegate: self, queue: .main)
            return
        }
        updated(central)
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
        if central?.state == .poweredOn { central?.stopScan() }
        let old = peripheral
        peripheral = nil
        channels = [:]
        endSession()
        waiting = nil
        state = .idle
        if let old { central?.cancelPeripheralConnection(old) }
    }

    /// Zwraca fałsz, gdy opaska nie jest gotowa. Gdy połączenia nie ma, sygnał poczeka na nie kilka sekund.
    @discardableResult
    func play(_ beats: [BandBeat]) -> Bool {
        // Sygnał timera jest ważniejszy niż pytanie.
        if BandControl.shared.endQuestion(), state == .ready { session?.end(.call) }
        playing?.cancel()
        note("Sygnał: \(beats.map(\.code).joined(separator: ", "))")
        return order { [weak self] _ in self?.run(beats, .current) }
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
        return await confirmed { $0.begin(.call, time: Self.timestamp(), text: text) } ? confirmedAt : nil
    }

    func endCall() async -> Double? {
        playingUntil = .distantPast
        lastActivity = Date()
        return await confirmed { $0.end(.call) } ? confirmedAt : nil
    }

    private func run(_ beats: [BandBeat], _ settings: BandSettings) {
        playing?.cancel()
        playingUntil = .distantFuture
        completed = false
        starts = []
        plays = plays.suffix(300) + [Play(beats: beats, starts: [])]
        playing = Task {
            // Powiadomienie budzi opaskę samo.
            if beats.first != .short { await wakeIfNeeded(settings.wake ?? .call) }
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
            }
        }
    }

    /// Czy ostatni sygnał wyszedł w całości.
    private var completed = false

    /// Czas biegnie od potwierdzenia, bo polecenia docierają z różnym opóźnieniem. Fałsz oznacza przerwanie.
    private func play(_ beat: BandBeat, _ settings: BandSettings) async -> Bool {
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
        guard let session, state == .ready else { return false }
        session.ask(request)
        return true
    }

    func showMessage(_ text: String) { if state == .ready { session?.showMessage(text, time: Self.timestamp()) } }
    func hideMessage() { if state == .ready { session?.hideMessage() } }

    private func received(_ event: BandEvent) {
        if case .live = event {} else { note("Opaska przysłała: \(event.name)") }
        switch event {
        // Dotknięcie kończy cały sygnał, także jego dalsze części.
        case .reject, .ignore: silence()
        case .findPhone: request(.endFindPhone)
        case .musicOpened: if onEvent != nil || BandControl.shared.usesMusic {
            let music = MusicControl.shared
            request(onEvent == nil ? .music(isPlaying: music.isPlaying, track: music.track ?? "Muzyka") : .music(isPlaying: true))
        }
        default: break
        }
        if let onEvent { onEvent(event) } else { BandControl.shared.handle(event) }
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
        if let session, state == .ready, playingUntil > Date() {
            playingUntil = .distantPast
            session.end(active)
            // Opaska zdarza się pominąć koniec połączenia.
            if active == .call { session.end(.call) }
        }
    }

    // MARK: Opaski z kluczem

    /// Wysyła polecenie od razu albo po ponownym zalogowaniu.
    private func order(_ send: @escaping (BandSession) -> Void) -> Bool {
        outcome = nil
        last = send
        if state == .ready, let session {
            send(session)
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
        guard let key = BandKey.load() else {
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
            if let waiting, let session, waiting.since.timeIntervalSinceNow > -10 {
                waiting.send(session)
                awaitAnswer()
            }
            waiting = nil
            BandControl.shared.linkReady()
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

    // MARK: Łączenie

    private func updated(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn: find(central)
        case .poweredOff: lost(.bluetoothOff)
        case .unauthorized: lost(.denied)
        case .unsupported: lost(.unsupported)
        default: lost(.connecting)
        }
    }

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

    private static func isBand(_ name: String?) -> Bool {
        guard let name = name?.lowercased() else { return false }
        return ["band", "xiaomi", "amazfit"].contains { name.contains($0) } || name.hasPrefix("mi ")
    }

    private func after(_ seconds: Double, _ action: @escaping @MainActor () -> Void) {
        timeout?.cancel()
        timeout = Task {
            try? await Task.sleep(for: .seconds(seconds))
            if !Task.isCancelled { action() }
        }
    }

    private func find(_ central: CBCentralManager) {
        if peripheral?.state == .connected, state == .ready || state == .loggingIn { return }
        if peripheral?.state == .connected, channels.count == 2 { return login() }
        // Połączona opaska zwykle się nie rozgłasza, więc najpierw pytamy iOS o połączone urządzenia.
        let own = central.retrieveConnectedPeripherals(withServices: Self.bandServices)
        let common = central.retrieveConnectedPeripherals(withServices: Self.commonServices)
        note("Połączone z usługami opaski: \(own.map { $0.name ?? "bez nazwy" })")
        note("Połączone z innymi usługami: \(common.map { $0.name ?? "bez nazwy" })")
        let saved = UserDefaults.standard.string(forKey: Self.key).flatMap { UUID(uuidString: $0) }
        if let found = (own + common).first(where: { Self.isBand($0.name) }) ?? own.first
            ?? saved.flatMap({ central.retrievePeripherals(withIdentifiers: [$0]).first }) {
            return open(found, central)
        }
        lost(.searching)
        central.scanForPeripherals(withServices: nil)
        after(Self.searchTime) { [weak self] in
            central.stopScan()
            self?.note("Skanowanie: brak opaski")
            self?.lost(.notFound)
        }
    }

    private func open(_ found: CBPeripheral, _ central: CBCentralManager) {
        note("Łączę z: \(found.name ?? "bez nazwy")")
        peripheral = found
        channels = [:]
        endSession()
        found.delegate = self
        lost(.connecting)
        central.connect(found)
        // Samo łączenie trwa dalej, więc opaska może się jeszcze odezwać.
        after(Self.connectTime) { [weak self] in
            self?.note("Brak odpowiedzi")
            self?.lost(.noAnswer)
        }
    }
}

// Kolejka główna jest podana przy tworzeniu CBCentralManager, więc wywołania przychodzą na głównym wątku.
extension BandLink: CBCentralManagerDelegate, CBPeripheralDelegate {
    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        MainActor.assumeIsolated { updated(central) }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                                    advertisementData: [String: Any], rssi RSSI: NSNumber) {
        let name = advertisementData[CBAdvertisementDataLocalNameKey] as? String ?? peripheral.name
        MainActor.assumeIsolated {
            guard state == .searching, Self.isBand(name) else { return }
            central.stopScan()
            note("Skanowanie znalazło: \(name ?? "")")
            open(peripheral, central)
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        MainActor.assumeIsolated {
            guard peripheral == self.peripheral else { return }
            UserDefaults.standard.set(peripheral.identifier.uuidString, forKey: Self.key)
            note("Połączono")
            // Wszystkie usługi, żeby raport pokazał, co opaska udostępnia.
            peripheral.discoverServices(nil)
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        MainActor.assumeIsolated {
            guard peripheral == self.peripheral else { return }
            timeout?.cancel()
            note("Błąd łączenia: \(error?.localizedDescription ?? "nieznany")")
            lost(.noAnswer)
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        MainActor.assumeIsolated {
            guard peripheral == self.peripheral else { return }
            timeout?.cancel()
            note("Rozłączono: \(error?.localizedDescription ?? "bez błędu")")
            channels = [:]
            endSession()
            lost(.noAnswer)
            // Czeka bez limitu czasu, aż opaska wróci w zasięg.
            central.connect(peripheral)
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        MainActor.assumeIsolated {
            guard peripheral == self.peripheral else { return }
            note("Usługi: \((peripheral.services ?? []).map(\.uuid.uuidString).joined(separator: ", "))")
            let services = peripheral.services ?? []
            guard services.contains(where: { $0.uuid == Self.xiaomiService }) else {
                timeout?.cancel()
                return lost(.noAlert)
            }
            // Cechy wszystkich usług trafiają do raportu.
            for service in services { peripheral.discoverCharacteristics(nil, for: service) }
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        MainActor.assumeIsolated {
            guard peripheral == self.peripheral else { return }
            let found = service.characteristics ?? []
            note("Usługa \(service.uuid.uuidString): \(found.map { "\($0.uuid.uuidString) (\($0.properties.rawValue))" }.joined(separator: ", "))")
            if let error { note("Błąd: \(error.localizedDescription)") }
            guard service.uuid == Self.xiaomiService else { return }
            timeout?.cancel()
            for channel in [BandSession.Channel.fromBand, .toBand] {
                channels[channel] = found.first { $0.uuid == CBUUID(string: channel.rawValue) }
            }
            guard channels.count == 2 else {
                channels = [:]
                return lost(.noAlert)
            }
            for characteristic in channels.values { peripheral.setNotifyValue(true, for: characteristic) }
            after(Self.connectTime) { [weak self] in
                self?.note("Opaska nie włączyła odpowiedzi")
                self?.lost(.noLogin)
            }
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        MainActor.assumeIsolated {
            guard peripheral == self.peripheral else { return }
            note("Odpowiedzi z \(characteristic.uuid.uuidString): \(error?.localizedDescription ?? (characteristic.isNotifying ? "włączone" : "wyłączone"))")
            guard session == nil, channels.count == 2, channels.values.allSatisfy(\.isNotifying) else { return }
            timeout?.cancel()
            login()
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        MainActor.assumeIsolated {
            guard peripheral == self.peripheral, let value = characteristic.value,
                  let channel = channels.first(where: { $0.value.uuid == characteristic.uuid })?.key else { return }
            note("<- \(channel.rawValue) \(Self.outline(Array(value)))")
            session?.receive(channel, Array(value))
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        let result = error?.localizedDescription ?? "przyjęte"
        MainActor.assumeIsolated { note("Zapis \(characteristic.uuid.uuidString): \(result)") }
    }
}

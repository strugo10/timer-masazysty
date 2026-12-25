import CoreBluetooth

/// Bezpośrednie połączenie z opaską Mi Band. Korzysta z tego, że opaska jest już połączona
/// z iPhone'em przez aplikację Xiaomi, więc sama jej nie paruje. Starsze opaski (Mi Band 2-4) mają prostą
/// usługę wibracji 1802, a nowsze (np. Redmi Band Pro) wymagają zalogowania kluczem, które obsługuje `BandSession`.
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
            case .noKey: "Ta opaska wymaga klucza. Wklej go poniżej"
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
    private static let alertService = CBUUID(string: "1802")
    private static let alertLevel = CBUUID(string: "2A06")
    private static let xiaomiService = CBUUID(string: "FE95")
    private static let loginTime = 8.0
    private static let answerTime = 3.0
    private static let key = "bandID"

    /// Wynik ostatniego polecenia wibracji. Nil, dopóki opaska nie odpowie.
    enum Outcome: String {
        case accepted = "Opaska przyjęła polecenie"
        case refused = "Opaska odrzuciła polecenie"
        case unsupported = "Opaska nie obsługuje tego sposobu. Użyj przycisku Wykryj sposób wibracji"
        case silent = "Opaska nie odpowiedziała"
    }

    @Published private(set) var state = State.idle
    /// Przebieg ostatniej próby, do przesłania autorowi.
    @Published private(set) var log: [String] = []

    private var central: CBCentralManager?
    private var peripheral: CBPeripheral?
    private var alert: CBCharacteristic?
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
    /// Pomiar dopisuje do swojego logu zdarzenia z opaski.
    var listener: ((String) -> Void)?
    /// Opaska odmówiła odtworzenia własnego wzoru.
    private(set) var patternRefused = false
    /// Model opaski, znany po pytaniu o urządzenie.
    private(set) var model: String?
    /// Sposób, którym ostatnio wywołano wibrację.
    private var active = BandMethod.pattern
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
        timeout?.cancel()
        if central?.state == .poweredOn { central?.stopScan() }
        let old = peripheral
        peripheral = nil
        alert = nil
        channels = [:]
        endSession()
        waiting = nil
        state = .idle
        if let old { central?.cancelPeripheralConnection(old) }
    }

    /// Zwraca fałsz, gdy opaska nie jest gotowa. Czy naprawdę zawibrowała, aplikacja nie wie.
    @discardableResult
    func play(_ vibrations: [BandVibration], series: [Int]) -> Bool {
        if alert == nil, BandSettings.current.method == .call { return play(series: series) }
        if alert == nil {
            // Opaska z kluczem; gdy połączenia nie ma, polecenie poczeka na nie kilka sekund.
            return play(BandPlan.segments(vibrations), BandSettings.current.method ?? .pattern)
        }
        guard state == .ready, let peripheral, let alert else { return false }
        playing?.cancel()
        let type: CBCharacteristicWriteType = alert.properties.contains(.writeWithoutResponse) ? .withoutResponse : .withResponse
        playing = Task {
            for vibration in vibrations {
                peripheral.writeValue(Data(vibration.bytes), for: alert, type: type)
                try? await Task.sleep(for: .milliseconds(vibration.duration))
                if Task.isCancelled { return }
            }
        }
        return true
    }

    /// Serie bzyknięć: opaska powtarza je, dopóki trwa połączenie. Pojedyncze pewniej wychodzi jako powiadomienie.
    func play(series: [Int]) -> Bool {
        playing?.cancel()
        note("Serie bzyknięć: \(series.map(String.init).joined(separator: ", "))")
        return order { [weak self] _ in self?.run(series: series) }
    }

    /// Gra serie z podanymi ustawieniami i czeka do końca. Fałsz oznacza, że się nie udało.
    func perform(_ series: [Int], _ settings: BandSettings) async -> Bool {
        guard state == .ready else { return false }
        note("Pomiar, serie: \(series.map(String.init).joined(separator: ", "))")
        run(series: series, settings)
        await playing?.value
        return playingUntil == .distantPast && state == .ready
    }

    /// Zaczyna połączenie i oddaje chwilę potwierdzenia, liczoną od uruchomienia telefonu.
    func beginCall() async -> Double? {
        guard state == .ready else { return nil }
        playing?.cancel()
        active = .call
        playingUntil = .distantFuture
        return await confirmed { $0.begin(.call, time: Self.timestamp()) } ? confirmedAt : nil
    }

    func endCall() async -> Double? {
        playingUntil = .distantPast
        lastActivity = Date()
        return await confirmed { $0.end(.call) } ? confirmedAt : nil
    }

    private func run(series: [Int], _ settings: BandSettings = .current) {
        playing?.cancel()
        playingUntil = .distantFuture
        starts = []
        playing = Task {
            await wakeIfNeeded(settings.wake ?? .call)
            if Task.isCancelled { return }
            for buzzes in series {
                guard buzzes > 0 else {
                    try? await Task.sleep(for: .seconds(1))
                    if Task.isCancelled { return }
                    continue
                }
                let single = buzzes == 1 && settings.singleByCall == false
                let method = single ? BandMethod.notification : .call
                active = method
                let length = single ? 1000 : settings.callLength(buzzes: buzzes)
                // Czas biegnie od potwierdzenia, bo polecenia docierają z różnym opóźnieniem.
                guard await confirmed({ $0.begin(method, time: Self.timestamp()) }) else { return }
                starts.append(confirmedAt)
                try? await Task.sleep(for: .milliseconds(length))
                if Task.isCancelled { return }
                guard await confirmed({ $0.end(method) }) else { return }
                // Opaska zdarza się pominąć koniec i bzyka dalej, więc dostaje go dwa razy.
                if method == .call { guard await confirmed({ $0.end(method) }) else { return } }
                lastActivity = Date()
                try? await Task.sleep(for: .milliseconds(settings.seriesPause))
                if Task.isCancelled { return }
            }
            playingUntil = .distantPast
        }
    }

    /// Po tylu sekundach ciszy opaska może już spać; po pięciu zdarzało się to w pomiarach.
    private static let restTime = 3.0

    private func wakeIfNeeded(_ way: BandWake) async {
        if Date().timeIntervalSince(lastActivity) > Self.restTime { await wake(way) }
    }

    /// Połączenie urwane po podanym czasie od potwierdzenia. Oddaje chwilę potwierdzenia.
    func shortCall(_ length: Int) async -> Double? {
        await wakeIfNeeded(.call)
        guard let began = await beginCall() else { return nil }
        try? await Task.sleep(for: .milliseconds(length))
        _ = await endCall()
        return await endCall() == nil ? nil : began
    }

    /// Połączenie zaczynane od nowa co `every` milisekund: może opaska połączy bzyknięcia w jedno dłuższe.
    func renewedCall(times: Int, every: Int) async -> Double? {
        await wakeIfNeeded(.call)
        guard let began = await beginCall() else { return nil }
        for number in 1..<times {
            let left = began + Double(number * every) / 1000 - ProcessInfo.processInfo.systemUptime
            try? await Task.sleep(for: .seconds(max(0, left)))
            guard await beginCall() != nil else { return nil }
        }
        try? await Task.sleep(for: .milliseconds(max(50, every - 250)))
        _ = await endCall()
        return await endCall() == nil ? nil : began
    }

    func notification() async -> Double? {
        await wakeIfNeeded(.call)
        guard state == .ready, await confirmed({ $0.begin(.notification, time: Self.timestamp()) }) else { return nil }
        let began = confirmedAt
        try? await Task.sleep(for: .seconds(1))
        _ = await confirmed { $0.end(.notification) }
        lastActivity = Date()
        return began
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
        return !Task.isCancelled
    }

    /// Próba wybranym sposobem, bez zmiany ustawień.
    func test(_ segments: [BandSegment], _ method: BandMethod) {
        _ = play(segments, method)
    }

    func askDevice() {
        if state == .ready { session?.ask() }
    }

    private func play(_ segments: [BandSegment], _ method: BandMethod) -> Bool {
        playing?.cancel()
        note("\(method.name): \(segments.map { "\($0.vibrate ? "+" : "-")\($0.ms)" }.joined(separator: " "))")
        return order { [weak self] session in
            guard let self else { return }
            self.active = method
            if method == .pattern {
                self.playingUntil = Date().addingTimeInterval(Double(segments.map(\.ms).reduce(0, +)) / 1000)
                session.vibrate(segments)
            } else {
                self.run(segments, method)
            }
        }
    }

    /// Włącza i wyłącza wibrację w odpowiednich chwilach. Opaska nie nadąża za bardzo krótkimi odcinkami.
    private func run(_ segments: [BandSegment], _ method: BandMethod) {
        playing?.cancel()
        playingUntil = .distantFuture
        playing = Task {
            for segment in segments {
                if segment.vibrate { session?.begin(method, time: Self.timestamp()) }
                let shortest = method == .notification ? 1500 : Self.shortest
                try? await Task.sleep(for: .milliseconds(max(shortest, segment.ms)))
                if Task.isCancelled { return }
                if segment.vibrate { session?.end(method) }
            }
            playingUntil = .distantPast
        }
    }

    private static let shortest = 400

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
        }
        guard state == .ready, let peripheral, let alert else { return }
        let type: CBCharacteristicWriteType = alert.properties.contains(.writeWithoutResponse) ? .withoutResponse : .withResponse
        peripheral.writeValue(Data([0]), for: alert, type: type)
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
            if what.hasPrefix("2/59") { patternRefused = true }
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
        alert = nil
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
            guard services.contains(where: { $0.uuid == Self.alertService || $0.uuid == Self.xiaomiService }) else {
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
            if service.uuid == Self.alertService, let level = found.first(where: { $0.uuid == Self.alertLevel }) {
                timeout?.cancel()
                alert = level
                state = .ready
            }
            let simple = peripheral.services?.contains { $0.uuid == Self.alertService } == true
            guard service.uuid == Self.xiaomiService, !simple else { return }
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

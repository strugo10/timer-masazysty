import CoreBluetooth

/// Bezpośrednie połączenie z opaską Mi Band. Korzysta z tego, że opaska jest już połączona
/// z iPhone'em przez aplikację Xiaomi, więc sama nie paruje ani nie loguje się do niej.
@MainActor
final class BandLink: NSObject, ObservableObject {
    static let shared = BandLink()

    enum State: Equatable {
        case idle, bluetoothOff, denied, unsupported, searching, notFound, connecting, noAnswer, ready, noAlert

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
            case .noAlert: "Opaska nie udostępnia sterowania wibracją"
            }
        }

        /// Próba połączenia jeszcze trwa.
        var isPending: Bool { self == .searching || self == .connecting }
    }

    /// iOS oddaje połączone urządzenia tylko po usługach, więc pytamy o wszystkie, które opaska może mieć.
    private static let bandServices = ["FEE0", "FEE1", "FE95", "FDAB"].map { CBUUID(string: $0) }
    private static let commonServices = ["1802", "1811", "180D", "180A", "180F", "1812", "1800", "1801", "1805"].map { CBUUID(string: $0) }
    private static let searchTime = 12.0
    private static let connectTime = 12.0
    private static let alertService = CBUUID(string: "1802")
    private static let alertLevel = CBUUID(string: "2A06")
    private static let key = "bandID"

    @Published private(set) var state = State.idle
    /// Przebieg ostatniej próby, do przesłania autorowi.
    @Published private(set) var log: [String] = []

    private var central: CBCentralManager?
    private var peripheral: CBPeripheral?
    private var alert: CBCharacteristic?
    private var playing: Task<Void, Never>?
    private var timeout: Task<Void, Never>?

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
        log = []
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
        state = .idle
        if let old { central?.cancelPeripheralConnection(old) }
    }

    /// Zwraca fałsz, gdy opaska nie jest gotowa. Czy naprawdę zawibrowała, aplikacja nie wie.
    @discardableResult
    func play(_ vibrations: [BandVibration]) -> Bool {
        guard state == .ready, let peripheral, let alert else {
            if !state.isPending { connect() }
            return false
        }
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

    /// Przerywa trwające wibracje.
    func silence() {
        playing?.cancel()
        guard state == .ready, let peripheral, let alert else { return }
        let type: CBCharacteristicWriteType = alert.properties.contains(.writeWithoutResponse) ? .withoutResponse : .withResponse
        peripheral.writeValue(Data([0]), for: alert, type: type)
    }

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

    private func note(_ line: String) {
        log = log.suffix(80) + [line]
    }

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
        if state == .ready, peripheral?.state == .connected { return }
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
            lost(.noAnswer)
            // Czeka bez limitu czasu, aż opaska wróci w zasięg.
            central.connect(peripheral)
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        MainActor.assumeIsolated {
            guard peripheral == self.peripheral else { return }
            note("Usługi: \((peripheral.services ?? []).map(\.uuid.uuidString).joined(separator: ", "))")
            guard let service = peripheral.services?.first(where: { $0.uuid == Self.alertService }) else {
                timeout?.cancel()
                return lost(.noAlert)
            }
            peripheral.discoverCharacteristics([Self.alertLevel], for: service)
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        MainActor.assumeIsolated {
            guard peripheral == self.peripheral else { return }
            timeout?.cancel()
            guard let found = service.characteristics?.first(where: { $0.uuid == Self.alertLevel }) else { return lost(.noAlert) }
            note("Wibracja dostępna, właściwości \(found.properties.rawValue)")
            alert = found
            state = .ready
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        let result = error?.localizedDescription ?? "przyjęte"
        MainActor.assumeIsolated { note("Polecenie wibracji: \(result)") }
    }
}

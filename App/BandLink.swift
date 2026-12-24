import CoreBluetooth

/// Bezpośrednie połączenie z opaską Mi Band. Korzysta z tego, że opaska jest już połączona
/// z iPhone'em przez aplikację Xiaomi, więc sama nie paruje ani nie loguje się do niej.
@MainActor
final class BandLink: NSObject, ObservableObject {
    static let shared = BandLink()

    enum State: Equatable {
        case idle, bluetoothOff, denied, unsupported, notFound, connecting, ready, noAlert

        var text: String {
            switch self {
            case .idle: "Niepołączona"
            case .bluetoothOff: "Bluetooth jest wyłączony"
            case .denied: "Brak zgody na Bluetooth. Włącz ją w Ustawieniach iPhone'a"
            case .unsupported: "Ten telefon nie obsługuje Bluetooth"
            case .notFound: "Nie znaleziono opaski. Sprawdź, czy jest połączona w aplikacji Xiaomi"
            case .connecting: "Łączenie"
            case .ready: "Połączona"
            case .noAlert: "Opaska nie udostępnia sterowania wibracją"
            }
        }
    }

    private static let bandService = CBUUID(string: "FEE0")
    private static let alertService = CBUUID(string: "1802")
    private static let alertLevel = CBUUID(string: "2A06")
    private static let key = "bandID"

    @Published private(set) var state = State.idle

    private var central: CBCentralManager?
    private var peripheral: CBPeripheral?
    private var alert: CBCharacteristic?
    private var playing: Task<Void, Never>?

    func connect() {
        guard let central else {
            state = .connecting
            central = CBCentralManager(delegate: self, queue: .main)
            return
        }
        updated(central)
    }

    /// Zrywa tylko nasze połączenie; aplikacja Xiaomi zachowuje swoje.
    func disconnect() {
        playing?.cancel()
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
            connect()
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

    private func find(_ central: CBCentralManager) {
        if state == .ready, peripheral?.state == .connected { return }
        // Połączona opaska nie rozgłasza się, więc zamiast skanować pytamy iOS o połączone urządzenia.
        let connected = central.retrieveConnectedPeripherals(withServices: [Self.bandService])
        let saved = UserDefaults.standard.string(forKey: Self.key).flatMap { UUID(uuidString: $0) }
        let found = connected.first { $0.name?.localizedCaseInsensitiveContains("band") == true } ?? connected.first
            ?? saved.flatMap { central.retrievePeripherals(withIdentifiers: [$0]).first }
        guard let found else { return lost(.notFound) }
        peripheral = found
        found.delegate = self
        lost(.connecting)
        central.connect(found)
    }
}

// Kolejka główna jest podana przy tworzeniu CBCentralManager, więc wywołania przychodzą na głównym wątku.
extension BandLink: CBCentralManagerDelegate, CBPeripheralDelegate {
    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        MainActor.assumeIsolated { updated(central) }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        MainActor.assumeIsolated {
            guard peripheral == self.peripheral else { return }
            UserDefaults.standard.set(peripheral.identifier.uuidString, forKey: Self.key)
            peripheral.discoverServices([Self.alertService])
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        MainActor.assumeIsolated {
            if peripheral == self.peripheral { lost(.notFound) }
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        MainActor.assumeIsolated {
            guard peripheral == self.peripheral else { return }
            lost(.connecting)
            // Czeka bez limitu czasu, aż opaska wróci w zasięg.
            central.connect(peripheral)
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        MainActor.assumeIsolated {
            guard peripheral == self.peripheral else { return }
            guard let service = peripheral.services?.first(where: { $0.uuid == Self.alertService }) else { return lost(.noAlert) }
            peripheral.discoverCharacteristics([Self.alertLevel], for: service)
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        MainActor.assumeIsolated {
            guard peripheral == self.peripheral else { return }
            guard let found = service.characteristics?.first(where: { $0.uuid == Self.alertLevel }) else { return lost(.noAlert) }
            alert = found
            state = .ready
        }
    }
}

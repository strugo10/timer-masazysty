import CoreBluetooth
import SwiftUI

/// Wszystkie opaski znane aplikacji. Każda ma własne połączenie, ustawienia, klucz, przyciski i testy, a działać może kilka naraz.
@MainActor
final class BandHub: NSObject, ObservableObject {
    static let shared = BandHub()

    private struct Record: Codable {
        let id: String
        var name: String
        var family: BandFamily?
        var isOn: Bool
    }

    /// Opaski w kolejności dodania.
    @Published fileprivate(set) var links: [BandLink] = []
    /// Wyłączone przez użytkownika.
    @Published private(set) var off: Set<String> = []
    /// Stan Bluetooth i szukania, gdy nie ma jeszcze żadnej opaski.
    @Published private(set) var state = BandLink.State.idle

    /// iOS oddaje połączone urządzenia tylko po usługach, więc pytamy o wszystkie, które opaska może mieć.
    private static let bandServices = ["FEE0", "FEE1", "FE95", "FDAB"].map { CBUUID(string: $0) }
    private static let commonServices = ["1802", "1811", "180D", "180A", "180F", "1812", "1800", "1801", "1805"].map { CBUUID(string: $0) }
    private static let searchTime = 12.0
    private static let key = "bands"

    private var central: CBCentralManager?
    private var search: Task<Void, Never>?
    private var signals: [Task<Void, Never>] = []

    private override init() {
        super.init()
        let saved = UserDefaults.standard.data(forKey: Self.key).flatMap { try? JSONDecoder().decode([Record].self, from: $0) } ?? []
        links = saved.map { BandLink(id: $0.id, name: $0.name, family: $0.family) }
        off = Set(saved.filter { !$0.isOn }.map(\.id))
    }

    func save() {
        let records = links.map { Record(id: $0.id, name: $0.name, family: $0.family, isOn: !off.contains($0.id)) }
        if let data = try? JSONEncoder().encode(records) { UserDefaults.standard.set(data, forKey: Self.key) }
        objectWillChange.send()
    }

    func link(_ id: String) -> BandLink? { links.first { $0.id == id } }
    func isOn(_ link: BandLink) -> Bool { !off.contains(link.id) }

    func set(_ link: BandLink, on: Bool) {
        if on { off.remove(link.id) } else { off.insert(link.id) }
        save()
        if on { connect() } else { link.disconnect() }
        refresh()
    }

    /// Razem z kluczem i ustawieniami. Opaska połączona z iPhone'em pojawi się na liście ponownie przy następnym szukaniu.
    func remove(_ link: BandLink) {
        link.disconnect()
        BandKey.delete(link.id)
        BandSettings.removeOwn(link.id)
        BandControl.remove(link.id)
        off.remove(link.id)
        links.removeAll { $0 === link }
        save()
    }

    // MARK: Wspólne czynności

    /// Opaski gotowe do wibrowania.
    var ready: [BandLink] { links.filter { isOn($0) && $0.state == .ready } }
    var isReady: Bool { !ready.isEmpty }
    /// Najdłuższy czas budzenia; o tyle wcześniej trzeba zacząć sygnał.
    var wakeLead: Double { ready.map { $0.isHuami ? 0 : $0.settings.wakeLead }.max() ?? 0 }

    /// Ten sam sygnał na każdej opasce, zapisany jej własnymi wibracjami.
    /// `date`: chwila, w której sygnał ma się zacząć. Opaska, którą trzeba obudzić, dostaje go wcześniej.
    func play(at date: Date? = nil, _ beats: (BandSettings) -> [BandBeat]) {
        signals.removeAll { $0.isCancelled }
        for link in ready {
            let list = beats(link.settings)
            guard !list.isEmpty else { continue }
            let lead = link.isHuami || list.first == .short ? 0 : link.settings.wakeLead
            guard let date, date.timeIntervalSinceNow - lead > 0.02 else {
                link.play(list)
                continue
            }
            signals.append(Task {
                try? await Task.sleep(for: .seconds(max(0, date.timeIntervalSinceNow - lead)))
                if !Task.isCancelled { link.play(list) }
            })
        }
        signals = signals.suffix(20)
    }

    func silence() {
        signals.forEach { $0.cancel() }
        signals = []
        links.forEach { $0.silence() }
    }

    /// Odczyt kroków włącza się i wyłącza razem z timerami.
    func refresh() { links.forEach { $0.control.refresh() } }

    /// Pytanie na opasce zadane gestem albo z innej opaski.
    func ask(aboutMusic: Bool = false) { ready.first?.control.askOnBand(aboutMusic: aboutMusic) }

    // MARK: Bluetooth

    func connect() {
        guard let central else {
            show(.connecting)
            central = CBCentralManager(delegate: self, queue: .main)
            return
        }
        updated(central)
    }

    /// Szukanie na życzenie: gdy żadna nowa opaska nie jest połączona z iPhone'em, słucha też tych, które się rozgłaszają.
    func searchForNew() {
        let before = links.count
        connect()
        if let central, central.state == .poweredOn, links.count == before { scan(central) }
    }

    func disconnectAll() { links.forEach { $0.disconnect() } }

    func cancel(_ peripheral: CBPeripheral) { if central?.state == .poweredOn { central?.cancelPeripheralConnection(peripheral) } }

    private func show(_ new: BandLink.State) {
        state = new
        for link in links where isOn(link) && link.state != .ready { link.report(new) }
    }

    private func updated(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn: find(central)
        case .poweredOff: links.forEach { $0.report(.bluetoothOff) }; state = .bluetoothOff
        case .unauthorized: show(.denied)
        case .unsupported: show(.unsupported)
        default: show(.connecting)
        }
    }

    private static func isBand(_ name: String?) -> Bool {
        guard let name = name?.lowercased() else { return false }
        return ["band", "xiaomi", "amazfit", "zepp"].contains { name.contains($0) } || name.hasPrefix("mi ")
    }

    /// Połączona opaska zwykle się nie rozgłasza, więc najpierw pytamy iOS o połączone urządzenia.
    private func find(_ central: CBCentralManager) {
        let own = central.retrieveConnectedPeripherals(withServices: Self.bandServices)
        let common = central.retrieveConnectedPeripherals(withServices: Self.commonServices).filter { Self.isBand($0.name) }
        for peripheral in own + common where link(peripheral.identifier.uuidString) == nil { add(peripheral) }
        for link in links where isOn(link) && link.needsConnection {
            guard let id = UUID(uuidString: link.id), let peripheral = central.retrievePeripherals(withIdentifiers: [id]).first else {
                link.report(.notFound)
                continue
            }
            link.open(peripheral, central)
        }
        if links.isEmpty { scan(central) } else { state = .idle }
    }

    private func add(_ peripheral: CBPeripheral) {
        links.append(BandLink(id: peripheral.identifier.uuidString, name: peripheral.name ?? "Opaska", family: nil))
        save()
    }

    private func scan(_ central: CBCentralManager) {
        guard search == nil else { return }
        state = .searching
        central.scanForPeripherals(withServices: nil)
        search = Task {
            try? await Task.sleep(for: .seconds(Self.searchTime))
            guard !Task.isCancelled else { return }
            central.stopScan()
            search = nil
            state = links.isEmpty ? .notFound : .idle
        }
    }
}

// Kolejka główna jest podana przy tworzeniu CBCentralManager, więc wywołania przychodzą na głównym wątku.
extension BandHub: CBCentralManagerDelegate {
    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        MainActor.assumeIsolated { updated(central) }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                                    advertisementData: [String: Any], rssi RSSI: NSNumber) {
        let name = advertisementData[CBAdvertisementDataLocalNameKey] as? String ?? peripheral.name
        MainActor.assumeIsolated {
            guard search != nil, Self.isBand(name), link(peripheral.identifier.uuidString) == nil else { return }
            search?.cancel()
            search = nil
            central.stopScan()
            add(peripheral)
            state = .idle
            link(peripheral.identifier.uuidString)?.open(peripheral, central)
        }
    }

    private func link(for peripheral: CBPeripheral) -> BandLink? { links.first { $0.peripheral == peripheral } }

    nonisolated func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        MainActor.assumeIsolated { link(for: peripheral)?.connected(peripheral) }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        MainActor.assumeIsolated { link(for: peripheral)?.failed(error) }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        MainActor.assumeIsolated {
            guard let link = link(for: peripheral) else { return }
            link.disconnected(error)
            // Czeka bez limitu czasu, aż opaska wróci w zasięg.
            central.connect(peripheral)
        }
    }
}

#if DEBUG
extension BandHub {
    /// Opaska na niby, do zrzutów ekranu w symulatorze, który nie ma Bluetooth.
    func addSample() -> String {
        if BandSettings.current.mode != .direct { BandSettings.current.mode = .direct }
        if link("probna") == nil { links.append(BandLink(id: "probna", name: "Mi Smart Band 4", family: .huami)) }
        return "probna"
    }
}
#endif

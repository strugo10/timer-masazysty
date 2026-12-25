import CommonCrypto
import CryptoKit
import Foundation

// Protokół opasek Xiaomi z usługą FE95 (np. Redmi Band Pro): logowanie kluczem, szyfrowanie i polecenie wibracji.
// Bez Bluetooth, żeby dało się go sprawdzić w testach.

/// Fragment wzoru: wibracja albo przerwa, w milisekundach.
struct BandSegment: Equatable {
    var vibrate: Bool
    var ms: Int
}

/// Polecenie, które wywołuje wibrację. Nie każda opaska zna wszystkie.
enum BandMethod: String, CaseIterable, Codable {
    /// Jedno polecenie z całym wzorem.
    case pattern
    /// Włączane i wyłączane w wybranej chwili, więc długość wyznacza telefon.
    case call, find
    /// Jedna wibracja o długości ustalonej przez opaskę.
    case notification

    var name: String {
        switch self {
        case .pattern: "Własny wzór"
        case .call: "Serie bzyknięć"
        case .find: "Jak szukanie opaski"
        case .notification: "Jak powiadomienie"
        }
    }

    /// Najlepszy z działających: najpierw te, które pozwalają ustawić długość. Podwójne trafienie wygrywa z pojedynczym.
    static func best(_ working: [BandMethod]) -> BandMethod? {
        if working.contains(.pattern) { return .pattern }
        let timed = [BandMethod.call, .find].map { method in (method, working.filter { $0 == method }.count) }
        if let full = timed.first(where: { $0.1 > 1 }) ?? timed.first(where: { $0.1 > 0 }) { return full.0 }
        return working.first
    }
}

enum BandCrypto {
    /// Klucz to 32 znaki szesnastkowe, także z przedrostkiem 0x lub wśród innego tekstu. Dwa różne klucze to za dużo.
    static func key(from text: String) -> [UInt8]? {
        guard let regex = try? NSRegularExpression(pattern: "(?<![0-9a-fA-F])(?:0[xX])?([0-9a-fA-F]{32})(?![0-9a-fA-F])") else { return nil }
        let found = Set(regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap {
            Range($0.range(at: 1), in: text).map { text[$0].lowercased() }
        })
        guard found.count == 1, let hex = found.first else { return nil }
        let digits = Array(hex)
        return stride(from: 0, to: 32, by: 2).compactMap { UInt8(String(digits[$0...$0 + 1]), radix: 16) }
    }

    static func hmac(_ key: [UInt8], _ data: [UInt8]) -> [UInt8] {
        Array(HMAC<SHA256>.authenticationCode(for: data, using: SymmetricKey(data: key)))
    }

    struct Keys: Equatable {
        let fromBand, toBand, fromBandNonce, toBandNonce: [UInt8]
    }

    static func sessionKeys(secret: [UInt8], phone: [UInt8], band: [UInt8]) -> Keys {
        let key = hmac(phone + band, secret)
        var output: [UInt8] = [], last: [UInt8] = []
        for step: UInt8 in 1...2 {
            last = hmac(key, last + Array("miwear-auth".utf8) + [step])
            output += last
        }
        return Keys(fromBand: Array(output[0..<16]), toBand: Array(output[16..<32]),
                    fromBandNonce: Array(output[32..<36]), toBandNonce: Array(output[36..<40]))
    }

    static func nonce(_ start: [UInt8], _ index: UInt16) -> [UInt8] {
        start + [0, 0, 0, 0, UInt8(index & 255), UInt8(index >> 8), 0, 0]
    }

    /// AES-CCM ze znacznikiem 4-bajtowym. CryptoKit nie ma tego trybu.
    static func encrypt(_ key: [UInt8], nonce: [UInt8], _ plain: [UInt8]) -> [UInt8] {
        counter(key, nonce, plain) + tag(key, nonce, plain)
    }

    /// Ta opaska czasem podaje błędny znacznik, dlatego nie jest sprawdzany.
    static func decrypt(_ key: [UInt8], nonce: [UInt8], _ sealed: [UInt8]) -> [UInt8] {
        counter(key, nonce, Array(sealed.dropLast(4)))
    }

    private static func counter(_ key: [UInt8], _ nonce: [UInt8], _ data: [UInt8]) -> [UInt8] {
        var output = data
        for start in stride(from: 0, to: data.count, by: 16) {
            let stream = block(key, counterBlock(nonce, start / 16 + 1))
            for index in start..<min(start + 16, data.count) { output[index] ^= stream[index - start] }
        }
        return output
    }

    private static func counterBlock(_ nonce: [UInt8], _ index: Int) -> [UInt8] {
        [2] + nonce + [UInt8(index >> 16 & 255), UInt8(index >> 8 & 255), UInt8(index & 255)]
    }

    private static func tag(_ key: [UInt8], _ nonce: [UInt8], _ plain: [UInt8]) -> [UInt8] {
        // 0x0A: znacznik 4 bajty, długość zapisana na 3 bajtach.
        var mac = block(key, [0x0A] + nonce + [UInt8(plain.count >> 16 & 255), UInt8(plain.count >> 8 & 255), UInt8(plain.count & 255)])
        for start in stride(from: 0, to: plain.count, by: 16) {
            for index in start..<min(start + 16, plain.count) { mac[index - start] ^= plain[index] }
            mac = block(key, mac)
        }
        return zip(mac.prefix(4), block(key, counterBlock(nonce, 0))).map { $0 ^ $1 }
    }

    private static func block(_ key: [UInt8], _ input: [UInt8]) -> [UInt8] {
        var output = [UInt8](repeating: 0, count: 16)
        var moved = 0
        CCCrypt(CCOperation(kCCEncrypt), CCAlgorithm(kCCAlgorithmAES), CCOptions(kCCOptionECBMode),
                key, key.count, nil, input, 16, &output, 16, &moved)
        return output
    }
}

/// Tyle zapisu Protocol Buffers, ile potrzeba do logowania i wibracji.
enum Proto {
    enum Value: Equatable {
        case number(UInt64)
        case bytes([UInt8])
    }

    static func varint(_ value: UInt64) -> [UInt8] {
        var value = value, output: [UInt8] = []
        while value > 127 { output.append(UInt8(value & 127) | 128); value >>= 7 }
        return output + [UInt8(value)]
    }

    static func number(_ field: Int, _ value: Int) -> [UInt8] {
        varint(UInt64(field << 3)) + varint(UInt64(value))
    }

    static func bytes(_ field: Int, _ value: [UInt8]) -> [UInt8] {
        varint(UInt64(field << 3 | 2)) + varint(UInt64(value.count)) + value
    }

    static func float(_ field: Int, _ value: Float) -> [UInt8] {
        let bits = value.bitPattern
        return varint(UInt64(field << 3 | 5)) + (0..<4).map { UInt8(bits >> (8 * UInt32($0)) & 255) }
    }

    /// Nil, gdy to nie jest poprawny zapis, np. po odszyfrowaniu złym kluczem.
    static func parse(_ data: [UInt8]) -> [Int: Value]? {
        var position = 0, output: [Int: Value] = [:]
        func next() -> UInt64? {
            var value: UInt64 = 0, shift: UInt64 = 0
            while position < data.count, shift < 64 {
                let byte = data[position]
                position += 1
                value |= UInt64(byte & 127) << shift
                if byte < 128 { return value }
                shift += 7
            }
            return nil
        }
        while position < data.count {
            guard let tag = next(), tag >> 3 > 0, tag >> 3 < 1000 else { return nil }
            let field = Int(tag >> 3)
            switch tag & 7 {
            case 0:
                guard let value = next() else { return nil }
                output[field] = .number(value)
            case 2:
                guard let count = next(), count <= UInt64(data.count - position) else { return nil }
                output[field] = .bytes(Array(data[position..<position + Int(count)]))
                position += Int(count)
            case 1: position += 8
            case 5: position += 4
            default: return nil
            }
        }
        return position == data.count ? output : nil
    }
}

extension [Int: Proto.Value] {
    func number(_ field: Int) -> Int? {
        if case .number(let value)? = self[field] { Int(truncatingIfNeeded: value) } else { nil }
    }

    func bytes(_ field: Int) -> [UInt8]? {
        if case .bytes(let value)? = self[field] { value } else { nil }
    }
}

/// Rozmowa z opaską po połączeniu. Dostaje i oddaje surowe pakiety.
final class BandSession {
    enum Channel: String {
        /// 0051, stąd przychodzą polecenia opaski.
        case fromBand = "0051"
        /// 0052, tu idą nasze polecenia i wracają ich potwierdzenia.
        case toBand = "0052"
    }

    enum Event: Equatable {
        case ready
        case wrongKey
        /// Inna aplikacja zalogowała się do opaski i nasze szyfrowanie przestało obowiązywać.
        case takenOver
        case accepted(String)
        case refused(String)
        /// Opaska odebrała polecenie, ale go nie wykonała.
        case unsupported(String)
        case note(String)
    }

    private struct Item {
        let name: String
        let body: [UInt8]
        let encrypted: Bool
    }

    private struct Incoming {
        let count: Int
        let encrypted: Bool
        var chunks: [Int: [UInt8]] = [:]
    }

    private enum Step { case nonce, proof, ready }

    private let secret: [UInt8]
    private let phone: [UInt8]
    private let maxWrite: Int
    private let send: (Channel, [UInt8]) -> Void
    private let report: (Event) -> Void

    private var step = Step.nonce
    private var keys: BandCrypto.Keys?
    private var index: UInt16 = 1
    private var messageID = 0
    private var queue: [Item] = []
    private var current: Item?
    private var chunks: [[UInt8]] = []
    private var incoming: [Channel: Incoming] = [:]

    init(secret: [UInt8], phone: [UInt8] = (0..<16).map { _ in UInt8.random(in: 0...255) }, maxWrite: Int,
         send: @escaping (Channel, [UInt8]) -> Void, report: @escaping (Event) -> Void) {
        self.secret = secret
        self.phone = phone
        self.maxWrite = max(20, maxWrite)
        self.send = send
        self.report = report
    }

    func start() {
        add("logowanie 1", Self.command(1, 26, 3, Proto.bytes(30, Proto.bytes(1, phone))), encrypted: false)
    }

    /// Jedno polecenie z całym wzorem.
    func vibrate(_ pattern: [BandSegment]) {
        let segments = pattern.flatMap { Proto.bytes(1, Proto.number(1, $0.vibrate ? 1 : 0) + Proto.number(2, $0.ms)) }
        add("wibracja", Self.command(2, 59, 4, Proto.bytes(41, segments)), encrypted: true)
    }

    /// Włącza wibrację sposobem, który trwa aż do `end`. Czas w postaci 20261224T231500.
    func begin(_ method: BandMethod, time: String) {
        switch method {
        case .pattern: break
        case .find: add("początek szukania", Self.command(2, 18, 4, Proto.number(5, 0)), encrypted: true)
        case .call: add("początek połączenia", Self.message(id: 0, package: "phone", name: "phone", body: "Sygnał", time: time, call: true), encrypted: true)
        case .notification:
            messageID += 1
            add("powiadomienie", Self.message(id: messageID, package: "pl.strugo10.tinytimer", name: "tiny timer", body: "Sygnał", time: time, call: false), encrypted: true)
        }
    }

    func end(_ method: BandMethod) {
        switch method {
        case .pattern: vibrate([BandSegment(vibrate: false, ms: 10)])
        case .find: add("koniec szukania", Self.command(2, 18, 4, Proto.number(5, 1)), encrypted: true)
        case .call: dismiss("koniec połączenia", id: 0, package: "phone")
        case .notification: dismiss("koniec powiadomienia", id: messageID, package: "pl.strugo10.tinytimer")
        }
    }

    static let modelNote = "Model i oprogramowanie: "

    func askModel() {
        add("pytanie 2/2", Proto.number(1, 2) + Proto.number(2, 2), encrypted: true)
    }

    func askBattery() {
        add("pytanie 2/1", Proto.number(1, 2) + Proto.number(2, 1), encrypted: true)
    }

    /// Model, oprogramowanie, bateria i wzory wibracji, do raportu.
    func ask() {
        for subtype in [2, 1, 46] {
            add("pytanie 2/\(subtype)", Proto.number(1, 2) + Proto.number(2, subtype), encrypted: true)
        }
    }

    private static func message(id: Int, package: String, name: String, body: String, time: String, call: Bool) -> [UInt8] {
        func text(_ field: Int, _ value: String) -> [UInt8] { Proto.bytes(field, Array(value.utf8)) }
        var content = text(1, package) + text(2, name) + text(3, "tiny timer") + text(4, "") + text(5, body)
        content += text(6, time) + Proto.number(7, id)
        if call { content += Proto.number(8, 1) + Proto.number(11, 0) }
        return command(7, 0, 9, Proto.bytes(3, Proto.bytes(1, content)))
    }

    private func dismiss(_ name: String, id: Int, package: String) {
        let which = Proto.number(1, id) + Proto.bytes(2, Array(package.utf8)) + Proto.bytes(4, [])
        add(name, Self.command(7, 1, 9, Proto.bytes(4, Proto.bytes(1, which))), encrypted: true)
    }

    func receive(_ channel: Channel, _ data: [UInt8]) {
        guard data.count >= 3 else { return report(.note("Krótki pakiet \(channel.rawValue), \(data.count) B")) }
        let number = Int(data[0]) | Int(data[1]) << 8
        if number > 0 { return receiveChunk(channel, number, Array(data.dropFirst(2))) }
        guard data.count >= 4 else { return report(.note("Krótki pakiet \(channel.rawValue), typ \(data[2])")) }
        switch data[2] {
        case 0:
            guard data.count >= 6 else { return }
            incoming[channel] = Incoming(count: Int(data[4]) | Int(data[5]) << 8, encrypted: data[3] == 1)
            send(channel, [0, 0, 1, 1])
        case 1: chunkReply(data[3], Array(data.dropFirst(4)))
        case 2:
            send(channel, [0, 0, 3, 0])
            read(Array(data.dropFirst(4)), encrypted: data[3] == 1)
        case 3: finished(accepted: data[3] == 0, code: data[3])
        default: report(.note("Nieznany pakiet \(channel.rawValue), typ \(data[2])"))
        }
    }

    // MARK: Wysyłanie

    private static func command(_ type: Int, _ subtype: Int, _ field: Int, _ body: [UInt8]) -> [UInt8] {
        Proto.number(1, type) + Proto.number(2, subtype) + Proto.bytes(field, body)
    }

    private func add(_ name: String, _ body: [UInt8], encrypted: Bool) {
        queue.append(Item(name: name, body: body, encrypted: encrypted))
        sendNext()
    }

    private func sendNext() {
        guard current == nil, !queue.isEmpty else { return }
        let item = queue.removeFirst()
        current = item
        var body = item.body, prefix: [UInt8] = []
        if item.encrypted, let keys {
            body = BandCrypto.encrypt(keys.toBand, nonce: BandCrypto.nonce(keys.toBandNonce, index), body)
            prefix = [UInt8(index & 255), UInt8(index >> 8)]
            index &+= 1
        }
        if body.count + 6 <= maxWrite {
            send(.toBand, [0, 0, 2, item.encrypted ? 1 : 2] + prefix + body)
        } else {
            let whole = prefix + body, size = maxWrite - 2
            chunks = stride(from: 0, to: whole.count, by: size).map { Array(whole[$0..<min($0 + size, whole.count)]) }
            send(.toBand, [0, 0, 0, item.encrypted ? 1 : 0, UInt8(chunks.count & 255), UInt8(chunks.count >> 8)])
        }
    }

    private func sendChunk(_ number: Int) {
        guard number > 0, number <= chunks.count else { return }
        send(.toBand, [UInt8(number & 255), UInt8(number >> 8)] + chunks[number - 1])
    }

    private func chunkReply(_ kind: UInt8, _ rest: [UInt8]) {
        switch kind {
        case 0: finished(accepted: true, code: 0)
        case 1: for number in 0..<chunks.count { sendChunk(number + 1) }
        case 2: finished(accepted: false, code: 2)
        case 5: for start in stride(from: 0, to: rest.count - 1, by: 2) { sendChunk(Int(rest[start]) | Int(rest[start + 1]) << 8) }
        default: report(.note("Nieznana odpowiedź na część, \(kind)"))
        }
    }

    private func finished(accepted: Bool, code: UInt8) {
        guard let item = current else { return }
        current = nil
        chunks = []
        if !accepted { report(.note("Kod odmowy \(code)")) }
        report(accepted ? .accepted(item.name) : .refused(item.name))
        sendNext()
    }

    // MARK: Odbieranie

    private func receiveChunk(_ channel: Channel, _ number: Int, _ body: [UInt8]) {
        guard var message = incoming[channel], number <= message.count else { return }
        message.chunks[number] = body
        incoming[channel] = message
        guard message.chunks.count == message.count else { return }
        incoming[channel] = nil
        send(channel, [0, 0, 1, 0])
        read((1...message.count).flatMap { message.chunks[$0] ?? [] }, encrypted: message.encrypted)
    }

    private func read(_ body: [UInt8], encrypted: Bool) {
        var plain = body
        if encrypted {
            guard let keys else { return report(.note("Zaszyfrowany pakiet przed logowaniem, \(body.count) B")) }
            plain = BandCrypto.decrypt(keys.fromBand, nonce: BandCrypto.nonce(keys.fromBandNonce, 0), body)
        }
        guard let command = Proto.parse(plain), let type = command.number(1) else {
            return report(.note("Nieczytelny pakiet, \(body.count) B, szyfrowany: \(encrypted ? "tak" : "nie")"))
        }
        let subtype = command.number(2) ?? 0
        let status = command.number(100).map { ", status \($0)" } ?? ""
        report(.note("Opaska: polecenie \(type)/\(subtype)\(status)"))
        guard type == 1 else { return describe(type, subtype, command, plain) }
        switch (subtype, step) {
        case (26, .nonce): answer(command)
        case (26, _): report(.takenOver)
        case (27, .proof):
            // Od tej chwili numeracja szyfrowanych pakietów zaczyna się od 1.
            step = .ready
            index = 1
            current = nil
            queue = []
            report(.ready)
        default: break
        }
    }

    private func describe(_ type: Int, _ subtype: Int, _ command: [Int: Proto.Value], _ plain: [UInt8]) {
        if let status = command.number(100), status != 0 { report(.unsupported("\(type)/\(subtype), status \(status)")) }
        if type == 2, subtype == 2 {
            // Numer seryjny (pole 1) nie trafia do raportu.
            let info = command.bytes(4).flatMap(Proto.parse)?.bytes(3).flatMap(Proto.parse)
            let text = [4, 2].compactMap { info?.bytes($0) }.map { String(decoding: $0, as: UTF8.self) }
            report(.note("\(Self.modelNote)\(text.joined(separator: ", "))"))
        } else if type == 2, [1, 18, 46, 59].contains(subtype) {
            report(.note("Treść: \(plain.prefix(120).map { String(format: "%02x", $0) }.joined())"))
        }
    }

    private func answer(_ command: [Int: Proto.Value]) {
        guard let reply = command.bytes(3).flatMap(Proto.parse)?.bytes(31).flatMap(Proto.parse),
              let band = reply.bytes(1), let proof = reply.bytes(2) else {
            return report(.note("Niepełna odpowiedź na logowanie"))
        }
        let keys = BandCrypto.sessionKeys(secret: secret, phone: phone, band: band)
        guard BandCrypto.hmac(keys.fromBand, band + phone) == proof else { return report(.wrongKey) }
        self.keys = keys
        step = .proof
        let device = Proto.number(1, 0) + Proto.float(2, 33) + Proto.bytes(3, Array("iPhone".utf8))
            + Proto.number(4, 224) + Proto.bytes(5, Array("PL".utf8))
        let sealed = BandCrypto.encrypt(keys.toBand, nonce: BandCrypto.nonce(keys.toBandNonce, 0), device)
        let body = Proto.bytes(1, BandCrypto.hmac(keys.toBand, phone + band)) + Proto.bytes(2, sealed)
        // Odpowiedź mogła wyprzedzić potwierdzenie pierwszego kroku.
        current = nil
        add("logowanie 2", Self.command(1, 27, 3, Proto.bytes(32, body)), encrypted: false)
    }
}

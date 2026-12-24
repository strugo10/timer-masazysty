import Foundation
import SQLite3

/// Szuka klucza opaski w folderze aplikacji Mi Fitness (Pliki, Na moim iPhonie, Mi Fitness).
/// Klucze są w bazach manifest.sqlite, w pozycjach registerList_<region>, jako archiwum NSKeyedArchiver.
enum BandKeyFile {
    struct Found: Hashable {
        let name: String
        let key: [UInt8]
    }

    struct Result {
        var keys: [Found] = []
        /// Przebieg szukania do raportu, bez kluczy.
        var notes: [String] = []
    }

    static func search(_ folder: URL) -> Result {
        var result = Result()
        var folders = Set<URL>()
        for case let file as URL in FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil) ?? .init()
        where ["manifest.sqlite", "manifest.sqlite-wal"].contains(file.lastPathComponent) {
            folders.insert(file.deletingLastPathComponent())
        }
        result.notes.append("Folder \(folder.lastPathComponent), bazy: \(folders.count)")
        for directory in folders.sorted(by: { $0.path < $1.path }) {
            let entries = read(directory, &result.notes)
            for (entry, blob) in entries {
                let found = devices(in: blob)
                result.notes.append("\(directory.lastPathComponent), \(entry): \(blob.count) B, urządzenia z kluczem: \(found.count)")
                for device in found where !result.keys.contains(device) { result.keys.append(device) }
            }
        }
        return result
    }

    // MARK: Baza

    /// Pracuje na kopii, żeby nie zmienić niczego w plikach Mi Fitness.
    private static func read(_ directory: URL, _ notes: inout [String]) -> [(String, [UInt8])] {
        let files = FileManager.default
        let copy = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? files.removeItem(at: copy) }
        let main = try? Data(contentsOf: directory.appendingPathComponent("manifest.sqlite"))
        let wal = try? Data(contentsOf: directory.appendingPathComponent("manifest.sqlite-wal"))
        // Świeża baza bywa cała w pliku -wal. Pierwsza strona wystarcza, żeby SQLite odczytał resztę.
        let valid = main?.starts(with: Array("SQLite format 3".utf8)) == true
        guard let base = valid ? main : wal.flatMap(firstPage) else {
            notes.append("\(directory.lastPathComponent): nie da się odczytać bazy")
            return []
        }
        let path = copy.appendingPathComponent("manifest.sqlite")
        do {
            try files.createDirectory(at: copy, withIntermediateDirectories: true)
            try base.write(to: path)
            try wal?.write(to: copy.appendingPathComponent("manifest.sqlite-wal"))
        } catch {
            notes.append("\(directory.lastPathComponent): \(error.localizedDescription)")
            return []
        }
        var database: OpaquePointer?, query: OpaquePointer?
        defer { sqlite3_finalize(query); sqlite3_close(database) }
        guard sqlite3_open(path.path, &database) == SQLITE_OK,
              sqlite3_prepare_v2(database, "SELECT key, filename, inline_data FROM manifest WHERE key LIKE 'registerList%'", -1, &query, nil) == SQLITE_OK else {
            notes.append("\(directory.lastPathComponent): baza bez listy urządzeń")
            return []
        }
        var output: [(String, [UInt8])] = []
        while sqlite3_step(query) == SQLITE_ROW {
            let key = sqlite3_column_text(query, 0).map { String(cString: $0) } ?? ""
            let count = Int(sqlite3_column_bytes(query, 2))
            if count > 0, let bytes = sqlite3_column_blob(query, 2) {
                output.append((key, [UInt8](UnsafeRawBufferPointer(start: bytes, count: count))))
            } else if let name = sqlite3_column_text(query, 1).map({ String(cString: $0) }),
                      let data = try? Data(contentsOf: directory.appendingPathComponent("data").appendingPathComponent(name)) {
                output.append((key, [UInt8](data)))
            }
        }
        return output
    }

    private static func firstPage(_ wal: Data) -> Data? {
        let bytes = [UInt8](wal)
        guard bytes.count > 32 else { return nil }
        let size = number(bytes, 8, 4)
        guard size >= 512, size <= 65536 else { return nil }
        var page: Data?
        for start in stride(from: 32, through: bytes.count - 24 - size, by: 24 + size) where number(bytes, start, 4) == 1 {
            page = Data(bytes[start + 24..<start + 24 + size])
        }
        return page
    }

    // MARK: Archiwum

    private static func devices(in blob: [UInt8]) -> [Found] {
        guard let root = Plist(blob)?.root() as? [String: Any], let objects = root["$objects"] as? [Any] else { return [] }
        var output: [Found] = []
        func resolve(_ value: Any, _ depth: Int = 0) -> Any? {
            guard depth < 40 else { return nil }
            if let link = value as? Plist.Link {
                return objects.indices.contains(link.index) ? resolve(objects[link.index], depth + 1) : nil
            }
            if let list = value as? [Any] { return list.map { resolve($0, depth + 1) ?? NSNull() } }
            guard let map = value as? [String: Any] else { return value }
            if let text = map["NS.string"] { return resolve(text, depth + 1) }
            guard let items = map["NS.objects"] as? [Any] else { return map.compactMapValues { resolve($0, depth + 1) } }
            let values = items.map { resolve($0, depth + 1) ?? NSNull() }
            guard let keys = map["NS.keys"] as? [Any] else { return values }
            return Dictionary(zip(keys.map { resolve($0, depth + 1) as? String ?? "" }, values)) { first, _ in first }
        }
        func collect(_ value: Any?, _ parent: String) {
            if let list = value as? [Any] { list.forEach { collect($0, parent) } }
            // Szczegóły bywają zapisane jako tekst JSON.
            if let text = value as? String, text.hasPrefix("{"),
               let json = try? JSONSerialization.jsonObject(with: Data(text.utf8)) { collect(json, parent) }
            guard let map = value as? [String: Any] else { return }
            let name = (map["name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? parent
            let key = ["encryptKey", "encrypt_key", "auth_key", "authKey", "token"].lazy
                .compactMap { map[$0] as? String }.compactMap(BandCrypto.key).first
            // Szczegóły tego samego urządzenia powtarzają klucz, czasem w mniej pewnym polu.
            if let key { output.append(Found(name: name, key: key)) } else { map.values.forEach { collect($0, name) } }
        }
        collect(resolve(root["$top"] ?? []), "Urządzenie bez nazwy")
        return output
    }

    private static func number(_ bytes: [UInt8], _ start: Int, _ count: Int) -> Int {
        guard start >= 0, count >= 0, count <= 8, start + count <= bytes.count else { return 0 }
        return Int(truncatingIfNeeded: bytes[start..<start + count].reduce(UInt64(0)) { $0 << 8 | UInt64($1) })
    }

    /// Binarna lista właściwości. Systemowy odczyt nie udostępnia odnośników, na których opiera się NSKeyedArchiver.
    private struct Plist {
        struct Link { let index: Int }

        let bytes: [UInt8]
        let offsetSize, linkSize, count, top, table: Int

        init?(_ bytes: [UInt8]) {
            guard bytes.count > 40, bytes.starts(with: Array("bplist00".utf8)) else { return nil }
            let end = bytes.count - 32
            self.bytes = bytes
            offsetSize = Int(bytes[end + 6])
            linkSize = Int(bytes[end + 7])
            count = number(bytes, end + 8, 8)
            top = number(bytes, end + 16, 8)
            table = number(bytes, end + 24, 8)
        }

        func root() -> Any? { object(top, 0) }

        private func object(_ index: Int, _ depth: Int) -> Any? {
            guard index >= 0, index < count, count <= bytes.count, table >= 0, table < bytes.count, depth < 40 else { return nil }
            let start = number(bytes, table + index * offsetSize, offsetSize)
            guard start > 0, start < bytes.count else { return nil }
            let kind = bytes[start] >> 4, low = Int(bytes[start] & 15)
            switch kind {
            case 1: return number(bytes, start + 1, 1 << low)
            case 8: return Link(index: number(bytes, start + 1, low + 1))
            case 5, 6, 10, 12, 13: break
            default: return nil
            }
            var length = low, body = start + 1
            if low == 15 {
                guard body < bytes.count else { return nil }
                let size = 1 << Int(bytes[body] & 15)
                length = number(bytes, body + 1, size)
                body += 1 + size
            }
            guard length >= 0, length <= bytes.count else { return nil }
            func child(_ position: Int) -> Any? { object(number(bytes, body + position * linkSize, linkSize), depth + 1) }
            switch kind {
            case 5, 6:
                let size = kind == 5 ? length : length * 2
                guard body + size <= bytes.count else { return nil }
                return String(bytes: bytes[body..<body + size], encoding: kind == 5 ? .ascii : .utf16BigEndian)
            case 13:
                var map: [String: Any] = [:]
                for position in 0..<length {
                    if let key = child(position) as? String, let value = child(length + position) { map[key] = value }
                }
                return map
            // Puste miejsca zostają, bo odnośniki liczą pozycje.
            default: return (0..<length).map { child($0) ?? NSNull() }
            }
        }
    }
}

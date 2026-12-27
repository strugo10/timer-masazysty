import Foundation
import Security

/// Plany testów i wysyłanie wyników. Token użytkownika leży tylko w pęku kluczy i pozwala jedynie dodawać zgłoszenia.
enum GitHubReport {
    private static let api = "https://api.github.com/repos/strugo10/timer-masazysty"
    private static let unsentKey = "unsentReports"
    private static let query: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "github",
        kSecAttrAccount as String: "token"
    ]

    /// Strona tworzenia tokenu z wypełnionymi polami; zostaje wybór repozytorium.
    static let tokenPage = URL(string: "https://github.com/settings/personal-access-tokens/new?name=tricky+timer&description=Wyniki+test%C3%B3w+opaski&target_name=strugo10&expires_in=90&issues=write")!

    static var token: String? {
        var result: CFTypeRef?
        let search = query.merging([kSecReturnData as String: true]) { $1 }
        guard SecItemCopyMatching(search as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func save(_ token: String?) {
        SecItemDelete(query as CFDictionary)
        guard let token else { return }
        SecItemAdd(query.merging([
            kSecValueData as String: Data(token.utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]) { $1 } as CFDictionary, nil)
    }

    static func token(in text: String) -> String? {
        text.range(of: "(github_pat_|ghp_)[A-Za-z0-9_]{20,}", options: .regularExpression).map { String(text[$0]) }
    }

    static func plan() async -> TestPlan? {
        guard let data = await request("/contents/plan.json?ref=testy", accept: "application/vnd.github.raw+json", expecting: 200) else { return nil }
        return try? JSONDecoder().decode(TestPlan.self, from: data)
    }

    static func bundledPlan() -> TestPlan? {
        Bundle.main.url(forResource: "plan", withExtension: "json").flatMap { try? Data(contentsOf: $0) }
            .flatMap { try? JSONDecoder().decode(TestPlan.self, from: $0) }
    }

    /// Tytuły ostatnich zgłoszeń albo nil bez połączenia.
    static func recentTitles() async -> [String]? {
        struct Issue: Decodable { let title: String }
        // Zmienny adres omija pamięć podręczną.
        let data = await request("/issues?state=all&per_page=10&chwila=\(Int(Date().timeIntervalSince1970))", expecting: 200)
        return data.flatMap { try? JSONDecoder().decode([Issue].self, from: $0) }?.map(\.title)
    }

    static func tokenWorks() async -> Bool { await request("", expecting: 200) != nil }

    /// Wysyła od razu, a bez sieci odkłada na później. Prawda, gdy wszystko już jest na GitHubie.
    static func send(title: String, header: String, lines: [String]) async -> Bool {
        guard token != nil else { return false }
        var parts: [[String]] = [[]], size = 0
        for line in lines {
            // Zgłoszenie mieści 65 tysięcy znaków.
            if size + line.count > 55_000 { parts.append([]); size = 0 }
            parts[parts.count - 1].append(line)
            size += line.count + 1
        }
        var unsent = UserDefaults.standard.array(forKey: unsentKey) as? [[String]] ?? []
        for (index, part) in parts.enumerated() {
            unsent.append([title + (parts.count > 1 ? ", część \(index + 1) z \(parts.count)" : ""), "\(header)\n\n```\n\(part.joined(separator: "\n"))\n```"])
        }
        UserDefaults.standard.set(Array(unsent.suffix(20)), forKey: unsentKey)
        return await flush()
    }

    @MainActor private static var isFlushing = false

    @MainActor @discardableResult
    static func flush() async -> Bool {
        guard token != nil, !isFlushing else { return false }
        // Dwa wysyłania naraz dodałyby to samo zgłoszenie dwa razy i zgubiły następne.
        isFlushing = true
        defer { isFlushing = false }
        while let next = (UserDefaults.standard.array(forKey: unsentKey) as? [[String]])?.first, next.count == 2 {
            guard let body = try? JSONEncoder().encode(["title": next[0], "body": next[1]]),
                  await request("/issues", body: body, expecting: 201) != nil else { return false }
            let left = (UserDefaults.standard.array(forKey: unsentKey) as? [[String]] ?? []).dropFirst()
            UserDefaults.standard.set(Array(left), forKey: unsentKey)
        }
        return true
    }

    private static func request(_ path: String, accept: String = "application/vnd.github+json", body: Data? = nil, expecting: Int) async -> Data? {
        guard let url = URL(string: api + path) else { return nil }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.setValue(accept, forHTTPHeaderField: "Accept")
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        if let body {
            request.httpMethod = "POST"
            request.httpBody = body
        }
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == expecting else { return nil }
        return data
    }
}

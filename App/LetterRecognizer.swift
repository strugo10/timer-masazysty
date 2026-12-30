import Foundation

/// Rozpoznaje literę, cyfrę albo znak napisany palcem. Porównuje punkty i kierunki kresek z wzorami.
/// Kolejność i kierunek kresek nie mają znaczenia. Polskich liter jeszcze nie zna.
enum LetterRecognizer {
    struct Match: Equatable {
        let letter: Character
        /// Mniej znaczy lepiej: zero to kształt identyczny ze wzorem.
        let distance: Double
    }

    enum Kind: String, CaseIterable {
        case letters, digits, symbols

        var characters: [Character] {
            switch self {
            case .letters: LetterRecognizer.letters
            case .digits: LetterRecognizer.digits
            case .symbols: LetterRecognizer.symbols.map(\.character)
            }
        }

        /// Przy podobnym wyniku litera wygrywa z cyfrą, a cyfra ze znakiem.
        fileprivate var handicap: Double { self == .letters ? 0 : self == .digits ? 0.05 : 0.08 }
    }

    struct Result: Equatable {
        /// Od najbardziej podobnej, każda litera raz.
        let matches: [Match]

        var letter: Character? { matches.first.flatMap { $0.distance <= LetterRecognizer.limit ? $0.letter : nil } }
        /// Druga litera, gdy jest prawie tak samo podobna.
        var second: Character? {
            guard letter != nil, matches.count > 1, matches[1].distance < matches[0].distance * 1.12 else { return nil }
            return matches[1].letter
        }
    }

    static let letters = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ")
    static let digits = Array("0123456789")
    static let symbols: [(character: Character, name: String)] = [
        (".", "kropka"), (",", "przecinek"), ("?", "znak zapytania"), ("!", "wykrzyknik"), (":", "dwukropek"), (";", "średnik"),
        ("-", "minus"), ("+", "plus"), ("=", "równa się"), ("<", "mniejsze"), (">", "większe"), ("«", "podwójne mniejsze"), ("»", "podwójne większe"),
        ("/", "ukośnik"), ("\\", "ukośnik wsteczny"), ("(", "nawias otwierający"), (")", "nawias zamykający"),
        ("*", "gwiazdka"), ("#", "krzyżyk"), ("@", "małpa"), ("%", "procent"), ("\"", "cudzysłów")
    ]
    static let all = Kind.allCases.flatMap(\.characters)

    static func kind(_ character: Character) -> Kind? { Kind.allCases.first { $0.characters.contains(character) } }

    /// Kształt mniej podobny do każdego wzoru nie jest literą.
    static let limit = 0.55
    /// Krótsza kreska to przypadkowe dotknięcie.
    static let smallest = 40.0

    /// Przecinek to krótka kreska w dół i w lewo. Dłuższa jest ukośnikiem.
    static let longestComma = 120.0

    /// Litery z imieniem, bo same brzmią w mowie podobnie, a znaki pełną nazwą.
    static func spoken(_ letter: Character) -> String {
        if let symbol = symbols.first(where: { $0.character == letter }) { return symbol.name }
        if digits.contains(letter) { return "cyfra \(letter)" }
        guard let index = letters.firstIndex(of: letter), !names[index].isEmpty else { return String(letter) }
        return "\(letter) jak \(names[index])"
    }

    private static let names = ["Adam", "Barbara", "Celina", "Dorota", "Ewa", "Franciszek", "Grażyna", "Henryk", "Irena", "Jadwiga", "Karol", "Leon",
                                "Maria", "Natalia", "Olga", "Paweł", "", "Roman", "Stanisław", "Tadeusz", "Urszula", "", "Wanda", "", "", "Zygmunt"]

    /// `kinds`: czego szukać. `preferred`: znaki z przypisaną czynnością, wygrywają przy podobnym wyniku.
    /// `own`: próby pisma użytkownika, których nauczyła się aplikacja.
    static func recognize(_ strokes: [[CGPoint]], kinds: [Kind] = [.letters], preferred: Set<Character> = [], own: [Character: [[[CGPoint]]]] = [:]) -> Result {
        if kinds.contains(.symbols), let mark = mark(strokes) { return Result(matches: [Match(letter: mark, distance: 0)]) }
        guard let shape = Shape(strokes) else { return Result(matches: []) }
        var best: [Character: Double] = [:]
        for kind in kinds {
            // Gdy szuka tylko jednego rodzaju, nie ma z czym go mylić.
            let handicap = kinds.count > 1 ? kind.handicap : 0
            for template in templates[kind] ?? [] {
                best[template.letter] = min(best[template.letter] ?? .infinity, shape.distance(to: template.shape) + handicap)
            }
            for character in kind.characters {
                for example in own[character] ?? [] {
                    if let learned = Shape(example) { best[character] = min(best[character] ?? .infinity, shape.distance(to: learned) + handicap) }
                }
            }
        }
        // Kropkę i przecinek odróżnia tylko wielkość.
        best["."] = nil
        best[","] = nil
        // Kropka pod kreską albo nad nią jest w kształcie za mała, żeby sama zdecydowała.
        let dot = dot(strokes)
        for (character, place) in dotted where place != dot { best[character] = nil }
        if dot != nil { for symbol in symbols where dotted[symbol.character] == nil && symbol.character != "%" { best[symbol.character] = nil } }
        var matches = best.map { Match(letter: $0.key, distance: $0.value) }.sorted { ($0.distance, $0.letter) < ($1.distance, $1.letter) }
        if let first = matches.first, !preferred.contains(first.letter), first.distance <= limit,
           let place = matches.firstIndex(where: { preferred.contains($0.letter) && $0.distance <= min(limit, first.distance * 1.25 + 0.09) }) {
            matches.insert(matches.remove(at: place), at: 0)
        }
        return Result(matches: matches)
    }

    static func size(_ strokes: [[CGPoint]]) -> (width: Double, height: Double) {
        let points = strokes.flatMap { $0 }, xs = points.map { Double($0.x) }, ys = points.map { Double($0.y) }
        guard let left = xs.min(), let right = xs.max(), let top = ys.min(), let bottom = ys.max() else { return (0, 0) }
        return (right - left, bottom - top)
    }

    private enum Dot { case above, below }
    private static let dotted: [Character: Dot] = ["?": .below, "!": .below, ";": .above]

    /// Gdzie jest kropka w znaku z dwóch kresek.
    private static func dot(_ strokes: [[CGPoint]]) -> Dot? {
        guard strokes.count == 2 else { return nil }
        let sizes = strokes.map { max(size([$0]).width, size([$0]).height) }, small = sizes[0] < sizes[1] ? 0 : 1
        guard sizes[small] < 30, sizes[small] < sizes[1 - small] * 0.25, let point = strokes[small].first,
              let top = strokes[1 - small].map(\.y).min(), let bottom = strokes[1 - small].map(\.y).max() else { return nil }
        return point.y > (top + bottom) / 2 ? .below : .above
    }

    /// Dotknięcie to kropka, dwa jedno nad drugim to dwukropek, a krótka kreska w dół i w lewo to przecinek.
    private static func mark(_ strokes: [[CGPoint]]) -> Character? {
        if strokes.count == 2, strokes.allSatisfy({ max(size([$0]).width, size([$0]).height) < 30 }) {
            let whole = size(strokes)
            return whole.height >= smallest && whole.height > whole.width * 1.5 ? ":" : nil
        }
        guard strokes.count == 1, let first = strokes[0].first, let last = strokes[0].last else { return nil }
        let (width, height) = size(strokes)
        if max(width, height) < smallest { return "." }
        return max(width, height) <= longestComma && last.y - first.y > height * 0.8 && first.x - last.x > height * 0.15 ? "," : nil
    }

    /// Kreski do logu: punkty w skali 0-99, bez położenia na ekranie.
    static func log(_ strokes: [[CGPoint]]) -> String {
        let all = strokes.flatMap { $0 }
        guard let first = all.first else { return "" }
        var low = first, high = first
        for point in all {
            low = CGPoint(x: min(low.x, point.x), y: min(low.y, point.y))
            high = CGPoint(x: max(high.x, point.x), y: max(high.y, point.y))
        }
        let scale = 99 / max(1, max(high.x - low.x, high.y - low.y))
        return strokes.map { stroke in
            let step = max(1, stroke.count / 16)
            var points = stride(from: 0, to: stroke.count, by: step).map { stroke[$0] }
            if let last = stroke.last { points.append(last) }
            return points.map { "\(Int(($0.x - low.x) * scale)),\(Int(($0.y - low.y) * scale))" }.joined(separator: " ")
        }.joined(separator: "|")
    }

    /// Kreski zapisane przez `log`.
    static func read(_ text: String) -> [[CGPoint]] { strokes(text) }

    // MARK: Porównywanie

    private struct Sample { let x, y, cosine, sine: Double }

    private struct Shape {
        static let count = 48
        /// Wąskie i niskie kształty nie są rozciągane do kwadratu.
        static let narrowest = 0.48
        let samples: [Sample]
        let proportion: Double

        init?(_ strokes: [[CGPoint]]) {
            let lines = strokes.filter { !$0.isEmpty }.map { $0.map { (x: Double($0.x), y: Double($0.y)) } }
            let all = lines.flatMap { $0 }
            guard !all.isEmpty else { return nil }
            let xs = all.map(\.x), ys = all.map(\.y)
            let left = xs.min()!, right = xs.max()!, top = ys.min()!, bottom = ys.max()!
            let width = max(1e-6, right - left), height = max(1e-6, bottom - top)
            let scaleX = 1 / max(width, height * Self.narrowest), scaleY = 1 / max(height, width * Self.narrowest)
            proportion = Foundation.log(min(8.3, max(0.12, width / height)))
            let moved = lines.map { $0.map { (x: ($0.x - (left + right) / 2) * scaleX, y: ($0.y - (top + bottom) / 2) * scaleY) } }
            let lengths = moved.map { line in zip(line, line.dropFirst()).reduce(0.0) { $0 + hypot($1.1.x - $1.0.x, $1.1.y - $1.0.y) } }
            let total = max(1e-9, lengths.reduce(0, +))
            var result: [Sample] = []
            for (line, length) in zip(moved, lengths) {
                // Kropka nad i albo j.
                guard length > 1e-6 else { result.append(Sample(x: line[0].x, y: line[0].y, cosine: 1, sine: 0)); continue }
                var marks = [0.0]
                for index in 1..<line.count { marks.append(marks[index - 1] + hypot(line[index].x - line[index - 1].x, line[index].y - line[index - 1].y)) }
                func point(_ mark: Double) -> (x: Double, y: Double) {
                    let mark = min(length, max(0, mark))
                    let next = max(1, marks.firstIndex { $0 >= mark } ?? line.count - 1)
                    let gap = marks[next] - marks[next - 1], part = gap > 0 ? (mark - marks[next - 1]) / gap : 0
                    return (line[next - 1].x + (line[next].x - line[next - 1].x) * part, line[next - 1].y + (line[next].y - line[next - 1].y) * part)
                }
                let count = max(2, Int((Double(Self.count) * length / total).rounded())), step = length / Double(count)
                for index in 0..<count {
                    let mark = (Double(index) + 0.5) * step
                    let here = point(mark), before = point(mark - step * 0.9), after = point(mark + step * 0.9)
                    let x = after.x - before.x, y = after.y - before.y, size = max(1e-9, hypot(x, y))
                    result.append(Sample(x: here.x, y: here.y, cosine: x / size, sine: y / size))
                }
            }
            samples = result
        }

        /// Każdy punkt szuka najbliższego w drugim kształcie, z uwzględnieniem kierunku kreski.
        func distance(to other: Shape) -> Double {
            var mine = [Double](repeating: .infinity, count: samples.count), theirs = [Double](repeating: .infinity, count: other.samples.count)
            for (i, a) in samples.enumerated() {
                for (j, b) in other.samples.enumerated() {
                    let x = a.x - b.x, y = a.y - b.y
                    let cost = (x * x + y * y).squareRoot() + 0.3 * abs(a.sine * b.cosine - a.cosine * b.sine)
                    if cost < mine[i] { mine[i] = cost }
                    if cost < theirs[j] { theirs[j] = cost }
                }
            }
            // Najgorsze punkty liczą się dodatkowo, bo jedna brakująca kreska zmienia literę.
            func score(_ list: [Double]) -> Double {
                let worst = list.sorted(by: >).prefix(6)
                return 0.5 * list.reduce(0, +) / Double(list.count) + 0.25 * worst.reduce(0, +) / Double(worst.count)
            }
            return score(mine) + score(theirs) + 0.1 * abs(proportion - other.proportion)
        }
    }

    // MARK: Wzory

    /// Wzory liter są też w wersji pochylonej w prawo, bo tak pisze większość ludzi.
    private static let templates: [Kind: [(letter: Character, shape: Shape)]] = Dictionary(uniqueKeysWithValues: Kind.allCases.map { kind in
        var all = samples(kind)
        if kind == .letters {
            all += all.map { ($0.letter, $0.strokes.map { $0.map { CGPoint(x: $0.x - 0.2 * ($0.y - 50), y: $0.y) } }) }
            all += parse(written)
        }
        return (kind, all.compactMap { sample in Shape(sample.strokes).map { (sample.letter, $0) } })
    })

    /// Wzory jako kreski, do testów.
    static func samples(_ kind: Kind) -> [(letter: Character, strokes: [[CGPoint]])] {
        parse(kind == .letters ? patterns : kind == .digits ? digitPatterns : symbolPatterns)
    }

    private static func parse(_ text: String) -> [(letter: Character, strokes: [[CGPoint]])] {
        text.split(separator: "\n").map { ($0.first!, strokes(String($0.dropFirst(2)))) }
    }

    /// Punkty „x,y”, a łuk to „@środek x,środek y,promień x,promień y,od,do” w stopniach, od prawej strony przez dół.
    private static func strokes(_ text: String) -> [[CGPoint]] {
        text.split(separator: "|").map { stroke in
            stroke.split(separator: " ").flatMap { item -> [CGPoint] in
                guard item.first == "@" else {
                    let numbers = item.split(separator: ",").compactMap { Double($0) }
                    return [CGPoint(x: numbers[0], y: numbers[1])]
                }
                let arc = item.dropFirst().split(separator: ",").compactMap { Double($0) }
                let count = max(4, Int(abs(arc[5] - arc[4]) / 12))
                return (0...count).map { index in
                    let angle = (arc[4] + (arc[5] - arc[4]) * Double(index) / Double(count)) * .pi / 180
                    return CGPoint(x: arc[0] + arc[2] * cos(angle), y: arc[1] + arc[3] * sin(angle))
                }
            }
        }
    }

    private static let patterns = """
        A 0,100 50,0 100,100|20,62 80,62
        A 0,100 50,0 100,100
        A @40,62,40,38,0,360|82,20 82,88 100,100
        B 0,0 0,100|0,0 40,0 @40,24,45,24,-90,90 0,48|0,48 45,48 @45,74,50,26,-90,90 0,100
        B 0,0 0,100|@35,72,35,28,0,360
        C @55,50,55,50,-45,-315
        D 0,0 0,100|0,0 30,0 @30,50,65,50,-90,90 0,100
        D @40,68,40,32,0,360|80,0 80,100
        E 80,0 0,0 0,100 80,100|0,48 65,48
        E 10,50 90,50 @50,50,42,45,0,-315
        E @50,25,45,25,-40,-270 @50,75,50,25,-90,-320
        F 80,0 0,0 0,100|0,45 60,45
        F @60,20,28,20,-20,-180 32,100|5,42 65,42
        G @50,50,50,50,-40,-360 60,52
        G @50,50,50,50,-40,-330 100,55 60,55 100,55 100,100
        G @45,30,40,30,0,360|85,0 85,75 @50,75,35,25,0,170
        H 0,0 0,100|90,0 90,100|0,50 90,50
        H 0,0 0,100|@38,65,38,25,-180,0 76,100
        I 50,0 50,100
        I 50,30 50,100|50,0 50,4
        J 70,0 70,70 @38,70,32,30,0,170
        J 70,30 70,78 @45,78,25,22,0,170|70,3 70,7
        K 0,0 0,100|80,0 0,55|22,42 85,100
        K 0,0 0,100|60,35 0,68|18,58 65,100
        L 0,0 0,100 70,100
        M 0,100 0,0 50,65 100,0 100,100
        M 0,100 18,0 50,75 82,0 100,100
        M 0,0 0,100|@25,30,25,30,-180,0 50,100|@75,30,25,30,-180,0 100,100
        N 0,100 0,0 90,100 90,0
        N 0,0 0,100|@42,42,42,42,-180,0 84,100
        O @50,50,50,50,0,360
        P 0,0 0,100|0,0 40,0 @40,28,42,28,-90,90 0,56
        P 0,0 0,100|@38,28,38,28,0,360
        Q @48,48,48,48,0,360|60,65 100,105
        Q @40,30,40,30,0,360|80,0 80,100
        Q @40,30,40,30,0,360|80,0 80,100 100,85
        R 0,0 0,100|0,0 40,0 @40,26,42,26,-90,90 0,52|35,52 85,100
        R 0,0 0,100|@45,35,45,35,-180,-40
        S @50,25,42,25,-35,-270 @50,75,45,25,-90,150
        T 0,0 100,0|50,0 50,100
        T 45,0 45,100|10,30 80,30
        T 45,0 45,85 @62,85,17,15,180,60|10,30 80,30
        U 0,0 0,55 @42,55,42,45,180,0 84,0
        U 0,0 0,55 @42,55,42,45,180,0 84,0 84,100
        V 0,0 50,100 100,0
        W 0,0 25,100 50,25 75,100 100,0
        W @25,50,25,50,180,0|@75,50,25,50,180,0
        X 0,0 90,100|90,0 0,100
        Y 0,0 45,50 90,0|45,50 45,100
        Y 0,0 45,55|90,0 20,100
        Z 0,0 90,0 0,100 90,100
        """

    /// Prawdziwe próby pisma z wersji 5.6, wybrane tak, żeby jak najlepiej odróżniały litery, zwłaszcza B, D, G i N.
    private static let written = """
        A 0,99 1,74 5,54 13,34 30,10 45,0 53,1 57,13 60,60 59,71 56,73|1,64 8,57 19,52 41,47 62,47 69,44
        A 2,99 4,69 12,43 25,20 35,8 47,0 50,0 51,34 61,65|0,68 17,60 49,55 57,47
        A 0,99 19,10 26,0 30,2 32,23 32,72|5,43 40,45 49,40
        B 12,98 10,78 14,45 27,15 42,1 51,1 59,14 60,27 37,42 23,45 39,42 57,46 56,56 41,73 25,84 0,83 1,80
        B 14,13 10,51 0,97 3,99 16,98 34,89 54,64 44,50 17,49 18,47 50,35 61,15 54,3 37,0 13,6 3,18
        B 20,13 25,60|0,21 12,6 31,0 44,3 54,11 62,25 61,40 51,48 29,48 48,47 65,52 71,64 61,82 37,97 7,98
        B 3,0 4,93 8,97 17,99 31,94 47,81 47,70 33,65 15,66 1,76 0,79
        D 30,10 29,29 17,99 41,98 55,91 66,73 72,46 74,19 68,4 50,0 27,3 8,16 0,25 0,30
        D 28,0 38,81 31,96 7,98 0,93 1,83 8,72 18,68 28,68 36,71
        F 0,99 23,29 29,1 71,0|20,49 49,40 59,35 68,25
        G 71,29 74,10 51,1 34,3 11,35 0,92 7,98 36,86 50,71 44,65 30,63 19,66 49,65
        G 67,33 62,14 50,3 37,0 28,3 4,45 0,70 2,89 22,99 39,94 48,83 40,77 94,93
        H 22,0 12,12 6,33 2,70 9,86|58,10 64,13 56,50 53,99|0,69 20,58 51,49 63,48
        H 95,3 88,0 77,9 76,13 76,55 79,78 86,99|0,74 46,65 73,57 92,48
        H 23,5 18,34 18,61 21,80 26,80|86,0 80,19 80,41 87,76|0,66 22,56 88,38 99,37
        K 11,0 7,20 6,84 6,92 10,98|70,26 65,37 49,49 35,56 26,56 17,60 0,74 39,80 56,87 64,87 65,83
        M 0,99 6,73 31,12 37,3 46,0 49,23 39,54 42,62 83,16 86,18 80,72 88,70
        M 2,99 0,43 2,20 9,5 17,0 22,1 27,34 27,74 30,81 47,12
        N 0,98 1,87 30,35 49,7 55,1 61,0 67,4 72,19 71,44 63,80 58,90
        N 0,92 1,84 12,60 33,30 59,0 42,75 98,3
        N 0,99 1,78 24,9 32,80 35,84 48,67 78,18 82,10 83,0
        N 0,99 5,95 5,97 2,97 2,90 38,15 40,5 50,71 49,87 67,29 80,0
        N 8,98 2,51 0,0 58,74 61,56 71,24 78,2 81,1
        O 79,32 59,17 47,13 21,31 4,51 0,71 2,88 11,98 35,95 56,81 68,60 78,5 75,1 67,0
        R 0,99 0,71 12,31 30,0 39,0 49,7 52,18 45,35 30,44 7,50 25,82 33,92 38,95 41,93
        T 17,99 16,90 19,75 26,58 41,0|0,27 3,23 26,12 80,5
        W 0,29 2,61 20,97 32,89 52,60 66,25 56,65 58,82 67,77 83,34 99,0
        V 0,0 16,64 20,98 30,77 57,6
        V 0,1 4,48 25,95 28,97 38,49 48,5 52,0
        J 56,0 56,68 54,81 42,98 26,97 4,86 0,75 8,66
        J 41,0 37,46 40,85 26,98 8,96 0,77 4,67
        W 0,0 5,2 17,30 49,82 51,83 56,69 61,44 62,54 72,84 76,79 87,47 99,3
        Y 3,0 0,29 5,30 34,7 21,38 4,98
        Z 5,2 68,0 85,3 87,12 71,32 11,87 1,99 79,83 89,83
        """

    private static let digitPatterns = """
        0 @50,50,35,50,0,360
        1 10,25 45,0 45,100
        1 40,0 40,100
        2 @45,28,38,28,-170,30 5,100 85,100
        2 @45,28,38,28,-160,40 @15,90,12,10,-60,-300 85,100
        3 @42,25,35,25,-150,90 @42,74,42,26,-90,150
        3 5,0 75,0 40,40 @40,68,38,32,-90,140
        4 60,0 5,65 90,65|62,35 62,100
        4 10,0 5,50 75,50|70,0 70,100
        4 65,100 65,0 0,70 95,70
        5 80,0 15,0 10,45 @42,68,40,32,-130,140
        5 15,0 10,45 @42,68,40,32,-130,140|15,0 80,0
        6 70,0 40,15 12,45 @45,70,38,30,180,-180
        6 45,0 10,60 @40,72,32,28,180,-160
        7 0,0 75,0 25,100
        7 0,0 75,0 25,100|20,50 70,50
        8 @45,25,32,25,0,360|@45,75,40,25,0,360
        8 @45,25,32,25,-20,-270 @45,75,40,25,-90,270 72,20
        8 72,12 @45,25,32,25,-40,-250 82,75 @45,75,38,25,0,180 75,15
        9 @42,30,36,30,0,-360 74,60 66,100
        9 @42,30,36,30,0,-360 76,70 @42,72,34,28,0,130
        """

    private static let symbolPatterns = """
        ? @42,28,36,28,-180,60 45,60 45,72|45,97 45,100
        ? @42,28,36,28,-150,80 42,72|42,97 42,100
        ! 50,0 50,68|50,97 50,100
        : 50,0 50,3|50,97 50,100
        ; 45,0 45,3|48,55 45,78 25,100
        - 0,50 100,50
        + 0,50 100,50|50,0 50,100
        = 0,0 100,0|0,45 100,45
        < 80,0 0,50 80,100
        > 0,0 80,50 0,100
        « 45,0 0,50 45,100|95,0 50,50 95,100
        » 0,0 45,50 0,100|50,0 95,50 50,100
        / 60,0 0,100
        \\ 0,0 60,100
        ( @60,50,45,55,-120,-240
        ) @0,50,45,55,-60,60
        * 50,0 50,100|7,25 93,75|93,25 7,75
        * 0,50 100,50|20,5 80,95|80,5 20,95
        # 32,0 22,100|78,0 68,100|0,33 98,33|0,68 98,68
        @ @50,50,16,18,0,-360 66,50 @82,50,16,14,180,0 @50,50,48,50,0,-310
        % @20,20,18,18,0,360|@80,80,18,18,0,360|85,0 15,100
        " 30,0 28,40|65,0 63,40
        """
}

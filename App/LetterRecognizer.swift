import Foundation

/// Rozpoznaje literę napisaną palcem. Porównuje jej punkty i kierunki kresek z wzorami dużych i małych liter.
/// Kolejność i kierunek kresek nie mają znaczenia. Polskich znaków jeszcze nie zna.
enum LetterRecognizer {
    struct Match: Equatable {
        let letter: Character
        /// Mniej znaczy lepiej: zero to kształt identyczny ze wzorem.
        let distance: Double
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
    /// Kształt mniej podobny do każdego wzoru nie jest literą.
    static let limit = 0.42
    /// Krótsza kreska to przypadkowe dotknięcie.
    static let smallest = 40.0

    /// Nazwa z imieniem, bo same litery brzmią w mowie podobnie.
    static func spoken(_ letter: Character) -> String {
        guard let index = letters.firstIndex(of: letter), !names[index].isEmpty else { return String(letter) }
        return "\(letter) jak \(names[index])"
    }

    private static let names = ["Adam", "Barbara", "Celina", "Dorota", "Ewa", "Franciszek", "Grażyna", "Henryk", "Irena", "Jadwiga", "Karol", "Leon",
                                "Maria", "Natalia", "Olga", "Paweł", "", "Roman", "Stanisław", "Tadeusz", "Urszula", "", "Wanda", "", "", "Zygmunt"]

    static func recognize(_ strokes: [[CGPoint]]) -> Result {
        guard let shape = Shape(strokes) else { return Result(matches: []) }
        var best: [Character: Double] = [:]
        for template in templates { best[template.letter] = min(best[template.letter] ?? .infinity, shape.distance(to: template.shape)) }
        return Result(matches: best.map { Match(letter: $0.key, distance: $0.value) }.sorted { ($0.distance, $0.letter) < ($1.distance, $1.letter) })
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
            proportion = Foundation.log(max(0.12, width / height))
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

    private static let templates: [(letter: Character, shape: Shape)] = patterns.split(separator: "\n").compactMap { line in
        guard let letter = line.first, let shape = Shape(strokes(String(line.dropFirst(2)))) else { return nil }
        return (letter, shape)
    }

    /// Wszystkie wzory jako kreski, do testów.
    static var samples: [(letter: Character, strokes: [[CGPoint]])] {
        patterns.split(separator: "\n").map { ($0.first!, strokes(String($0.dropFirst(2)))) }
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
}

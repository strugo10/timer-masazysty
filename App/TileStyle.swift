import Foundation

/// Jak timer pokazuje upływ czasu.
enum TileStyle: String, CaseIterable, Codable {
    case block, ring, hourglass, candle, disk, moon, sunset, tree, water

    var name: String {
        switch self {
        case .block: "Prostokąt zmieniający kolor"
        case .ring: "Planeta z księżycem"
        case .hourglass: "Klepsydra"
        case .candle: "Świeca"
        case .disk: "Zaćmienie Słońca przez Ziemię"
        case .moon: "Fazy Księżyca"
        case .sunset: "Zachód słońca nad morzem"
        case .tree: "Drzewo gubiące liście"
        case .water: "Szklanka wody"
        }
    }

    /// Trzy pierwsze timery mają różne rysunki, dalej są prostokąty.
    static func standard(_ index: Int) -> TileStyle {
        let first: [TileStyle] = [.ring, .hourglass, .candle]
        return first.indices.contains(index) ? first[index] : .block
    }

    // MARK: Klepsydra

    /// Szerokość bańki od pokrywy (0) do szyjki (1), jako część największej.
    static func bulb(_ place: Double) -> Double {
        let body = pow(max(0, 1 - pow(place, 2.5)), 0.8)
        return 0.045 + 0.955 * body * (0.8 + 0.2 * sin(min(place / 0.4, 1) * .pi / 2))
    }

    private static let slices = 200
    /// Objętość kolejnych plasterków bańki. Na początku u góry zostaje trochę pustego miejsca.
    private static let volumes = (0..<slices).map { pow(bulb((Double($0) + 0.5) / Double(slices)), 2) }
    private static let sand = volumes[(slices * 16 / 100)...].reduce(0, +)

    /// Gdzie kończy się piasek w górnej bańce, od pokrywy (0) do szyjki (1), gdy została taka jego część.
    static func topLevel(_ left: Double) -> Double {
        var sum = 0.0
        for index in volumes.indices.reversed() {
            sum += volumes[index]
            if sum >= sand * left { return left <= 0 ? 1 : Double(index) / Double(slices) }
        }
        return 0
    }

    /// Wysokość piasku w dolnej bańce, od dna (0) do szyjki (1).
    static func bottomLevel(_ fallen: Double) -> Double {
        var sum = 0.0
        for index in volumes.indices {
            if sum >= sand * fallen { return Double(index) / Double(slices) }
            sum += volumes[index]
        }
        return 1
    }

    // MARK: Zaćmienie

    /// Odległość środków dwóch równych kół, w promieniach, przy której zasłonięta jest taka część koła.
    static func eclipseDistance(_ covered: Double) -> Double {
        guard covered > 0 else { return 2.12 }
        var low = 0.0, high = 2.0
        for _ in 0..<30 {
            let middle = (low + high) / 2
            let part = (2 * acos(middle / 2) - middle / 2 * (4 - middle * middle).squareRoot()) / .pi
            if part > covered { low = middle } else { high = middle }
        }
        return high
    }
}

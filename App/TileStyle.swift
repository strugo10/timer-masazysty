import Foundation

/// Jak timer pokazuje upływ czasu.
enum TileStyle: String, CaseIterable, Codable {
    case block, ring, hourglass, candle, disk, water

    var name: String {
        switch self {
        case .block: "Prostokąt zmieniający kolor"
        case .ring: "Pierścień"
        case .hourglass: "Klepsydra"
        case .candle: "Świeca"
        case .disk: "Znikająca tarcza"
        case .water: "Naczynie z wodą"
        }
    }

    /// Na ekranie głównym trzy różne, dalej prostokąty.
    static func standard(_ index: Int) -> TileStyle {
        let first: [TileStyle] = [.ring, .hourglass, .candle]
        return first.indices.contains(index) ? first[index] : .block
    }

    /// Poziom piasku w górnej i dolnej części klepsydry, od 0 do 1. Naczynia zwężają się, więc nie jest to sam czas.
    static func sand(_ progress: Double) -> (top: Double, bottom: Double) {
        let done = min(1, max(0, progress))
        return ((1 - done).squareRoot(), 1 - (1 - done).squareRoot())
    }
}

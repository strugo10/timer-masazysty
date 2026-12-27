import SwiftUI

extension Color {
    init(_ rgb: [Double]) { self.init(red: rgb[0], green: rgb[1], blue: rgb[2]) }

    /// Czarny albo biały, zależnie od tła.
    static func text(on rgb: [Double]) -> Color { TileColor.needsBlackText(on: rgb) ? .black : .white }
}

/// Kolory całej aplikacji. Ciemne są podstawą, bo rysunki mają czarne tło.
enum Appearance: String, CaseIterable {
    case dark, light, system

    static let key = "appearance"
    static var current: Appearance { UserDefaults.standard.string(forKey: key).flatMap { Appearance(rawValue: $0) } ?? .dark }

    var name: String {
        switch self {
        case .dark: "Ciemne"
        case .light: "Jasne"
        case .system: "Takie jak w iPhonie"
        }
    }

    var scheme: ColorScheme? {
        switch self {
        case .dark: .dark
        case .light: .light
        case .system: nil
        }
    }

    /// Dla osobnych okien, których nie obejmuje ustawienie SwiftUI.
    var style: UIUserInterfaceStyle {
        switch self {
        case .dark: .dark
        case .light: .light
        case .system: .unspecified
        }
    }
}

/// Skąd dokąd przesuwa się odwrócony kolor.
enum ProgressDirection: String, CaseIterable {
    case down, right

    static let key = "progressDirection"

    var name: String {
        switch self {
        case .down: "Od góry do dołu"
        case .right: "Od lewej do prawej"
        }
    }
}

/// Ramka trwającego timera lub stopera.
struct ActiveBorder: View {
    let color: TileColor

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 20).strokeBorder(Color.primary, lineWidth: 4)
            RoundedRectangle(cornerRadius: 16).inset(by: 4).strokeBorder(Color(color.rgb), lineWidth: 3)
        }
    }
}

/// Kafelek, który z upływem czasu zmienia kolory na odwrotne.
struct TimerTile<Content: View>: View {
    let color: TileColor
    /// Jaka część czasu minęła. Brak oznacza, że timer nie trwa.
    let progress: Double?
    var isActive = false
    var isSelected = false
    var forced: ProgressDirection?
    @ViewBuilder let content: () -> Content
    @AppStorage(ProgressDirection.key) private var chosen = ProgressDirection.down

    private var direction: ProgressDirection { forced ?? chosen }

    var body: some View {
        ZStack {
            layer(color.rgb)
            if let progress {
                let part = min(1, max(0, progress))
                layer(color.inverse)
                    .mask(alignment: .topLeading) {
                        GeometryReader { area in
                            Rectangle().frame(width: area.size.width * (direction == .right ? part : 1),
                                              height: area.size.height * (direction == .down ? part : 1))
                        }
                    }
            }
        }
        .overlay {
            if progress != nil || isActive {
                ActiveBorder(color: color)
            } else {
                // Cienka ramka, bo biały i czarny zlewają się z tłem ekranu.
                RoundedRectangle(cornerRadius: 20).strokeBorder(Color.primary.opacity(0.5), lineWidth: 1)
                if isSelected { RoundedRectangle(cornerRadius: 20).inset(by: 5).strokeBorder(Color.text(on: color.rgb), lineWidth: 5) }
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: 20))
    }

    private func layer(_ rgb: [Double]) -> some View {
        content()
            .padding(8)
            .foregroundStyle(Color.text(on: rgb))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(rgb), in: RoundedRectangle(cornerRadius: 20))
    }
}

/// Wybór koloru. Kolory innych przycisków wypadają z listy.
struct ColorRow: View {
    @EnvironmentObject private var store: TimerStore
    @EnvironmentObject private var stopwatches: StopwatchStore
    @Binding var color: TileColor

    var body: some View {
        ChoiceRow(title: "Kolor", options: TileColor.free(own: color, used: store.colors + stopwatches.colors), selection: $color,
                  hint: "Na liście są tylko wolne kolory") { $0.name }
    }
}

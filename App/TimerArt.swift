import SwiftUI

/// Przycisk timera w wybranym wyglądzie.
struct TimerFace<Content: View>: View {
    let style: TileStyle
    let color: TileColor
    let progress: Double?
    var isSelected = false
    /// Podyktowany timer jest zawsze paskiem od lewej do prawej.
    var direction: ProgressDirection?
    /// Zmienia się co sekundę, gdy timer trwa, i porusza płomieniem oraz liśćmi.
    var tick = 0
    @ViewBuilder let content: () -> Content

    var body: some View {
        switch style {
        case .block:
            TimerTile(color: color, progress: progress, isSelected: isSelected, forced: direction, content: content)
        case .ring:
            TimerArt(style: style, color: color, progress: progress, tick: tick)
                .overlay {
                    GeometryReader { area in
                        // Kwadrat wpisany w planetę, a na wąskim przycisku trochę większy, żeby napis był czytelny.
                        let room = min(area.size.width, area.size.height), side = room * (room < 150 ? 0.62 : 0.5)
                        content()
                            .foregroundStyle(Color.text(on: color.onBlack))
                            .frame(width: side, height: side)
                            .position(x: area.size.width / 2, y: area.size.height / 2)
                    }
                }
                .modifier(Card(color: color, isSelected: isSelected && progress == nil, isPicture: true))
        default:
            VStack(spacing: 4) {
                TimerArt(style: style, color: color, progress: progress, tick: tick)
                    .padding(4)
                    .background(Color.black, in: RoundedRectangle(cornerRadius: 12))
                    // Inteligentna inwersja zostawia rysunek w naturalnych barwach, jak zdjęcie. Zwykła odwraca wszystko.
                    .accessibilityIgnoresInvertColors()
                content().foregroundStyle(Color.primary).fixedSize(horizontal: false, vertical: true)
                    // Miejsce na linię wyboru.
                    .padding(.horizontal, 8)
                    .padding(.bottom, 5)
            }
            .modifier(Card(color: color, isSelected: isSelected && progress == nil))
        }
    }
}

/// Karta w kolorze ekranu, z ramką w kolorze timera. Rysunek zajmujący całą kartę ma zawsze czarne tło.
private struct Card: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    let color: TileColor
    let isSelected: Bool
    var isPicture = false

    func body(content: Content) -> some View {
        content
            .padding(6)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(isPicture ? Color.black : Color(.systemBackground), in: RoundedRectangle(cornerRadius: 20))
            .accessibilityIgnoresInvertColors(isPicture)
            .overlay {
                RoundedRectangle(cornerRadius: 20).strokeBorder(Color(scheme == .dark ? color.onBlack : color.onWhite), lineWidth: 4)
                // Na czarnym rysunku linia wyboru też musi być widoczna.
                if isSelected {
                    RoundedRectangle(cornerRadius: 16).inset(by: 6).strokeBorder(isPicture ? Color.white : Color.primary, lineWidth: 3)
                        .accessibilityIgnoresInvertColors(isPicture)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 20))
    }
}

/// Rysunki z przyrody i kosmosu na czarnym tle. Proporcje dobrano na prototypach.
struct TimerArt: View {
    let style: TileStyle
    let color: TileColor
    let progress: Double?
    var tick = 0

    var body: some View {
        Canvas { context, size in
            let margin = min(size.width, size.height) * 0.03
            let width = size.width - margin * 2, height = size.height - margin * 2
            guard width > 10, height > 10 else { return }
            var inner = context
            inner.translateBy(x: margin, y: margin)
            let art = Artwork(paint: Painter(context: inner), width: width, height: height, done: min(1, max(0, progress ?? 0)),
                              isOn: progress != nil, color: color.onBlack, tick: tick)
            switch style {
            case .block: break
            case .ring: art.planet()
            case .hourglass: art.hourglass()
            case .candle: art.candle()
            case .disk: art.eclipse()
            case .moon: art.moon()
            case .sunset: art.sunset()
            case .tree: art.tree()
            case .water: art.water()
            }
        }
        .accessibilityHidden(true)
    }
}

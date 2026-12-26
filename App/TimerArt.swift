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
                        // Kwadrat wpisany w planetę.
                        let side = min(area.size.width, area.size.height) * 0.5
                        content()
                            .foregroundStyle(Color.text(on: color.onBlack))
                            .frame(width: side, height: side)
                            .position(x: area.size.width / 2, y: area.size.height / 2)
                    }
                }
                .modifier(BlackFrame(color: color, isSelected: isSelected && progress == nil))
        default:
            VStack(spacing: 4) {
                TimerArt(style: style, color: color, progress: progress, tick: tick)
                content().foregroundStyle(Color.white).fixedSize(horizontal: false, vertical: true)
            }
            .modifier(BlackFrame(color: color, isSelected: isSelected && progress == nil))
        }
    }
}

/// Czarne tło z ramką w kolorze timera, bo rysunki mają barwy naturalne.
private struct BlackFrame: ViewModifier {
    let color: TileColor
    let isSelected: Bool

    func body(content: Content) -> some View {
        content
            .padding(10)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.black, in: RoundedRectangle(cornerRadius: 20))
            .overlay {
                RoundedRectangle(cornerRadius: 20).strokeBorder(Color(color.onBlack), lineWidth: 4)
                if isSelected { RoundedRectangle(cornerRadius: 16).inset(by: 6).strokeBorder(Color.white, lineWidth: 3) }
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
            let scene = Scene(paint: Painter(context: inner), width: width, height: height, done: min(1, max(0, progress ?? 0)),
                              isOn: progress != nil, color: color.onBlack, tick: tick)
            switch style {
            case .block: break
            case .ring: scene.planet()
            case .hourglass: scene.hourglass()
            case .candle: scene.candle()
            case .disk: scene.eclipse()
            case .moon: scene.moon()
            case .sunset: scene.sunset()
            case .tree: scene.tree()
            case .water: scene.water()
            }
        }
        .accessibilityHidden(true)
    }
}

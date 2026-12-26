import SwiftUI

/// Przycisk timera w wybranym wyglądzie.
struct TimerFace<Content: View>: View {
    let style: TileStyle
    let color: TileColor
    let progress: Double?
    var isSelected = false
    /// Podyktowany timer jest zawsze paskiem od lewej do prawej.
    var direction: ProgressDirection?
    @ViewBuilder let content: () -> Content

    var body: some View {
        switch style {
        case .block:
            TimerTile(color: color, progress: progress, isSelected: isSelected, forced: direction, content: content)
        case .ring:
            TimerArt(style: style, color: color, progress: progress)
                .overlay {
                    GeometryReader { area in
                        // Kwadrat wpisany we wnętrze pierścienia.
                        let side = min(area.size.width, area.size.height) * 0.6
                        content()
                            .foregroundStyle(Color.text(on: color.onBlack))
                            .frame(width: side, height: side)
                            .position(x: area.size.width / 2, y: area.size.height / 2)
                    }
                }
                .modifier(Frame(isSelected: isSelected && progress == nil))
        default:
            VStack(spacing: 4) {
                TimerArt(style: style, color: color, progress: progress)
                content().foregroundStyle(Color.white).fixedSize(horizontal: false, vertical: true)
            }
            .modifier(Frame(isSelected: isSelected && progress == nil))
        }
    }

    private struct Frame: ViewModifier {
        let isSelected: Bool

        func body(content: Content) -> some View {
            content
                .padding(10)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.black, in: RoundedRectangle(cornerRadius: 20))
                .overlay {
                    // Na ciemnym ekranie czarne pole odcina od tła cienka ramka.
                    RoundedRectangle(cornerRadius: 20).strokeBorder(Color.primary.opacity(0.5), lineWidth: 1)
                    if isSelected { RoundedRectangle(cornerRadius: 20).inset(by: 3).strokeBorder(Color.white, lineWidth: 4) }
                }
                .contentShape(RoundedRectangle(cornerRadius: 20))
        }
    }
}

/// Rysunki na czarnym tle, z grubymi białymi konturami.
struct TimerArt: View {
    let style: TileStyle
    let color: TileColor
    let progress: Double?

    var body: some View {
        Canvas { context, size in
            let done = min(1, max(0, progress ?? 0))
            let line = max(3, min(size.width, size.height) * 0.025)
            let area = CGRect(origin: .zero, size: size).insetBy(dx: line, dy: line)
            guard area.width > 10, area.height > 10 else { return }
            switch style {
            case .block: break
            case .ring: ring(context, area, done, line)
            case .hourglass: hourglass(context, area, done, line)
            case .candle: candle(context, area, done, line)
            case .disk: disk(context, area, done, line)
            case .water: water(context, area, done, line)
            }
        }
        .accessibilityHidden(true)
    }

    private var main: GraphicsContext.Shading { .color(Color(color.onBlack)) }
    private var inverse: GraphicsContext.Shading { .color(Color(color.inverse)) }
    private var outline: GraphicsContext.Shading { .color(.white) }

    private func square(_ area: CGRect) -> CGRect {
        let side = min(area.width, area.height)
        return CGRect(x: area.midX - side / 2, y: area.midY - side / 2, width: side, height: side)
    }

    /// Koło, a przy brzegu obręcz: to, co zostało, ma kolor tekstu, a to, co minęło, kolor odwrotny.
    private func ring(_ context: GraphicsContext, _ area: CGRect, _ done: Double, _ line: Double) {
        let circle = square(area), width = circle.width * 0.1
        context.fill(Path(ellipseIn: circle), with: main)
        let radius = circle.width / 2 - width / 2 - line * 1.5, center = CGPoint(x: circle.midX, y: circle.midY)
        func arc(_ from: Double, _ to: Double) -> Path {
            var path = Path()
            path.addArc(center: center, radius: radius, startAngle: .degrees(from * 360 - 90), endAngle: .degrees(to * 360 - 90), clockwise: false)
            return path
        }
        if done > 0 { context.stroke(arc(0, done), with: inverse, lineWidth: width) }
        if done < 1 { context.stroke(arc(done, 1), with: .color(Color.text(on: color.onBlack)), lineWidth: width) }
        context.stroke(Path(ellipseIn: circle), with: outline, lineWidth: line)
    }

    private func hourglass(_ context: GraphicsContext, _ area: CGRect, _ done: Double, _ line: Double) {
        let height = area.height, width = min(area.width, height * 0.7)
        let box = CGRect(x: area.midX - width / 2, y: area.minY, width: width, height: height)
        let neck = width * 0.05
        var glass = Path()
        glass.move(to: CGPoint(x: box.minX, y: box.minY))
        glass.addLine(to: CGPoint(x: box.maxX, y: box.minY))
        glass.addQuadCurve(to: CGPoint(x: box.midX + neck, y: box.midY), control: CGPoint(x: box.maxX, y: box.minY + height * 0.36))
        glass.addQuadCurve(to: CGPoint(x: box.maxX, y: box.maxY), control: CGPoint(x: box.maxX, y: box.maxY - height * 0.36))
        glass.addLine(to: CGPoint(x: box.minX, y: box.maxY))
        glass.addQuadCurve(to: CGPoint(x: box.midX - neck, y: box.midY), control: CGPoint(x: box.minX, y: box.maxY - height * 0.36))
        glass.addQuadCurve(to: CGPoint(x: box.minX, y: box.minY), control: CGPoint(x: box.minX, y: box.minY + height * 0.36))
        glass.closeSubpath()
        context.fill(glass, with: main)
        let level = TileStyle.sand(done), half = height / 2
        var sand = context
        sand.clip(to: glass)
        // Trochę luzu u góry, żeby piasek nie wyglądał jak pełna szyba.
        let top = half * 0.88 * level.top, bottom = half * 0.88 * level.bottom
        sand.fill(Path(CGRect(x: box.minX, y: box.midY - top, width: width, height: top)), with: inverse)
        sand.fill(Path(CGRect(x: box.minX, y: box.maxY - bottom, width: width, height: bottom)), with: inverse)
        if progress != nil, done < 1 {
            sand.fill(Path(CGRect(x: box.midX - line / 2, y: box.midY, width: line, height: half)), with: inverse)
        }
        context.stroke(glass, with: outline, style: StrokeStyle(lineWidth: line, lineJoin: .round))
        for y in [box.minY, box.maxY] {
            var cap = Path()
            cap.move(to: CGPoint(x: box.minX, y: y))
            cap.addLine(to: CGPoint(x: box.maxX, y: y))
            context.stroke(cap, with: outline, style: StrokeStyle(lineWidth: line * 2, lineCap: .round))
        }
    }

    /// Świeca się skraca. Kreskowany kontur pokazuje, jaka była na początku.
    private func candle(_ context: GraphicsContext, _ area: CGRect, _ done: Double, _ line: Double) {
        let height = area.height, width = min(area.width * 0.5, height * 0.34)
        let flame = height * 0.2, plate = height * 0.07, full = height - flame - plate
        let bottom = area.maxY - plate, left = area.midX - width / 2
        let whole = CGRect(x: left, y: bottom - full, width: width, height: full)
        if done > 0 {
            context.stroke(Path(roundedRect: whole, cornerRadius: line), with: outline, style: StrokeStyle(lineWidth: line * 0.6, dash: [line * 2, line * 2]))
        }
        let rest = full * (1 - done), top = bottom - rest
        if rest > line {
            let body = Path(roundedRect: CGRect(x: left, y: top, width: width, height: rest), cornerRadius: min(line, rest / 2))
            context.fill(body, with: main)
            context.stroke(body, with: outline, lineWidth: line)
        }
        var wick = Path()
        wick.move(to: CGPoint(x: area.midX, y: top))
        wick.addLine(to: CGPoint(x: area.midX, y: top - flame * 0.3))
        context.stroke(wick, with: outline, style: StrokeStyle(lineWidth: line, lineCap: .round))
        if progress != nil, done < 1 {
            let tip = CGPoint(x: area.midX, y: top - flame), base = CGPoint(x: area.midX, y: top - flame * 0.2)
            var fire = Path()
            fire.move(to: tip)
            fire.addCurve(to: base, control1: CGPoint(x: tip.x + flame * 0.2, y: top - flame * 0.65), control2: CGPoint(x: tip.x + flame * 0.5, y: base.y))
            fire.addCurve(to: tip, control1: CGPoint(x: tip.x - flame * 0.5, y: base.y), control2: CGPoint(x: tip.x - flame * 0.2, y: top - flame * 0.65))
            context.fill(fire, with: .color(Color(red: 1, green: 0.6, blue: 0)))
            context.stroke(fire, with: outline, lineWidth: line * 0.7)
        }
        let stand = CGRect(x: area.midX - width, y: bottom, width: width * 2, height: plate)
        context.fill(Path(roundedRect: stand, cornerRadius: plate / 2), with: outline)
    }

    /// Kolorowy wycinek maleje zgodnie z ruchem wskazówek.
    private func disk(_ context: GraphicsContext, _ area: CGRect, _ done: Double, _ line: Double) {
        let circle = square(area), center = CGPoint(x: circle.midX, y: circle.midY)
        context.fill(Path(ellipseIn: circle), with: done > 0 ? inverse : main)
        if done > 0, done < 1 {
            var rest = Path()
            rest.move(to: center)
            rest.addArc(center: center, radius: circle.width / 2, startAngle: .degrees(done * 360 - 90), endAngle: .degrees(270), clockwise: false)
            rest.closeSubpath()
            context.fill(rest, with: main)
            context.stroke(rest, with: outline, style: StrokeStyle(lineWidth: line, lineJoin: .round))
        }
        context.stroke(Path(ellipseIn: circle), with: outline, lineWidth: line)
    }

    private func water(_ context: GraphicsContext, _ area: CGRect, _ done: Double, _ line: Double) {
        let width = min(area.width, area.height * 0.8)
        let box = CGRect(x: area.midX - width / 2, y: area.minY, width: width, height: area.height)
        // Szklanka lekko zwężona ku dołowi.
        var glass = Path()
        glass.move(to: CGPoint(x: box.minX, y: box.minY))
        glass.addLine(to: CGPoint(x: box.minX + width * 0.12, y: box.maxY))
        glass.addLine(to: CGPoint(x: box.maxX - width * 0.12, y: box.maxY))
        glass.addLine(to: CGPoint(x: box.maxX, y: box.minY))
        let level = box.minY + box.height * (0.08 + 0.92 * done), wave = done < 1 ? box.height * 0.02 : 0
        var surface = Path()
        surface.move(to: CGPoint(x: box.minX, y: level))
        for step in 0...40 {
            let part = Double(step) / 40
            surface.addLine(to: CGPoint(x: box.minX + width * part, y: level + sin(part * 4 * .pi) * wave))
        }
        surface.addLine(to: CGPoint(x: box.maxX, y: box.maxY))
        surface.addLine(to: CGPoint(x: box.minX, y: box.maxY))
        surface.closeSubpath()
        var inside = context
        inside.clip(to: glass)
        inside.fill(surface, with: main)
        inside.stroke(surface, with: outline, lineWidth: line * 0.7)
        context.stroke(glass, with: outline, style: StrokeStyle(lineWidth: line * 1.3, lineCap: .round, lineJoin: .round))
    }
}

import SwiftUI

typealias RGB = [Double]

/// Skrócony zapis rysowania. Kolor to trzy liczby od 0 do 1 i opcjonalna przezroczystość.
struct Painter {
    typealias Stops = [(Double, RGB)]

    var context: GraphicsContext

    static let white: RGB = [1, 1, 1], black: RGB = [0, 0, 0]

    static func mix(_ a: RGB, _ b: RGB, _ part: Double) -> RGB { (0..<3).map { a[$0] + (b[$0] - a[$0]) * part } }

    /// Powtarzalna liczba „losowa” od 0 do 1, żeby rysunek nie migotał.
    static func random(_ index: Int) -> Double {
        let value = sin(Double(index) * 12.9898) * 43758.5453
        return value - value.rounded(.down)
    }

    private static func color(_ value: RGB) -> Color {
        Color(red: value[0], green: value[1], blue: value[2]).opacity(value.count > 3 ? min(1, max(0, value[3])) : 1)
    }

    private static func gradient(_ stops: Stops) -> Gradient { Gradient(stops: stops.map { .init(color: color($0.1), location: $0.0) }) }

    // MARK: Wypełnienia

    func flat(_ value: RGB) -> GraphicsContext.Shading { .color(Self.color(value)) }

    func across(_ from: Double, _ to: Double, _ stops: Stops) -> GraphicsContext.Shading {
        .linearGradient(Self.gradient(stops), startPoint: CGPoint(x: from, y: 0), endPoint: CGPoint(x: to, y: 0))
    }

    func down(_ from: Double, _ to: Double, _ stops: Stops) -> GraphicsContext.Shading {
        .linearGradient(Self.gradient(stops), startPoint: CGPoint(x: 0, y: from), endPoint: CGPoint(x: 0, y: to))
    }

    func radial(_ x: Double, _ y: Double, _ from: Double, _ to: Double, _ stops: Stops) -> GraphicsContext.Shading {
        .radialGradient(Self.gradient(stops), center: CGPoint(x: x, y: y), startRadius: from, endRadius: to)
    }

    // MARK: Kształty

    static func path(_ points: [CGPoint], closed: Bool = true) -> Path {
        var path = Path()
        path.addLines(points)
        if closed { path.closeSubpath() }
        return path
    }

    static func oval(_ x: Double, _ y: Double, _ rx: Double, _ ry: Double) -> Path {
        Path(ellipseIn: CGRect(x: x - rx, y: y - ry, width: rx * 2, height: ry * 2))
    }

    func fill(_ points: [CGPoint], _ shading: GraphicsContext.Shading) { context.fill(Self.path(points), with: shading) }

    func line(_ points: [CGPoint], _ color: RGB, _ width: Double, closed: Bool = false) {
        context.stroke(Self.path(points, closed: closed), with: flat(color), style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
    }

    func oval(_ x: Double, _ y: Double, _ rx: Double, _ ry: Double, _ shading: GraphicsContext.Shading) {
        context.fill(Self.oval(x, y, rx, ry), with: shading)
    }

    func dot(_ x: Double, _ y: Double, _ radius: Double, _ color: RGB) { oval(x, y, radius, radius, flat(color)) }

    func outline(_ x: Double, _ y: Double, _ rx: Double, _ ry: Double, _ color: RGB, _ width: Double) {
        context.stroke(Self.oval(x, y, rx, ry), with: flat(color), lineWidth: width)
    }

    /// Łuk od części obrotu do części obrotu, licząc od godziny dwunastej.
    func arc(_ x: Double, _ y: Double, _ radius: Double, _ from: Double, _ to: Double, _ color: RGB, _ width: Double) {
        var path = Path()
        path.addArc(center: CGPoint(x: x, y: y), radius: radius, startAngle: .degrees(from * 360 - 90), endAngle: .degrees(to * 360 - 90), clockwise: false)
        context.stroke(path, with: flat(color), style: StrokeStyle(lineWidth: width, lineCap: .round))
    }

    func box(_ x: Double, _ y: Double, _ width: Double, _ height: Double, _ corner: Double, _ shading: GraphicsContext.Shading) {
        guard width > 0, height > 0 else { return }
        context.fill(Path(roundedRect: CGRect(x: x, y: y, width: width, height: height), cornerRadius: min(corner, width / 2, height / 2)), with: shading)
    }

    func clipped(_ path: Path) -> Painter {
        var copy = context
        copy.clip(to: path)
        return Painter(context: copy)
    }
}

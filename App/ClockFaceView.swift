import SwiftUI

/// Zegar na ekranie głównym w wybranej tarczy.
struct ClockFaceView: View {
    @Environment(\.colorScheme) private var scheme
    let face: ClockSettings.Face
    let date: Date

    var body: some View {
        GeometryReader { area in
            let size = min(area.size.width, area.size.height)
            Group {
                switch face {
                case .analog, .rainbow, .ocean, .sunset, .meadow, .neon: AnalogFace(date: date, colors: face.colors(isDark: scheme == .dark), rainbowColors: ClockSettings.Face.rainbow(isDark: scheme == .dark))
                case .digitalRainbow: rainbowDigits(size * 0.55)
                case .digital: digits(size * 0.6)
                case .digitalWithAnalog:
                    VStack(spacing: 4) {
                        digits(size * 0.45)
                        AnalogFace(date: date).frame(maxHeight: size * 0.4)
                    }
                case .analogWithDigital:
                    VStack(spacing: 4) {
                        AnalogFace(date: date)
                        digits(size * 0.17)
                    }
                }
            }
            .frame(width: area.size.width, height: area.size.height)
        }
    }

    private var time: String {
        let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
        return ClockPlan.digits(hour: parts.hour ?? 0, minute: parts.minute ?? 0)
    }

    private func rainbowDigits(_ size: Double) -> some View {
        let colors = ClockSettings.Face.rainbow(isDark: scheme == .dark)
        return HStack(spacing: 0) {
            ForEach(Array(time.enumerated()), id: \.offset) { index, letter in
                Text(String(letter)).foregroundStyle(letter == ":" ? Color.primary : Color(colors[index * 5 % 12]))
            }
        }
        .font(.system(size: max(20, size), weight: .bold, design: .rounded)).monospacedDigit().minimumScaleFactor(0.3).lineLimit(1)
        .padding(.horizontal, size * 0.15)
        .background(Color(.systemBackground), in: RoundedRectangle(cornerRadius: size * 0.2))
        .overlay { RoundedRectangle(cornerRadius: size * 0.2).strokeBorder(Color.primary, lineWidth: 2) }
    }

    private func digits(_ size: Double) -> some View {
        Text(time)
            .font(.system(size: max(20, size), weight: .bold, design: .rounded)).monospacedDigit().minimumScaleFactor(0.3).lineLimit(1)
    }
}

/// Tarcza wskazówkowa o dużym kontraście: w kolorze tekstu albo w podanych kolorach.
private struct AnalogFace: View {
    let date: Date
    var colors: ClockSettings.Face.Colors?
    var rainbowColors: [[Double]] = []

    var body: some View {
        Canvas { context, size in
            let radius = min(size.width, size.height) / 2 - 4
            guard radius > 0 else { return }
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            func shading(_ rgb: [Double]?) -> GraphicsContext.Shading { rgb.map { .color(Color($0)) } ?? .foreground }
            func point(_ turn: Double, _ length: Double) -> CGPoint {
                CGPoint(x: center.x + sin(turn * 2 * .pi) * radius * length, y: center.y - cos(turn * 2 * .pi) * radius * length)
            }
            func line(_ turn: Double, from: Double, to: Double, width: Double, _ rgb: [Double]?) {
                var path = Path()
                path.move(to: point(turn, from))
                path.addLine(to: point(turn, to))
                context.stroke(path, with: shading(rgb), style: StrokeStyle(lineWidth: radius * width, lineCap: .round))
            }
            let rim = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
            if let colors {
                let fill = Gradient(colors: [Color(colors.inner), Color(colors.outer)])
                context.fill(Path(ellipseIn: rim), with: .radialGradient(fill, center: center, startRadius: 0, endRadius: radius))
            }
            /// Kolor godziny na tarczy tęczowej.
            func rainbow(_ hour: Int) -> [Double]? {
                guard let colors, colors.ring == nil else { return nil }
                return rainbowColors[hour % 12]
            }
            if let colors, colors.ring == nil {
                for hour in 0..<12 {
                    var arc = Path()
                    let start = Double(hour) * 30 - 105
                    arc.addArc(center: center, radius: radius * 0.96, startAngle: .degrees(start), endAngle: .degrees(start + 30), clockwise: false)
                    context.stroke(arc, with: shading(rainbow(hour)), lineWidth: radius * 0.09)
                }
            } else {
                let width = radius * (colors == nil ? 0.05 : 0.07)
                context.stroke(Path(ellipseIn: rim.insetBy(dx: width / 2, dy: width / 2)), with: shading(colors?.ring), lineWidth: width)
            }
            for hour in 1...12 {
                let turn = Double(hour) / 12, tint = rainbow(hour) ?? colors?.text
                if hour % 3 == 0 {
                    var text = context.resolve(Text("\(hour)").font(.system(size: radius * 0.28, weight: .bold, design: .rounded)))
                    text.shading = shading(tint)
                    context.draw(text, at: point(turn, 0.74))
                } else {
                    line(turn, from: 0.76, to: 0.85, width: 0.06, tint)
                }
            }
            let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
            let minute = Double(parts.minute ?? 0), hour = Double((parts.hour ?? 0) % 12) + minute / 60
            line(hour / 12, from: 0, to: 0.45, width: 0.1, colors?.hour)
            line(minute / 60, from: 0, to: 0.68, width: 0.06, colors?.minute)
        }
        .accessibilityHidden(true)
    }
}

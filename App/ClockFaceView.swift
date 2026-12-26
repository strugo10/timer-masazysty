import SwiftUI

/// Zegar na ekranie głównym w wybranej tarczy.
struct ClockFaceView: View {
    let face: ClockSettings.Face
    let date: Date

    var body: some View {
        GeometryReader { area in
            let size = min(area.size.width, area.size.height)
            Group {
                switch face {
                case .analog: AnalogFace(date: date)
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

    private func digits(_ size: Double) -> some View {
        let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
        return Text(ClockPlan.digits(hour: parts.hour ?? 0, minute: parts.minute ?? 0))
            .font(.system(size: max(20, size), weight: .bold, design: .rounded)).monospacedDigit().minimumScaleFactor(0.3).lineLimit(1)
    }
}

/// Tarcza wskazówkowa o dużym kontraście, w kolorze tekstu.
private struct AnalogFace: View {
    let date: Date

    var body: some View {
        Canvas { context, size in
            let radius = min(size.width, size.height) / 2 - 4
            guard radius > 0 else { return }
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            func point(_ turn: Double, _ length: Double) -> CGPoint {
                CGPoint(x: center.x + sin(turn * 2 * .pi) * radius * length, y: center.y - cos(turn * 2 * .pi) * radius * length)
            }
            func line(_ turn: Double, from: Double, to: Double, width: Double) {
                var path = Path()
                path.move(to: point(turn, from))
                path.addLine(to: point(turn, to))
                context.stroke(path, with: .foreground, style: StrokeStyle(lineWidth: radius * width, lineCap: .round))
            }
            let rim = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
            context.stroke(Path(ellipseIn: rim), with: .foreground, lineWidth: radius * 0.05)
            for hour in 1...12 {
                let turn = Double(hour) / 12
                if hour % 3 == 0 {
                    context.draw(Text("\(hour)").font(.system(size: radius * 0.28, weight: .bold, design: .rounded)), at: point(turn, 0.76))
                } else {
                    line(turn, from: 0.8, to: 0.9, width: 0.05)
                }
            }
            let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
            let minute = Double(parts.minute ?? 0), hour = Double((parts.hour ?? 0) % 12) + minute / 60
            line(hour / 12, from: 0, to: 0.45, width: 0.1)
            line(minute / 60, from: 0, to: 0.68, width: 0.06)
        }
        .accessibilityHidden(true)
    }
}

import SwiftUI

/// Pełnoekranowe pole do gestów z palcami. VoiceOver oddaje tu dotyk aplikacji.
struct FingerPanel: View {
    @ObservedObject private var control = GestureControl.shared

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Panel palców").font(.headline).accessibilityAddTraits(.isHeader)
                Spacer()
                Button("Zamknij") { control.closePanel() }.font(.headline).frame(minHeight: 44)
            }
            .padding(.horizontal)
            TouchPad(onChange: { count, _ in control.touched(count) }, onScrub: { control.closePanel() },
                     onPinch: { control.pinched($0) }, onInterrupt: { control.interrupted() }, onTouch: { control.moved($0, $1, $2, $3) })
                .background(Color(.secondarySystemBackground))
                .overlay {
                    PadInk(strokes: control.ink)
                    if control.ink.isEmpty { VStack(spacing: 12) {
                        Text("\(control.fingers)").font(.system(size: 120, weight: .bold, design: .rounded))
                        Text(control.fingers == 0 ? "Wykonaj gest albo napisz znak" : Gesture.fingersName(control.fingers)).font(.title2.bold())
                    }
                    .multilineTextAlignment(.center)
                    .foregroundStyle(Color.primary)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                    }
                }
                .ignoresSafeArea(edges: .bottom)
        }
        .background(Color(.systemBackground))
        .defersSystemGestures(on: .all)
        .accessibilityAction(.escape) { control.closePanel() }
    }
}

/// Ślad palca na panelu.
struct PadInk: View {
    let strokes: [[CGPoint]]

    var body: some View {
        Path { path in
            for stroke in strokes { path.addLines(stroke) }
        }
        .stroke(Color.primary, style: StrokeStyle(lineWidth: 10, lineCap: .round, lineJoin: .round))
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

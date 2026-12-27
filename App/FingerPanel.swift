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
                     onPinch: { control.pinched($0) }, onInterrupt: { control.interrupted() })
                .background(Color(.secondarySystemBackground))
                .overlay {
                    VStack(spacing: 12) {
                        Text("\(control.fingers)").font(.system(size: 120, weight: .bold, design: .rounded))
                        Text(control.fingers == 0 ? "Połóż palce i wykonaj gest" : Gesture.fingersName(control.fingers)).font(.title2.bold())
                    }
                    .foregroundStyle(Color.primary)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
                .ignoresSafeArea(edges: .bottom)
        }
        .background(Color(.systemBackground))
        .defersSystemGestures(on: .all)
        .accessibilityAction(.escape) { control.closePanel() }
    }
}

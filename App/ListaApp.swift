import SwiftUI

@main
struct ListaApp: App {
    var body: some Scene {
        WindowGroup { ContentView() }
    }
}

struct ContentView: View {
    @StateObject private var reader = HomeReader()

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Text(reader.status)
                    Button {
                        UIPasteboard.general.string = reader.report()
                        AccessibilityNotification.Announcement("Skopiowano listę").post()
                    } label: {
                        Text("Skopiuj listę urządzeń")
                            .font(.title3.bold())
                            .frame(maxWidth: .infinity, minHeight: 60)
                    }
                    .buttonStyle(.borderedProminent)
                    .accessibilityHint("Kopiuje listę do schowka. Niczego nie zmienia w domu.")
                }
                .padding()
            }
            .navigationTitle("Lista HomeKit")
        }
        .onChange(of: reader.status) { _, new in AccessibilityNotification.Announcement(new).post() }
    }
}

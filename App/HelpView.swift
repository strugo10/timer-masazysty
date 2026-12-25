import SwiftUI

/// Pomoc kontekstowa. Nagłówki są nagłówkami także dla VoiceOvera, więc można po nich skakać pokrętłem.
struct HelpView: View {
    @Environment(\.dismiss) private var dismiss
    let page: HelpPage

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(Array(page.blocks.enumerated()), id: \.offset) { _, block in
                        switch block {
                        case .heading(let text):
                            Text(text).font(.title2.bold()).padding(.top, 12).accessibilityAddTraits(.isHeader)
                        case .item(let text):
                            HStack(alignment: .firstTextBaseline) {
                                Text("•").accessibilityHidden(true)
                                Text(text)
                            }
                        case .paragraph(let text):
                            Text(text)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
            }
            .navigationTitle(page.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Zamknij") { dismiss() } }
            }
        }
        .accessibilityAction(.escape) { dismiss() }
    }
}

private struct ContextHelp: ViewModifier {
    let page: HelpPage
    @State private var isShown: Bool

    init(page: HelpPage) {
        self.page = page
        // Zrzut ekranu w symulatorze.
        _isShown = State(initialValue: page == .band && ProcessInfo.processInfo.arguments.contains("-pomoc"))
    }

    func body(content: Content) -> some View {
        content
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Pomoc") { isShown = true }.accessibilityHint("Objaśnia ten ekran")
                }
            }
            .sheet(isPresented: $isShown) { HelpView(page: page) }
    }
}

extension View {
    /// Przycisk Pomoc z objaśnieniem bieżącego ekranu.
    func contextHelp(_ page: HelpPage) -> some View { modifier(ContextHelp(page: page)) }
}

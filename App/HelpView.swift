import SwiftUI

/// Pomoc kontekstowa. Nagłówki są nagłówkami także dla VoiceOvera, więc można po nich skakać pokrętłem.
struct HelpView: View {
    @Environment(\.dismiss) private var dismiss
    let page: HelpPage

    var body: some View {
        NavigationStack {
            HelpContent(page: page)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Zamknij") { dismiss() } }
                }
        }
        .accessibilityAction(.escape) { dismiss() }
    }
}

struct HelpContent: View {
    let page: HelpPage

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if page == .main {
                    Text("Wersja aplikacji").font(.title2.bold()).accessibilityAddTraits(.isHeader)
                    Text("tricky timer \(AppInfo.version)")
                    NavigationLink("Instrukcja podpisywania i odświeżania") { HelpContent(page: .signing) }
                }
                ForEach(Array(page.blocks.enumerated()), id: \.offset) { _, block in
                    switch block {
                    case .heading(let text):
                        Text(text).font(.title2.bold()).padding(.top, 12).accessibilityAddTraits(.isHeader)
                    case .item(let text):
                        HStack(alignment: .firstTextBaseline) {
                            Text("•").accessibilityHidden(true)
                            Text(text)
                        }
                    case .link(let title, let url):
                        Link(title, destination: url)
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
    }
}

private struct ContextHelp: ViewModifier {
    let page: HelpPage
    @State private var isShown = false

    func body(content: Content) -> some View {
        content
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Pomoc") { isShown = true }.accessibilityHint("Objaśnia ten ekran")
                }
                ToolbarItem(placement: .topBarTrailing) { AppMenu() }
            }
            .sheet(isPresented: $isShown) { HelpView(page: page) }
            .task {
                // Zrzut ekranu w symulatorze.
                guard page == .main, ProcessInfo.processInfo.arguments.contains("-pomoc") else { return }
                try? await Task.sleep(for: .seconds(1))
                isShown = true
            }
    }
}

extension View {
    /// Samo menu, na ekranie, który nie ma własnej pomocy.
    func appMenu() -> some View { toolbar { ToolbarItem(placement: .topBarTrailing) { AppMenu() } } }

    /// Przycisk Pomoc z objaśnieniem bieżącego ekranu i menu całej aplikacji.
    func contextHelp(_ page: HelpPage) -> some View { modifier(ContextHelp(page: page)) }
}

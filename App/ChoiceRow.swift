import SwiftUI

/// Pozycja z listą wartości. Z VoiceOverem zmienia się ją machnięciem jednym palcem w górę
/// (następna) lub w dół (poprzednia), a bez niego wybiera z menu.
struct ChoiceRow<Value: Hashable>: View {
    let title: String
    /// Liczone dopiero w chwili użycia, bo wiersz spoza ekranu może nie wiedzieć o zmianie w innym.
    private let options: () -> [Value]
    @Binding private var selection: Value
    private let hint: String
    /// Podwójne stuknięcie z VoiceOverem, np. odtworzenie dźwięku.
    private let activate: (() -> Void)?
    private let text: (Value) -> String

    init(title: String, options: @autoclosure @escaping () -> [Value], selection: Binding<Value>, hint: String = "",
         activate: (() -> Void)? = nil, text: @escaping (Value) -> String) {
        self.title = title
        self.options = options
        _selection = selection
        self.hint = hint
        self.activate = activate
        self.text = text
    }

    var body: some View {
        Picker(title, selection: $selection) {
            ForEach(options(), id: \.self) { Text(text($0)).tag($0) }
        }
        .liveValue(title, hint: hint, activate: activate, value: { text(selection) }, adjust: { step in
            let options = options()
            guard let index = options.firstIndex(of: selection), options.indices.contains(index + step) else { return nil }
            selection = options[index + step]
            return text(options[index + step])
        })
    }
}

extension View {
    /// Z VoiceOverem wiersz zakrywa element, który sam oddaje bieżącą wartość.
    /// SwiftUI przekazuje ją z opóźnieniem, więc po zmianie słychać było poprzednią.
    func liveValue(_ title: String, hint: String, activate: (() -> Void)?, value: @escaping () -> String, adjust: @escaping (Int) -> String?) -> some View {
        modifier(LiveValue(title: title, hint: hint, activate: activate, value: value, adjust: adjust))
    }
}

private struct LiveValue: ViewModifier {
    /// W symulatorze nie ma VoiceOvera, a element trzeba sprawdzić.
    private static let isTested = ProcessInfo.processInfo.arguments.contains("-sprawdzVO")

    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    let title: String
    let hint: String
    let activate: (() -> Void)?
    let value: () -> String
    let adjust: (Int) -> String?

    @ViewBuilder func body(content: Content) -> some View {
        if voiceOver || Self.isTested {
            content.accessibilityHidden(true).overlay {
                LiveElement(label: { title }, value: value, hint: hint, activate: { activate?() }, onAdjust: adjust)
            }
        } else {
            content
        }
    }
}

import SwiftUI

/// Pozycja z listą wartości. Z VoiceOverem zmienia się ją machnięciem jednym palcem w górę
/// (następna) lub w dół (poprzednia), a bez niego wybiera z menu.
struct ChoiceRow<Value: Hashable>: View {
    let title: String
    let options: [Value]
    @Binding var selection: Value
    var hint = ""
    /// Podwójne stuknięcie z VoiceOverem, np. odtworzenie dźwięku.
    var activate: (() -> Void)?
    let text: (Value) -> String

    var body: some View {
        Picker(title, selection: $selection) {
            ForEach(options, id: \.self) { Text(text($0)).tag($0) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(text(selection))
        .accessibilityHint(hint)
        .accessibilityAction { activate?() }
        .accessibilityAdjustableAction { direction in
            guard let index = options.firstIndex(of: selection) else { return }
            switch direction {
            case .increment: if index + 1 < options.count { selection = options[index + 1] }
            case .decrement: if index > 0 { selection = options[index - 1] }
            @unknown default: break
            }
        }
    }
}

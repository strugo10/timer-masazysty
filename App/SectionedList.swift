import SwiftUI

/// Karta Timery: na górze powiększony trwający timer, a pod nim wszystkie timery pod nagłówkami.
struct TimersPage: View {
    @EnvironmentObject private var store: TimerStore
    @EnvironmentObject private var session: MassageSession
    @EnvironmentObject private var stopwatches: StopwatchStore
    let open: (Route) -> Void

    var body: some View {
        SectionedList(
            catalog: $store.catalog, nouns: .timers, open: open,
            large: session.running.map { .timer($0.index) }, item: { .timer($0) }, title: { store.title($0) },
            isBusy: { session.running?.index == $0 },
            add: { store.add(to: $0, used: store.colors + stopwatches.colors) },
            remove: { store.remove($0) })
            .navigationTitle("Timery")
            .contextHelp(.timers)
    }
}

/// Karta Stopery, zbudowana tak samo. Powiększony jest ostatnio używany.
struct StopwatchPage: View {
    @EnvironmentObject private var store: TimerStore
    @EnvironmentObject private var stopwatches: StopwatchStore
    let open: (Route) -> Void

    /// Zatrzymany, ale jeszcze niewyzerowany, zostaje powiększony, żeby fokus nie zniknął.
    private var large: Int? { stopwatches[stopwatches.selected].isEmpty ? stopwatches.running.first : stopwatches.selected }

    var body: some View {
        SectionedList(
            catalog: $stopwatches.catalog, nouns: .stopwatches, open: open,
            large: large.map { .stopwatch($0) }, item: { .stopwatch($0) }, title: { stopwatches.title($0) },
            isBusy: { stopwatches[$0].isRunning },
            add: { stopwatches.add(to: $0, used: store.colors + stopwatches.colors) },
            remove: { number in
                store.favorites.removeAll { $0 == .stopwatch(number) }
                stopwatches.remove(number)
            })
            .navigationTitle("Stopery")
            .contextHelp(.stopwatch)
    }
}

/// Lista pod zwijanymi nagłówkami. Wszystko, co można zrobić z nagłówkiem lub pozycją, jest w czynnościach VoiceOvera i pod przytrzymaniem.
private struct SectionedList: View {
    struct Nouns {
        let one: String, many: String, add: String, remove: String

        static let timers = Nouns(one: "timer", many: "Timery", add: "Dodaj timer", remove: "Usuń timer")
        static let stopwatches = Nouns(one: "stoper", many: "Stopery", add: "Dodaj stoper", remove: "Usuń stoper")
    }

    /// Okno z nazwą: nowy nagłówek pod wskazanym albo zmiana nazwy.
    private enum Naming: Equatable { case new(after: Int?), rename(Int) }

    @EnvironmentObject private var commands: Commands
    @Binding var catalog: Catalog
    let nouns: Nouns
    let open: (Route) -> Void
    let large: Favorite?
    let item: (Int) -> Favorite
    let title: (Int) -> String
    /// Trwającego nie da się usunąć.
    let isBusy: (Int) -> Bool
    let add: (Int) -> Int
    let remove: (Int) -> Void

    @State private var naming: Naming?
    /// Zostaje po zamknięciu okna, gdy zapisuje się nazwę.
    @State private var lastNaming = Naming.new(after: nil)
    @State private var name = ""
    @State private var moving: Int?
    @State private var removing: Int?
    @State private var removingSection: CatalogSection?

    /// W kilku częściach, bo całość jest za długa dla kompilatora.
    var body: some View {
        named
            .confirmationDialog("Pod który nagłówek przenieść?", isPresented: shown($moving), titleVisibility: .visible, presenting: moving) { moveChoices($0) }
            .confirmationDialog("Usunąć na stałe?", isPresented: shown($removing), titleVisibility: .visible, presenting: removing) { removeChoices($0) }
            .confirmationDialog("Usunąć nagłówek z zawartością?", isPresented: shown($removingSection), titleVisibility: .visible, presenting: removingSection) { sectionChoices($0) }
    }

    private var named: some View {
        page
            .padding(.horizontal)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarLeading) { addMenu } }
            .alert(isRenaming ? "Nazwa nagłówka" : "Nowy nagłówek", isPresented: shown($naming)) {
                TextField("Nazwa", text: $name)
                Button("Zapisz") { finishNaming() }
                Button("Anuluj", role: .cancel) {}
            }
    }

    private var addMenu: some View {
        Menu("Dodaj") {
            ForEach(catalog.sections) { section in
                Button("Nowy \(nouns.one): \(section.name)") { addItem(section.id) }
            }
            Button("Nowy nagłówek") { begin(.new(after: nil)) }
        }
    }

    private var page: some View {
        VStack(spacing: 8) {
            TimerNotices()
            if let large {
                TileButton(item: large, size: .large, open: open)
                    .id(large)
                    .containerRelativeFrame(.vertical) { height, _ in height * 0.42 }
            }
            ScrollView {
                VStack(spacing: 10) {
                    if catalog.sections.isEmpty {
                        Text("Nie ma jeszcze żadnego nagłówka.")
                        Button("Dodaj nagłówek") { begin(.new(after: nil)) }.buttonStyle(.borderedProminent)
                    }
                    ForEach(catalog.sections) { section in
                        header(section)
                        if section.isOpen { rows(section) }
                    }
                }
                .padding(.bottom)
            }
        }
    }

    @ViewBuilder private func rows(_ section: CatalogSection) -> some View {
        if section.items.isEmpty { Text("Pusto").foregroundStyle(Color.secondary) }
        ForEach(section.items, id: \.self) { (number: Int) in
            TileButton(item: item(number), size: .row, open: open, extra: extra(number)).frame(height: 88)
        }
    }

    // MARK: Pytania

    @ViewBuilder private func moveChoices(_ number: Int) -> some View {
        ForEach(catalog.sections.filter { !$0.items.contains(number) }) { section in
            Button(section.name) {
                catalog.move(item: number, to: section.id)
                commands.say("Przeniesiono pod: \(section.name)", after: 0.6)
            }
        }
        Button("Anuluj", role: .cancel) {}
    }

    @ViewBuilder private func removeChoices(_ number: Int) -> some View {
        Button("Usuń: \(title(number))", role: .destructive) {
            let name = title(number)
            remove(number)
            commands.say("Usunięto: \(name)", after: 0.6)
        }
        Button("Anuluj", role: .cancel) {}
    }

    @ViewBuilder private func sectionChoices(_ section: CatalogSection) -> some View {
        if catalog.sections.count > 1 {
            Button("Usuń tylko nagłówek, zawartość przenieś obok") {
                catalog.removeKeeping(section.id)
                commands.say("Usunięto nagłówek \(section.name)", after: 0.6)
            }
        }
        Button("Usuń nagłówek i wszystko pod nim", role: .destructive) {
            for number in catalog.removeWhole(section.id) { remove(number) }
            commands.say("Usunięto \(section.name) z zawartością", after: 0.6)
        }
        Button("Anuluj", role: .cancel) {}
    }

    private func shown<Value>(_ value: Binding<Value?>) -> Binding<Bool> {
        Binding(get: { value.wrappedValue != nil }, set: { if !$0 { value.wrappedValue = nil } })
    }

    // MARK: Nagłówek

    private func header(_ section: CatalogSection) -> some View {
        Button { catalog.toggle(section.id) } label: {
            HStack {
                Image(systemName: section.isOpen ? "chevron.down" : "chevron.right").font(.title3.bold())
                Text(section.name).font(.title2.bold()).multilineTextAlignment(.leading)
                Spacer()
                Text("\(section.items.count)").font(.title3.bold())
            }
            .foregroundStyle(Color.primary)
            .frame(maxWidth: .infinity, minHeight: 52)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu { headerActions(section) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(section.name)
        .accessibilityValue("\(section.isOpen ? "rozwinięty" : "zwinięty"), \(nouns.many.lowercased()): \(section.items.count)")
        .accessibilityHint(section.isOpen ? "Stuknij dwukrotnie, aby zwinąć" : "Stuknij dwukrotnie, aby rozwinąć")
        .accessibilityAddTraits([.isHeader, .isButton])
        .accessibilityAction { catalog.toggle(section.id) }
        .accessibilityActions { headerActions(section) }
    }

    @ViewBuilder private func headerActions(_ section: CatalogSection) -> some View {
        Button(nouns.add) { addItem(section.id) }
        Button("Zmień nazwę nagłówka") {
            name = section.name
            begin(.rename(section.id))
        }
        Button("Dodaj nagłówek poniżej") { begin(.new(after: section.id)) }
        if catalog.canMove(section: section.id, by: -1) { Button("Przesuń nagłówek wyżej") { catalog.move(section: section.id, by: -1) } }
        if catalog.canMove(section: section.id, by: 1) { Button("Przesuń nagłówek niżej") { catalog.move(section: section.id, by: 1) } }
        Button("Usuń nagłówek", role: .destructive) { removeSection(section) }
    }

    private func removeSection(_ section: CatalogSection) {
        if let busy = section.items.first(where: isBusy) { return commands.say("Najpierw zakończ: \(title(busy))") }
        guard section.items.isEmpty else { return removingSection = section }
        catalog.removeKeeping(section.id)
        commands.say("Usunięto nagłówek \(section.name)", after: 0.6)
    }

    private var isRenaming: Bool { if case .rename = lastNaming { true } else { false } }

    private func begin(_ new: Naming) {
        if case .new = new { name = "" }
        lastNaming = new
        naming = new
    }

    private func finishNaming() {
        let clean = Catalog.clean(name)
        guard !clean.isEmpty else { return commands.say("Nagłówek musi mieć nazwę") }
        switch lastNaming {
        case .new(let after):
            catalog.addSection(clean, after: after)
            commands.say("Dodano nagłówek \(clean)", after: 0.6)
        case .rename(let section): catalog.rename(section, clean)
        }
    }

    // MARK: Pozycje

    /// Nowa pozycja od razu otwiera swoje ustawienia.
    private func addItem(_ section: Int) {
        let number = add(section)
        commands.say("Dodano: \(title(number))", after: 1)
        switch item(number) {
        case .timer(let index): open(.timer(index))
        case .stopwatch(let index): open(.stopwatch(index))
        }
    }

    private func extra(_ number: Int) -> [TileAction] {
        var list: [TileAction] = []
        if catalog.canMove(item: number, by: -1) { list.append(TileAction("Przesuń wyżej") { catalog.move(item: number, by: -1) }) }
        if catalog.canMove(item: number, by: 1) { list.append(TileAction("Przesuń niżej") { catalog.move(item: number, by: 1) }) }
        if catalog.sections.count > 1 { list.append(TileAction("Przenieś pod inny nagłówek") { moving = number }) }
        list.append(TileAction(nouns.remove) { if isBusy(number) { commands.say("Najpierw zakończ: \(title(number))") } else { removing = number } })
        return list
    }
}

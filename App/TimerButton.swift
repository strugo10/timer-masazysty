import SwiftUI

/// Wielkość przycisku timera lub stopera.
enum TileSize {
    /// Wiersz na liście, pasek ulubionych i powiększenie tego, co trwa.
    case row, favorite, large

    var digits: CGFloat { self == .large ? 84 : 34 }
}

/// Obsługa przycisków timera i stopera: co mówi VoiceOver i jakie są czynności. Osobno od rysunku,
/// żeby pasek ulubionych przy przewijaniu był wciąż tym samym elementem i nie gubił fokusu.
@MainActor
struct TileLogic {
    let store: TimerStore
    let session: MassageSession
    let stopwatches: StopwatchStore
    let commands: Commands
    let open: (Route) -> Void
    /// Przewijanie paska ulubionych.
    var onScroll: ((Int) -> String)?
    /// Czynności miejsca, w którym jest przycisk, np. zmiana kolejności na liście.
    var extra: [TileAction] = []
    /// Np. 2 z 8 na pasku ulubionych.
    var position: String?
    /// Powiększenie, które po uruchomieniu przejmuje fokus.
    var isLarge = false

    func element(_ favorite: Favorite) -> LiveElement {
        switch favorite {
        case .timer(let index): timer(index)
        case .stopwatch(let index): stopwatch(index)
        }
    }

    // MARK: Timer

    private func timer(_ index: Int) -> LiveElement {
        let store = store, session = session, commands = commands, position = position
        let running = session.running?.index == index ? session.running : nil
        return LiveElement(
            label: {
                let preset = store[index]
                // Biegnący czas jest w wartości, bo to ją VoiceOver odświeża najczęściej.
                if session.running?.index == index { return preset.name ?? "Timer" }
                return preset.name.map { "\($0), \(preset.spoken)" } ?? preset.spoken
            },
            value: { [session.running?.index == index ? session.running?.status(at: Date()) : nil, position].compactMap { $0 }.joined(separator: ", ") },
            hint: running.map { "Stuknij dwukrotnie, aby \($0.isPaused ? "wznowić" : "wstrzymać")" } ?? "Stuknij dwukrotnie, aby rozpocząć",
            actions: timerActions(index, running), activate: { commands.toggle(index) },
            onFocus: { commands.focused = .timer(index) }, onScroll: onScroll,
            timeState: "timer \(index) " + (running.map { "\($0.isPaused) \($0.preset.totalSeconds)" } ?? ""),
            takesFocus: isLarge && commands.awaited == .timer(index))
    }

    private func timerActions(_ index: Int, _ running: RunningSession?) -> [TileAction] {
        let commands = commands, open = open
        var list: [TileAction] = []
        if let running {
            list = [
                TileAction(running.isPaused ? "Wznów" : "Wstrzymaj") { commands.toggle(index) },
                TileAction("Zatrzymaj bez potwierdzania") { commands.stop() },
                TileAction("Zakończ") { commands.confirmsStop = true },
                TileAction("Dodaj minutę") { commands.extend(60) }
            ]
        } else {
            list.append(TileAction("Rozpocznij") { commands.start(index) })
        }
        list.append(TileAction("Ustawienia timera") { open(.timer(index)) })
        if index != TimerPreset.dictated { list.append(favorite(.timer(index))) }
        return list + extra
    }

    private func favorite(_ item: Favorite) -> TileAction {
        let store = store, commands = commands, isIn = store.favorites.contains(item)
        let title = if case .stopwatch(let index) = item { stopwatches.title(index) } else if case .timer(let index) = item { store.title(index) } else { "" }
        return TileAction(isIn ? "Usuń z ulubionych" : "Dodaj do ulubionych") {
            store.toggleFavorite(item, title: title)
            if !isIn { commands.say("Dodano do ulubionych", after: 0.5) }
        }
    }

    // MARK: Stoper

    private func stopwatch(_ index: Int) -> LiveElement {
        let store = stopwatches, commands = commands, position = position, watch = store[index]
        return LiveElement(
            label: { store.title(index) },
            value: { [Self.value(store[index]), position].compactMap { $0 }.joined(separator: ", ") },
            hint: watch.isRunning ? "Stuknij dwukrotnie, aby zatrzymać" : "Stuknij dwukrotnie, aby uruchomić",
            actions: watchActions(index, watch), activate: { commands.toggleWatch(index) },
            onFocus: { commands.focused = .stopwatch(index) }, onScroll: onScroll,
            timeState: "stoper \(index) \(watch.isRunning) \(watch.elapsed) \(watch.laps.count)",
            takesFocus: isLarge && commands.awaited == .stopwatch(index))
    }

    private static func value(_ watch: Stopwatch) -> String {
        let time = watch.time(at: Date()), laps = watch.laps.isEmpty ? "" : ", międzyczasy: \(watch.laps.count)"
        return watch.isRunning ? "biegnie, \(spokenTime(Int(time)))\(laps)" : watch.isEmpty ? "wyzerowany" : "zatrzymany, \(Stopwatch.spoken(time))\(laps)"
    }

    private func watchActions(_ index: Int, _ watch: Stopwatch) -> [TileAction] {
        let store = stopwatches, commands = commands, open = open
        var list = [TileAction(watch.isRunning ? "Zatrzymaj" : watch.isEmpty ? "Uruchom" : "Wznów") { commands.toggleWatch(index) }]
        if watch.isRunning {
            list.append(TileAction("Międzyczas") { store.lap(index) })
            list.append(TileAction("Podaj czas") { store.tell(index) })
        }
        if !watch.isEmpty { list.append(TileAction("Wyzeruj") { store.reset(index) }) }
        if watch.past != nil, watch.isEmpty { list.append(TileAction("Cofnij wyzerowanie") { store.undoReset(index) }) }
        list.append(TileAction("Ustawienia i międzyczasy") { open(.stopwatch(index)) })
        return list + [favorite(.stopwatch(index))] + extra
    }
}

/// Rysunek timera, bez dotyku i VoiceOvera.
struct TimerPicture: View {
    @EnvironmentObject private var store: TimerStore
    @EnvironmentObject private var session: MassageSession
    let index: Int
    let size: TileSize

    private var preset: TimerPreset { store[index] }
    private var running: RunningSession? { session.running?.index == index ? session.running : nil }
    /// Na liście prostokąty, bo rysunki są za duże na wiersz.
    private var style: TileStyle { size == .row ? .block : store.style(index) }

    var body: some View {
        // Cyfry zmieniają się równo z sekundami sesji, więc ekran i VoiceOver podają to samo.
        TimelineView(.periodic(from: running?.tickStart ?? .now, by: running?.isPaused == false ? 1 : 3600)) { context in
            let now = max(context.date, .now)
            TimerFace(style: style, color: store.color(index), progress: running?.progress(at: now),
                      direction: index == TimerPreset.dictated || size == .row ? .right : nil, tick: running?.left(at: now) ?? 0) {
                face(running?.left(at: now))
            }
        }
        .accessibilityHidden(true)
    }

    private func face(_ left: Int?) -> some View {
        VStack(spacing: size == .large ? 8 : 2) {
            if let name = preset.name {
                Text(name).font(size == .large ? .title2.bold() : .headline).lineLimit(size == .row ? 1 : 2).multilineTextAlignment(.center).minimumScaleFactor(0.6)
            }
            HStack {
                Text(left.map(countdown) ?? preset.text)
                    .font(.system(size: size.digits, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .multilineTextAlignment(.center)
                    .minimumScaleFactor(0.3)
                    .lineLimit(style == .ring && left == nil ? 2 : 1)
                if size == .row, let running { Image(systemName: running.isPaused ? "pause.fill" : "hourglass").font(.title2.bold()) }
            }
            if size != .row, let running {
                Image(systemName: running.isPaused ? "pause.fill" : "hourglass").font(size == .large ? .largeTitle.bold() : .headline)
            }
        }
    }
}

/// Rysunek stopera, bez dotyku i VoiceOvera.
struct StopwatchPicture: View {
    @EnvironmentObject private var store: StopwatchStore
    let index: Int
    let size: TileSize

    private var watch: Stopwatch { store[index] }

    var body: some View {
        TimelineView(.periodic(from: .now, by: watch.isRunning ? 0.1 : 3600)) { context in
            let time = watch.time(at: max(context.date, .now))
            TimerTile(color: store.color(index), progress: nil, isActive: watch.isRunning) {
                VStack(spacing: size == .row ? 0 : 4) {
                    if size == .favorite {
                        Image(systemName: "stopwatch").font(.headline)
                        Text(store.title(index)).font(.headline).lineLimit(2).multilineTextAlignment(.center).minimumScaleFactor(0.6)
                    } else {
                        Label(store.title(index), systemImage: "stopwatch").font(size == .row ? .headline : .title3.bold()).lineLimit(1).minimumScaleFactor(0.6)
                    }
                    Text(Stopwatch.text(time)).font(.system(size: size.digits, weight: .bold, design: .rounded)).monospacedDigit()
                        .minimumScaleFactor(0.4).lineLimit(1)
                    if size == .favorite {
                        if !watch.isEmpty { Text(watch.isRunning ? "Biegnie" : "Zatrzymany").font(.subheadline.bold()).lineLimit(1).minimumScaleFactor(0.6) }
                    } else if size == .large {
                        HStack {
                            Text(watch.isRunning ? "Biegnie" : watch.isEmpty ? "Start" : "Zatrzymany")
                            if !watch.laps.isEmpty { Text("Międzyczasy: \(watch.laps.count)") }
                        }
                        .font(.title3.bold())
                    }
                }
            }
        }
        .accessibilityHidden(true)
    }
}

/// Timer albo stoper z listy lub w powiększeniu.
struct TileButton: View {
    @EnvironmentObject private var store: TimerStore
    @EnvironmentObject private var session: MassageSession
    @EnvironmentObject private var stopwatches: StopwatchStore
    @EnvironmentObject private var commands: Commands
    let item: Favorite
    let size: TileSize
    let open: (Route) -> Void
    var extra: [TileAction] = []
    var position: String?
    var onScroll: ((Int) -> String)?

    var body: some View {
        ZStack {
            switch item {
            case .timer(let index): TimerPicture(index: index, size: size)
            case .stopwatch(let index): StopwatchPicture(index: index, size: size)
            }
        }
        .overlay {
            TileLogic(store: store, session: session, stopwatches: stopwatches, commands: commands, open: open, onScroll: onScroll,
                      extra: extra, position: position, isLarge: size == .large).element(item)
        }
    }
}

extension RunningSession {
    func progress(at date: Date) -> Double { preset.seconds > 0 ? elapsed(at: date) / preset.seconds : 1 }

    /// Ten sam czas, który widać na przycisku.
    func spokenLeft(at date: Date) -> String {
        let left = left(at: date)
        return "\(left >= 3600 ? "\(left / 3600) godz. " : "")\(left / 60 % 60) min \(left % 60) s"
    }

    /// Np. 14 min 15 s, wstrzymany, ustawiony na 15 minut.
    func status(at date: Date) -> String { "\(spokenLeft(at: date)), \(isPaused ? "wstrzymany" : "trwa")\(rate > 1 ? ", \(speedText(rate).lowercased())" : ""), ustawiony na \(preset.spoken)" }

    /// Chwila, od której liczone co sekundę odświeżenia ekranu wypadają tuż po zmianie pozostałego czasu.
    var tickStart: Date? {
        resumed.map { $0.addingTimeInterval((elapsed.rounded(.up) - elapsed) / rate + 0.02 - 1) }
    }
}

/// Np. 4:05 albo 1:04:05.
private func countdown(_ left: Int) -> String {
    left >= 3600 ? String(format: "%d:%02d:%02d", left / 3600, left / 60 % 60, left % 60) : String(format: "%d:%02d", left / 60, left % 60)
}


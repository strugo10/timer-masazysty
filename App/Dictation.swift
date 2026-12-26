import AVFoundation
import Speech
import UIKit

/// Słucha jednego polecenia po polsku. Kończy po chwili ciszy albo po ponownym stuknięciu.
@MainActor
final class Dictation: ObservableObject {
    enum Outcome { case heard(String), failed(String), cancelled }

    @Published private(set) var isListening = false
    @Published private(set) var text = ""

    private static let silence = 1.5
    private static let firstWord = 7.0
    private static let longest = 20.0
    private let sounds = SoundPlayer()
    private var wantsEnd = false

    func finish() { wantsEnd = true }

    func listen() async -> Outcome {
        guard !isListening, !KeepAlive.recording else { return .cancelled }
        guard UIApplication.shared.applicationState == .active else { return .failed("Otwórz tiny timer, żeby dyktować") }
        isListening = true
        text = ""
        wantsEnd = false
        defer { isListening = false }
        guard await Self.allowed() else { return .failed("Włącz mikrofon i rozpoznawanie mowy dla tiny timer w Ustawieniach iPhone'a") }
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "pl-PL")), recognizer.isAvailable else {
            return .failed("Rozpoznawanie mowy jest teraz niedostępne. Sprawdź internet")
        }

        KeepAlive.recording = true
        defer { Self.restoreAudio() }
        let audio = AVAudioSession.sharedInstance()
        do {
            try audio.setCategory(.playAndRecord, mode: .default, options: [.mixWithOthers, .defaultToSpeaker, .allowBluetoothA2DP])
            try audio.setActive(true)
        } catch { return .failed("Mikrofon jest zajęty") }
        // Sygnał, że można mówić.
        sounds.play("panelWlaczony")
        try? await Task.sleep(for: .milliseconds(450))

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.requiresOnDeviceRecognition = recognizer.supportsOnDeviceRecognition
        request.contextualStrings = ["ustaw timer na", "minut", "godzinę", "sekund", "kwadrans", "alarm o"]
        let engine = AVAudioEngine()
        guard Self.record(engine, into: request) else { return .failed("Mikrofon nie działa") }
        let state = Heard()
        let task = Self.recognize(recognizer, request, state)

        let began = VibrationRecorder.now
        while !wantsEnd, !state.isFinished {
            try? await Task.sleep(for: .milliseconds(100))
            let now = VibrationRecorder.now
            if state.text != text { text = state.text }
            if text.isEmpty ? now - began > Self.firstWord : now - state.changed > Self.silence { break }
            if now - began > Self.longest { break }
        }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        request.endAudio()
        // Ostatnie słowa mogą się jeszcze poprawić.
        for _ in 0..<15 where !state.isFinished { try? await Task.sleep(for: .milliseconds(100)) }
        task.cancel()
        sounds.play("panelWylaczony")
        try? await Task.sleep(for: .milliseconds(350))
        text = state.text
        if !text.isEmpty { return .heard(text) }
        return .failed(state.isFinished && !wantsEnd ? "Nie rozpoznano mowy. Sprawdź internet i dyktowanie w Ustawieniach iPhone'a" : "Nic nie usłyszałam")
    }

    // MARK: Poza głównym wątkiem

    /// Wynik przychodzi na innym wątku, dlatego chroni go blokada.
    private final class Heard: @unchecked Sendable {
        private let lock = NSLock()
        private var storage = (text: "", changed: 0.0, finished: false)
        var text: String { lock.withLock { storage.text } }
        var changed: Double { lock.withLock { storage.changed } }
        var isFinished: Bool { lock.withLock { storage.finished } }

        func update(_ text: String?, finished: Bool) {
            lock.withLock {
                if let text, !text.isEmpty, text != storage.text { storage.text = text; storage.changed = VibrationRecorder.now }
                if finished { storage.finished = true }
            }
        }
    }

    private nonisolated static func allowed() async -> Bool {
        guard await AVAudioApplication.requestRecordPermission() else { return false }
        return await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0 == .authorized) }
        }
    }

    private nonisolated static func record(_ engine: AVAudioEngine, into request: SFSpeechAudioBufferRecognitionRequest) -> Bool {
        let input = engine.inputNode, format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { return false }
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in request.append(buffer) }
        engine.prepare()
        do { try engine.start() } catch {
            input.removeTap(onBus: 0)
            return false
        }
        return true
    }

    private nonisolated static func recognize(_ recognizer: SFSpeechRecognizer, _ request: SFSpeechAudioBufferRecognitionRequest,
                                              _ state: Heard) -> SFSpeechRecognitionTask {
        recognizer.recognitionTask(with: request) { result, error in
            state.update(result?.bestTranscription.formattedString, finished: error != nil || result?.isFinal == true)
        }
    }

    /// Przywraca dźwięk dla zegara i innych funkcji działających w tle.
    private static func restoreAudio() {
        KeepAlive.recording = false
        let audio = AVAudioSession.sharedInstance()
        if KeepAlive.isOn {
            try? audio.setCategory(.playback, mode: .default, options: .mixWithOthers)
            try? audio.setActive(true)
            KeepAlive.resume()
        } else {
            try? audio.setCategory(.ambient, mode: .default)
        }
    }
}

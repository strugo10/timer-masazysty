import AVFoundation
import CoreMotion

/// Odczytuje wibracje czujnikiem ruchu i mikrofonem naraz. Przechowuje tylko siłę z ostatnich dwóch minut, bez dźwięku.
/// Odczyty przychodzą na innych wątkach, dlatego dostęp do danych chroni blokada.
final class VibrationRecorder {
    struct Motion {
        let time: Double
        let acceleration: Vector
        let gravity: Vector
    }

    enum Disturbance: String {
        case moved = "ruch telefonu", tapped = "stuknięcie", silent = "brak odczytów"
    }

    private static let kept = 120.0

    private let lock = NSLock()
    private var frames: [VibrationChannel: [VibrationFrame]] = [:]
    private var motions: [Motion] = []
    private var tones: [(time: Double, levels: [Double])] = []
    private var tunedTo: Double?
    private let motion = CMMotionManager()
    private let queue = OperationQueue()
    private var engine: AVAudioEngine?

    /// Ton silnika opaski, do którego dostraja się wąskie pasmo.
    var tuned: Double? {
        get { lock.withLock { tunedTo } }
        set { lock.withLock { tunedTo = newValue; frames[.tuned] = nil } }
    }

    static var now: Double { ProcessInfo.processInfo.systemUptime }

    /// Zwraca fałsz, gdy mikrofon nie działa; czujnik ruchu pracuje wtedy sam.
    func start(microphone: Bool) -> Bool {
        stop()
        startMotion()
        return microphone && startMicrophone()
    }

    func stop() {
        motion.stopDeviceMotionUpdates()
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        engine = nil
        lock.withLock { frames = [:]; motions = []; tones = [] }
    }

    private func startMotion() {
        queue.maxConcurrentOperationCount = 1
        motion.deviceMotionUpdateInterval = 0.01
        var last: Vector?
        motion.startDeviceMotionUpdates(to: queue) { [weak self] data, _ in
            guard let self, let data else { return }
            let sample = MotionSample(data)
            // Różnica kolejnych odczytów usuwa powolny ruch, a zostawia drgania.
            let value = last.map { (sample.acceleration + $0 * -1).length } ?? 0
            last = sample.acceleration
            self.lock.withLock {
                self.motions.append(Motion(time: data.timestamp, acceleration: sample.acceleration, gravity: sample.gravity))
                if let first = self.motions.first, data.timestamp - first.time > Self.kept + 10 {
                    // Po przerwie w odczytach może ich być mniej.
                    self.motions.removeFirst(min(1000, self.motions.count))
                }
            }
            self.append([(.motion, VibrationFrame(time: data.timestamp, value: value))])
        }
    }

    private func startMicrophone() -> Bool {
        let engine = AVAudioEngine()
        let input = engine.inputNode, format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { return false }
        let rate = format.sampleRate
        var used = tuned
        var bands = MicrophoneBands(rate: rate, tuned: used), meter = ToneMeter(rate: rate)
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, when in
            guard let self, let samples = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return }
            let wanted = self.tuned
            if wanted != used {
                used = wanted
                bands = MicrophoneBands(rate: rate, tuned: wanted)
            }
            let time = AVAudioTime.seconds(forHostTime: when.hostTime)
            let data = UnsafeBufferPointer(start: samples, count: Int(buffer.frameLength))
            self.append(bands.add(data, time: time))
            let levels = meter.add(data, time: time)
            self.lock.withLock {
                self.tones += levels
                if self.tones.count > 2600 { self.tones.removeFirst(200) }
            }
        }
        engine.prepare()
        do { try engine.start() } catch {
            input.removeTap(onBus: 0)
            return false
        }
        self.engine = engine
        return true
    }

    private func append(_ new: [(VibrationChannel, VibrationFrame)]) {
        lock.withLock {
            for (channel, frame) in new {
                frames[channel, default: []].append(frame)
                if let list = frames[channel], let first = list.first, frame.time - first.time > Self.kept + 10 {
                    frames[channel] = Array(list.dropFirst(1000))
                }
            }
        }
    }

    func frames(from start: Double, to end: Double) -> [VibrationChannel: [VibrationFrame]] {
        lock.withLock { frames }.mapValues { list in list.filter { $0.time >= start && $0.time <= end } }
    }

    func tones(from start: Double, to end: Double) -> [[Double]] {
        lock.withLock { tones }.filter { $0.time >= start && $0.time <= end }.map(\.levels)
    }

    /// Położenie telefonu w ostatnich odczytach.
    func gravity() -> Vector? {
        let last = lock.withLock { motions.suffix(30) }
        return last.isEmpty ? nil : last.map(\.gravity).reduce(Vector(), +) * (1 / Double(last.count))
    }

    /// Czy ktoś poruszył telefonem albo w niego stuknął. `rest` to położenie przed pomiarem.
    /// Wibracja opaski jest szybka i słaba, więc w średniej z 0,1 s prawie znika.
    func disturbance(from start: Double, to end: Double, rest: Vector?, tapLimit: Double, moveLimit: Double = 0.05) -> Disturbance? {
        let part = lock.withLock { motions }.filter { $0.time >= start && $0.time <= end }
        guard Double(part.count) > (end - start) * 50 else { return .silent }
        if let rest, part.contains(where: { $0.gravity.angle(to: rest) > 5 }) { return .moved }
        if Self.sway(part) > moveLimit { return .moved }
        return part.contains { $0.acceleration.length > tapLimit } ? .tapped : nil
    }

    /// Największe średnie przyspieszenie z 0,1 s, w g.
    private static func sway(_ part: [Motion]) -> Double {
        stride(from: 0, to: part.count - 10, by: 5).map { index in
            (part[index..<index + 10].map(\.acceleration).reduce(Vector(), +) * 0.1).length
        }.max() ?? 0
    }

    func sway(from start: Double, to end: Double) -> Double {
        Self.sway(lock.withLock { motions }.filter { $0.time >= start && $0.time <= end })
    }

    /// Najsilniejsze zwykłe drgania w podanym czasie, w g. Od nich zależy, co uznać za stuknięcie.
    func shake(from start: Double, to end: Double) -> Double {
        VibrationAnalysis.percentile(lock.withLock { motions }.filter { $0.time >= start && $0.time <= end }.map(\.acceleration.length), 0.98)
    }
}

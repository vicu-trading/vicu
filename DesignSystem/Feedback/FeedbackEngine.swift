import AVFAudio
import CoreHaptics
import UIKit

@MainActor
protocol FeedbackOutput: AnyObject {
    func prepare(sounds: Bool, haptics: Bool)
    func prepareHaptics()
    func stopChart()
    func play(_ pattern: FeedbackPattern)
    func suspend()
}

@MainActor
final class FeedbackEngine: FeedbackOutput {
    private let sound = SoundEngine()
    private lazy var haptic = CHHapticEngine.capabilitiesForHardware().supportsHaptics ? HapticEngine() : nil

    func prepare(sounds: Bool, haptics: Bool) {
        if sounds { sound.prepare() } else { sound.stop() }
        if haptics { haptic?.prepare() } else { haptic?.stop() }
    }

    func play(_ pattern: FeedbackPattern) {
        if let tone = pattern.sound { sound.play(tone, volume: pattern.volume) }
        guard let pulse = pattern.haptic else { return }
        if pattern.group == .chart && pulse != .scrub { haptic?.warmChart() }
        haptic?.play(pulse, strength: pattern.strength)
    }

    func prepareHaptics() { haptic?.prepare() }

    func stopChart() { haptic?.stopChart() }

    func suspend() {
        sound.stop()
        haptic?.stop()
    }
}

private final class SoundEngine: Sendable {
    private let queue: DispatchQueue
    private let bank: Bank

    private final class Bank: @unchecked Sendable {
        private static let voices = 2

        private let queue: DispatchQueue
        private var players: [FeedbackSound: [AVAudioPlayer]] = [:]
        private var isActive = false
        private var resetObserver: (any NSObjectProtocol)?

        init(queue: DispatchQueue) {
            self.queue = queue
            resetObserver = NotificationCenter.default.addObserver(
                forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: nil
            ) { [weak self] _ in
                queue.async { [weak self] in self?.reload() }
            }
        }

        deinit {
            if let resetObserver { NotificationCenter.default.removeObserver(resetObserver) }
        }

        func activate() {
            dispatchPrecondition(condition: .onQueue(queue))
            do {
                try AVAudioSession.sharedInstance().setCategory(.ambient)
                isActive = true
                for sound in FeedbackSound.allCases { load(sound) }
            } catch {
                isActive = false
            }
        }

        func play(_ sound: FeedbackSound, volume: Float) {
            dispatchPrecondition(condition: .onQueue(queue))
            guard isActive, let voices = players[sound],
                  let player = voices.first(where: { !$0.isPlaying }) ?? voices.max(by: { $0.currentTime < $1.currentTime })
            else { return }
            player.currentTime = 0
            player.volume = volume
            if !player.play() {
                players[sound] = nil
                load(sound)
            }
        }

        func deactivate() {
            dispatchPrecondition(condition: .onQueue(queue))
            isActive = false
            for player in players.values.joined() { player.stop() }
        }

        private func reload() {
            players.removeAll()
            if isActive { activate() }
        }

        private func load(_ sound: FeedbackSound) {
            if players[sound] == nil, let url = sound.url, let data = try? Data(contentsOf: url) {
                players[sound] = (0..<Self.voices).compactMap { _ in try? AVAudioPlayer(data: data) }
            }
            for player in players[sound] ?? [] where !player.isPlaying { player.prepareToPlay() }
        }
    }

    init() {
        let queue = DispatchQueue(label: "vicu.feedback.audio", qos: .userInteractive)
        self.queue = queue
        bank = Bank(queue: queue)
    }

    func prepare() {
        queue.async { [bank] in bank.activate() }
    }

    func play(_ sound: FeedbackSound, volume: Float) {
        let deadline = DispatchTime.now() + .milliseconds(70)
        queue.async { [bank] in
            guard DispatchTime.now() <= deadline else { return }
            bank.play(sound, volume: volume)
        }
    }

    func stop() {
        queue.async { [bank] in bank.deactivate() }
    }
}

@MainActor
private final class HapticEngine {
    private let micro = UIImpactFeedbackGenerator(style: .light)
    private let standard = UIImpactFeedbackGenerator(style: .medium)
    private let firm = UIImpactFeedbackGenerator(style: .heavy)
    private let notification = UINotificationFeedbackGenerator()
    private var sequence: Task<Void, Never>?
    private var core: CHHapticEngine?
    private var chartPlayer: (any CHHapticAdvancedPatternPlayer)?
    private var chartTask: Task<Void, Never>?
    private var chartDeadline = ContinuousClock.now
    private static let chartIdleTimeout: Duration = .milliseconds(110)
    private var chartFallsBack = false

    func prepare() {
        micro.prepare()
        standard.prepare()
        firm.prepare()
    }

    func stop() {
        stopChart()
        sequence?.cancel()
        sequence = nil
    }

    func play(_ pulse: FeedbackHaptic, strength: HapticStrength) {
        switch pulse {
        case .scrub:
            guard sequence == nil else { return }
            continueChart(strength)
        case .success, .warning, .error:
            stop()
            if let steps = pulse.sequence(at: strength) {
                run(steps.pulses.map { $0.impact(at: strength) }, every: steps.interval)
            } else {
                notify(pulse)
            }
        case .selection, .micro, .tick, .light, .firm:
            guard sequence == nil else { return }
            if let steps = pulse.sequence(at: strength) {
                run(steps.pulses.map { $0.impact(at: strength) }, every: steps.interval)
            } else {
                impact(pulse.impact(at: strength))
            }
        }
    }

    func stopChart() {
        chartTask?.cancel()
        chartTask = nil
        try? chartPlayer?.stop(atTime: CHHapticTimeImmediate)
        chartPlayer = nil
    }

    func warmChart() {
        if chartTask != nil {
            chartDeadline = .now + Self.chartIdleTimeout
            return
        }
        chartFallsBack = false
        guard let engine = try? resolveCore() else { return }
        engine.start { @Sendable _ in }
    }

    private func resolveCore() throws -> CHHapticEngine {
        if let core { return core }
        let engine = try CHHapticEngine()
        engine.playsHapticsOnly = true
        engine.isAutoShutdownEnabled = true
        engine.stoppedHandler = { @Sendable [weak self] _ in
            Task { @MainActor in self?.stopChart() }
        }
        engine.resetHandler = { @Sendable [weak self] in
            Task { @MainActor in self?.stopChart() }
        }
        core = engine
        return engine
    }

    private func continueChart(_ strength: HapticStrength) {
        if chartFallsBack {
            impact(FeedbackHaptic.micro.impact(at: strength))
            return
        }
        chartDeadline = .now + Self.chartIdleTimeout
        guard chartTask == nil else { return }
        chartTask = Task { [weak self] in
            await self?.runChart(strength)
            guard !Task.isCancelled else { return }
            self?.stopChart()
        }
    }

    private func runChart(_ strength: HapticStrength) async {
        do {
            let engine = try resolveCore()
            try await engine.start()
            guard !Task.isCancelled, ContinuousClock.now < chartDeadline else { return }
            let event = CHHapticEvent(eventType: .hapticContinuous, parameters: [
                .init(parameterID: .hapticIntensity, value: Float(FeedbackHaptic.scrub.impact(at: strength).intensity)),
                .init(parameterID: .hapticSharpness, value: 0.32)
            ], relativeTime: 0, duration: 30)
            let player = try engine.makeAdvancedPlayer(with: CHHapticPattern(events: [event], parameters: []))
            player.loopEnabled = true
            try player.start(atTime: CHHapticTimeImmediate)
            chartPlayer = player
            while !Task.isCancelled && ContinuousClock.now < chartDeadline {
                try await Task.sleep(until: chartDeadline, clock: .continuous)
            }
        } catch {
            guard !Task.isCancelled else { return }
            core = nil
            chartFallsBack = true
            if ContinuousClock.now < chartDeadline { impact(FeedbackHaptic.micro.impact(at: strength)) }
        }
    }

    private func run(_ impacts: [HapticImpact], every interval: TimeInterval) {
        sequence = Task { [weak self] in
            await self?.perform(impacts, every: interval)
            guard !Task.isCancelled else { return }
            self?.sequence = nil
        }
    }

    private func perform(_ impacts: [HapticImpact], every interval: TimeInterval) async {
        do {
            let engine = try resolveCore()
            try await engine.start()
            guard !Task.isCancelled else { return }
            let player = try engine.makePlayer(with: Self.pattern(impacts, every: interval))
            try player.start(atTime: CHHapticTimeImmediate)
            try? await Task.sleep(for: .seconds(interval * Double(impacts.count - 1) + (impacts.last?.body ?? 0)))
            if Task.isCancelled { try? player.stop(atTime: CHHapticTimeImmediate) }
        } catch {
            guard !Task.isCancelled else { return }
            core = nil
            for (index, next) in impacts.enumerated() {
                if index > 0 { try? await Task.sleep(for: .seconds(interval)) }
                guard !Task.isCancelled else { return }
                impact(next)
            }
        }
    }

    private static func pattern(_ impacts: [HapticImpact], every interval: TimeInterval) throws -> CHHapticPattern {
        let events = impacts.enumerated().flatMap { index, impact in
            let time = interval * Double(index)
            let intensity = CHHapticEventParameter(parameterID: .hapticIntensity, value: Float(impact.intensity))
            let hit = CHHapticEvent(eventType: .hapticTransient, parameters: [
                intensity, .init(parameterID: .hapticSharpness, value: 0.4)
            ], relativeTime: time)
            guard impact.body > 0 else { return [hit] }
            return [hit, CHHapticEvent(eventType: .hapticContinuous, parameters: [
                intensity, .init(parameterID: .hapticSharpness, value: 0.25)
            ], relativeTime: time, duration: impact.body)]
        }
        return try CHHapticPattern(events: events, parameters: [])
    }

    private func notify(_ pulse: FeedbackHaptic) {
        switch pulse {
        case .success: notification.notificationOccurred(.success)
        case .warning: notification.notificationOccurred(.warning)
        default: notification.notificationOccurred(.error)
        }
    }

    private func impact(_ impact: HapticImpact) {
        let generator = switch impact.weight {
        case .light: micro
        case .medium: standard
        case .heavy: firm
        }
        generator.impactOccurred(intensity: impact.intensity)
        generator.prepare()
    }
}

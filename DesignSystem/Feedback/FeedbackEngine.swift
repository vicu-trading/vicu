import AVFAudio
import CoreHaptics
import UIKit

@MainActor
protocol FeedbackOutput: AnyObject {
    func prepare(sounds: Bool, haptics: Bool)
    func prepareHaptics()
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
        if let pulse = pattern.haptic { haptic?.play(pulse, strength: pattern.strength) }
    }

    func prepareHaptics() { haptic?.prepare() }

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
    private let soft = UIImpactFeedbackGenerator(style: .soft)
    private let micro = UIImpactFeedbackGenerator(style: .light)
    private let standard = UIImpactFeedbackGenerator(style: .medium)
    private let firm = UIImpactFeedbackGenerator(style: .heavy)
    private let notification = UINotificationFeedbackGenerator()
    private var sequence: Task<Void, Never>?

    func prepare() {
        soft.prepare()
        micro.prepare()
        standard.prepare()
        firm.prepare()
    }

    func stop() {
        sequence?.cancel()
        sequence = nil
    }

    func play(_ pulse: FeedbackHaptic, strength: HapticStrength) {
        switch pulse {
        case .success, .warning, .error:
            stop()
            if strength != .strong, let steps = pulse.reducedSequence {
                run(steps.first, then: steps.remaining, every: steps.interval, strength: strength)
            } else {
                notify(pulse)
            }
        case .selection, .micro, .tick, .light, .firm:
            guard sequence == nil else { return }
            impact(pulse, strength: strength)
        }
    }

    private func run(
        _ first: FeedbackHaptic, then remaining: [FeedbackHaptic], every interval: Duration, strength: HapticStrength
    ) {
        impact(first, strength: strength)
        sequence = Task { [weak self] in
            for next in remaining {
                try? await Task.sleep(for: interval)
                guard !Task.isCancelled else { return }
                self?.impact(next, strength: strength)
            }
            self?.sequence = nil
        }
    }

    private func notify(_ pulse: FeedbackHaptic) {
        switch pulse {
        case .success: notification.notificationOccurred(.success)
        case .warning: notification.notificationOccurred(.warning)
        default: notification.notificationOccurred(.error)
        }
    }

    private func impact(_ pulse: FeedbackHaptic, strength: HapticStrength) {
        let generator = generator(for: pulse, strength: strength)
        generator.impactOccurred(intensity: pulse.intensity(at: strength))
        generator.prepare()
    }

    private func generator(for pulse: FeedbackHaptic, strength: HapticStrength) -> UIImpactFeedbackGenerator {
        switch (pulse, strength) {
        case (.micro, .strong): micro
        case (.micro, _): soft
        case (.firm, .strong): firm
        case (.firm, .medium), (_, .strong): standard
        case (.firm, .light), (_, .medium): micro
        case (_, .light): soft
        }
    }
}

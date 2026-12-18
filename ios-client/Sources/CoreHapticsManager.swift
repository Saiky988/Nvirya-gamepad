import Foundation
import UIKit
import CoreHaptics
import AudioToolbox

enum HapticGroup {
    case face
    case dpad
    case shoulder
    case stickEdge
    case system
}

/// Core Haptics engine for bidirectional game rumble forwarding + per-group button feedback + optional micro-click audio.
final class CoreHapticsManager {
    private var engine: CHHapticEngine?
    private let supportsHaptics: Bool
    private let lightImpact = UIImpactFeedbackGenerator(style: .light)
    private let mediumImpact = UIImpactFeedbackGenerator(style: .medium)
    private let rigidImpact = UIImpactFeedbackGenerator(style: .rigid)

    init() {
        self.supportsHaptics = CHHapticEngine.capabilitiesForHardware().supportsHaptics
        prepareEngine()
        lightImpact.prepare()
        mediumImpact.prepare()
        rigidImpact.prepare()
    }

    private func prepareEngine() {
        guard supportsHaptics else { return }
        do {
            let eng = try CHHapticEngine()
            eng.resetHandler = { [weak self] in
                try? self?.engine?.start()
            }
            try eng.start()
            self.engine = eng
        } catch {
            self.engine = nil
        }
    }

    func playButtonTap(group: HapticGroup, settings: ControllerSettings) {
        if settings.microClickAudioEnabled {
            AudioServicesPlaySystemSound(1104)
        }
        guard settings.hapticsEnabled else { return }
        let intensity = settings.hapticIntensity(for: group)
        guard intensity > 0.02 else { return }

        switch group {
        case .face:
            lightImpact.impactOccurred(intensity: CGFloat(intensity))
            lightImpact.prepare()
        case .dpad:
            mediumImpact.impactOccurred(intensity: CGFloat(intensity * 0.85))
            mediumImpact.prepare()
        case .shoulder:
            rigidImpact.impactOccurred(intensity: CGFloat(intensity))
            rigidImpact.prepare()
        case .stickEdge:
            lightImpact.impactOccurred(intensity: CGFloat(intensity * 0.55))
            lightImpact.prepare()
        case .system:
            lightImpact.impactOccurred(intensity: CGFloat(intensity * 0.7))
            lightImpact.prepare()
        }
    }

    /// Plays bidirectional game rumble (low-frequency heavy motor + high-frequency buzz motor) via Core Haptics.
    func playRumble(lowFreq: UInt8, highFreq: UInt8, durationMs: UInt16, masterGain: Double) {
        guard masterGain > 0.02 else { return }
        let lowNorm = min(max(Double(lowFreq) / 255.0 * masterGain, 0.0), 1.0)
        let highNorm = min(max(Double(highFreq) / 255.0 * masterGain, 0.0), 1.0)
        let combined = max(lowNorm, highNorm)
        guard combined > 0.02 else { return }

        guard supportsHaptics, let engine else {
            rigidImpact.impactOccurred(intensity: CGFloat(combined))
            return
        }

        let duration = min(max(Double(durationMs) / 1000.0, 0.05), 1.5)
        let sharpness = Float(min(max(0.25 + (highNorm - lowNorm) * 0.55, 0.1), 0.95))

        let continuousEvent = CHHapticEvent(
            eventType: .hapticContinuous,
            parameters: [
                CHHapticEventParameter(parameterID: .hapticIntensity, value: Float(combined)),
                CHHapticEventParameter(parameterID: .hapticSharpness, value: sharpness)
            ],
            relativeTime: 0,
            duration: duration
        )

        let transientKick = CHHapticEvent(
            eventType: .hapticTransient,
            parameters: [
                CHHapticEventParameter(parameterID: .hapticIntensity, value: Float(min(combined * 1.1, 1.0))),
                CHHapticEventParameter(parameterID: .hapticSharpness, value: sharpness)
            ],
            relativeTime: 0
        )

        do {
            try engine.start()
            let pattern = try CHHapticPattern(events: [transientKick, continuousEvent], parameters: [])
            let player = try engine.makePlayer(withPattern: pattern)
            try player.start(atTime: CHHapticTimeImmediate)
        } catch {
            rigidImpact.impactOccurred(intensity: CGFloat(combined))
        }
    }
}

import Combine
import CoreHaptics
import Foundation
import GameController
import UIKit

/// Bluetooth controller discovery + input model.
///
/// Tiago has a Bluetooth controller; Color Splash is still GamePad-touch
/// heavy (painting, cards), so the controller covers sticks/buttons while
/// the touch overlay covers the GamePad screen. This model is what the
/// runtime will poll each frame once linked (Phase 3/4); SDL3 may own the
/// actual device handling there, but the mapping shape stays this.
@MainActor
final class ControllerManager: ObservableObject {
    /// Wii U GamePad buttons the game can read.
    enum Button: String, CaseIterable {
        case a, b, x, y
        case l, r, zl, zr
        case plus, minus
        case dpadUp, dpadDown, dpadLeft, dpadRight
        case leftStickClick, rightStickClick
    }

    struct Stick: Equatable {
        var x: Float = 0
        var y: Float = 0
    }

    struct Snapshot: Equatable {
        var pressed: Set<Button> = []
        var leftStick = Stick()
        var rightStick = Stick()
    }

    @Published private(set) var controllerName: String?
    @Published private(set) var snapshot = Snapshot()

    private var observers: [NSObjectProtocol] = []
    private weak var currentController: GCController?
    private var hapticEngine: CHHapticEngine?

    init() {
        let center = NotificationCenter.default
        observers.append(center.addObserver(
            forName: .GCControllerDidConnect, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        })
        observers.append(center.addObserver(
            forName: .GCControllerDidDisconnect, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        })
        refresh()
    }

    deinit {
        observers.forEach { NotificationCenter.default.removeObserver($0) }
    }

    var isConnected: Bool { controllerName != nil }

    private func refresh() {
        guard let controller = GCController.controllers().first else {
            controllerName = nil
            snapshot = Snapshot()
            currentController = nil
            hapticEngine = nil
            return
        }
        controllerName = controller.vendorName ?? "Controller"
        currentController = controller
        hapticEngine = nil
        attachHandlers(to: controller)
    }

    /// Plays a GamePad rumble pattern from the runtime (bridge callback):
    /// `bits` 1/120 s steps, LSB first; bits == 0 stops. Consecutive
    /// on-bits merge into one continuous haptic event. Controllers
    /// without haptics fall back to a single impact pulse.
    func playRumble(pattern: [UInt8], bits: Int) {
        guard bits > 0 else {
            try? hapticEngine?.stop()
            return
        }
        func isOn(_ step: Int) -> Bool {
            let byte = step / 8
            return byte < pattern.count && (pattern[byte] >> UInt8(step % 8)) & 1 == 1
        }
        guard (0..<bits).contains(where: isOn) else { return }

        if hapticEngine == nil {
            hapticEngine = currentController?.haptics?.createEngine(withLocality: .default)
            try? hapticEngine?.start()
        }
        guard let engine = hapticEngine else {
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            return
        }
        var events: [CHHapticEvent] = []
        var step = 0
        while step < bits {
            guard isOn(step) else {
                step += 1
                continue
            }
            let start = step
            while step < bits, isOn(step) { step += 1 }
            events.append(CHHapticEvent(
                eventType: .hapticContinuous,
                parameters: [
                    CHHapticEventParameter(parameterID: .hapticIntensity, value: 1),
                    CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.5),
                ],
                relativeTime: Double(start) / 120,
                duration: Double(step - start) / 120))
        }
        do {
            let player = try engine.makePlayer(with: CHHapticPattern(events: events, parameters: []))
            try player.start(atTime: CHHapticTimeImmediate)
        } catch {
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        }
    }

    private func attachHandlers(to controller: GCController) {
        guard let pad = controller.extendedGamepad else { return }

        // Standard mapping: face buttons keep their labels (note Wii U and
        // Xbox swap A/B and X/Y positions; label mapping matches what the
        // game prompts show for Nintendo-layout controllers, and Phase 4
        // adds a swap toggle in Config for Xbox-layout pads).
        let mapping: [(GCControllerButtonInput, Button)] = [
            (pad.buttonA, .a), (pad.buttonB, .b),
            (pad.buttonX, .x), (pad.buttonY, .y),
            (pad.leftShoulder, .l), (pad.rightShoulder, .r),
            (pad.leftTrigger, .zl), (pad.rightTrigger, .zr),
            (pad.dpad.up, .dpadUp), (pad.dpad.down, .dpadDown),
            (pad.dpad.left, .dpadLeft), (pad.dpad.right, .dpadRight),
        ]
        for (input, button) in mapping {
            input.valueChangedHandler = { [weak self] _, _, pressed in
                Task { @MainActor in
                    guard let self else { return }
                    if pressed {
                        self.snapshot.pressed.insert(button)
                    } else {
                        self.snapshot.pressed.remove(button)
                    }
                }
            }
        }
        // Optional inputs vary by controller: menu = Plus, options = Minus,
        // thumbstick clicks where the hardware has them.
        let optionalMapping: [(GCControllerButtonInput?, Button)] = [
            (pad.buttonMenu, .plus),
            (pad.buttonOptions, .minus),
            (pad.leftThumbstickButton, .leftStickClick),
            (pad.rightThumbstickButton, .rightStickClick),
        ]
        for (input, button) in optionalMapping {
            input?.valueChangedHandler = { [weak self] _, _, pressed in
                Task { @MainActor in
                    guard let self else { return }
                    if pressed {
                        self.snapshot.pressed.insert(button)
                    } else {
                        self.snapshot.pressed.remove(button)
                    }
                }
            }
        }
        pad.leftThumbstick.valueChangedHandler = { [weak self] _, x, y in
            Task { @MainActor in self?.snapshot.leftStick = Stick(x: x, y: y) }
        }
        pad.rightThumbstick.valueChangedHandler = { [weak self] _, x, y in
            Task { @MainActor in self?.snapshot.rightStick = Stick(x: x, y: y) }
        }
    }
}

extension ControllerManager.Snapshot {
    /// VPAD button bits for ps_ios_set_pad, matching the enum in
    /// Paint Splash runtime/src/input.h (VPADStatus.hold values).
    var vpadButtons: UInt32 {
        var bits: UInt32 = 0
        for button in pressed {
            switch button {
            case .a: bits |= 0x8000
            case .b: bits |= 0x4000
            case .x: bits |= 0x2000
            case .y: bits |= 0x1000
            case .l: bits |= 0x0020
            case .r: bits |= 0x0010
            case .zl: bits |= 0x0080
            case .zr: bits |= 0x0040
            case .plus: bits |= 0x0008
            case .minus: bits |= 0x0004
            case .dpadUp: bits |= 0x0200
            case .dpadDown: bits |= 0x0100
            case .dpadLeft: bits |= 0x0800
            case .dpadRight: bits |= 0x0400
            case .leftStickClick: bits |= 0x0004_0000
            case .rightStickClick: bits |= 0x0002_0000
            }
        }
        return bits
    }
}

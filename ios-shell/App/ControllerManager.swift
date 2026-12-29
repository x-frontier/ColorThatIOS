import Combine
import Foundation
import GameController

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
            return
        }
        controllerName = controller.vendorName ?? "Controller"
        attachHandlers(to: controller)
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

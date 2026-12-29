import SwiftUI

/// Input status strip. Controller discovery/mapping lives in
/// ControllerManager and the touch surface in ContentView +
/// GamePadTouchModel; this view shows live state for on-device testing
/// before the runtime is linked (Phase 3/4).
struct InputPlaceholderView: View {
    @ObservedObject var controller: ControllerManager

    var body: some View {
        VStack(spacing: 4) {
            Text(controller.controllerName.map { "Controller: \($0)" }
                 ?? "No controller connected (touch only)")
                .font(.caption)
            Text(pressedLabel)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    private var pressedLabel: String {
        let names = controller.snapshot.pressed.map { $0.rawValue }.sorted()
        return names.isEmpty
            ? "No buttons pressed"
            : "Pressed: \(names.joined(separator: ", "))"
    }
}

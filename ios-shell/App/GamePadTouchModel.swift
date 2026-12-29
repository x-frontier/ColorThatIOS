import CoreGraphics
import Foundation

/// Touch GamePad overlay layout model.
///
/// Color Splash drives painting, battle cards and cutouts from the Wii U
/// GamePad touchscreen, so on iPhone the GamePad screen is a touch surface
/// (one-screen layout: TV view main, GamePad view as a toggleable overlay
/// or picture-in-picture strip — final layout is Phase 4, tuned on device).
///
/// Coordinates are normalised to 0...1 in GamePad-screen space so the
/// runtime can scale to the GamePad's 854x480 panel without knowing the
/// phone's resolution.
struct GamePadTouch: Equatable {
    /// Normalised position, origin top-left, 0...1 on both axes.
    var x: Double
    var y: Double
    var isDown: Bool

    static let gamePadPixelWidth = 854.0
    static let gamePadPixelHeight = 480.0

    var pixelX: Double { x * Self.gamePadPixelWidth }
    var pixelY: Double { y * Self.gamePadPixelHeight }
}

enum GamePadLayout {
    /// Where the GamePad surface sits relative to the TV view.
    enum Mode: String, CaseIterable {
        /// GamePad hidden; TV view fullscreen (controller play).
        case hidden
        /// Small GamePad strip along the bottom, always touchable.
        case strip
        /// GamePad large overlay; TV view shrinks (painting/cards).
        case overlay
        /// GamePad fullscreen (cutout puzzles).
        case fullscreen
    }

    /// Fraction of screen height the GamePad surface occupies per mode.
    static func heightFraction(for mode: Mode) -> Double {
        switch mode {
        case .hidden: return 0
        case .strip: return 0.28
        case .overlay: return 0.62
        case .fullscreen: return 1.0
        }
    }

    /// Converts a touch location inside the GamePad surface view into
    /// normalised GamePad coordinates, clamped to the surface.
    static func normalisedTouch(location: CGPoint, in size: CGSize, isDown: Bool) -> GamePadTouch {
        let x = size.width > 0 ? Double(location.x / size.width) : 0
        let y = size.height > 0 ? Double(location.y / size.height) : 0
        return GamePadTouch(
            x: min(max(x, 0), 1),
            y: min(max(y, 0), 1),
            isDown: isDown)
    }
}

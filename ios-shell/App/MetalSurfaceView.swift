import QuartzCore
import SwiftUI
import UIKit

/// The render surface: a UIView backed by a CAMetalLayer, handed to the
/// Paint Splash runtime via ps_ios_set_surface (MoltenVK presents into
/// it). Replaces the Phase 1b MetalPlaceholderView clear-colour proof.
///
/// Layout follows GamePadLayout.Mode (one-screen iPhone layout, TV main
/// + GamePad strip/overlay; docs/IOS_TARGET.md): the TV rect takes the
/// surface above the GamePad fraction, the DRC (GamePad) rect takes the
/// bottom fraction. Fullscreen mode hides the TV picture (tv_w < 0 per
/// the bridge contract) and gives the GamePad the whole surface.
///
/// When the runtime archive is not linked (shell-only build) the bridge
/// calls are no-ops and the layer just shows its dark background colour.
struct MetalSurfaceView: UIViewRepresentable {
    var mode: GamePadLayout.Mode

    func makeUIView(context: Context) -> SurfaceUIView {
        let view = SurfaceUIView()
        view.mode = mode
        return view
    }

    func updateUIView(_ uiView: SurfaceUIView, context: Context) {
        uiView.mode = mode
        uiView.reportSurfaceIfNeeded()
    }

    static func dismantleUIView(_ uiView: SurfaceUIView, coordinator: ()) {
        // Per the bridge contract the layer must stay alive until this
        // call returns; dismantle is the last point where it does.
        RuntimeBridge.shared.setSurface(nil, widthPx: 0, heightPx: 0)
    }

    final class SurfaceUIView: UIView {
        override class var layerClass: AnyClass { CAMetalLayer.self }

        var mode: GamePadLayout.Mode = .strip

        private var metalLayer: CAMetalLayer {
            // layerClass guarantees this cast.
            layer as! CAMetalLayer
        }

        /// Last (size, scale, mode) reported to the runtime. set_surface
        /// blocks until the renderer drops the previous surface, so it
        /// must not be called on every layout pass.
        private var lastReported: (size: CGSize, scale: CGFloat, mode: GamePadLayout.Mode)?

        override init(frame: CGRect) {
            super.init(frame: frame)
            backgroundColor = UIColor(red: 0.05, green: 0.05, blue: 0.08, alpha: 1)
            metalLayer.backgroundColor = backgroundColor?.cgColor
            // The renderer may need non-framebuffer-only access
            // (readback/compute); unknown until the finale link, and
            // false is the safe side for correctness over bandwidth.
            metalLayer.framebufferOnly = false
            isUserInteractionEnabled = false
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError("SurfaceUIView is code-only")
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            reportSurfaceIfNeeded()
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            reportSurfaceIfNeeded()
        }

        func reportSurfaceIfNeeded() {
            let scale = window?.screen.scale ?? UIScreen.main.scale
            let size = bounds.size
            guard size.width > 0, size.height > 0 else { return }
            if let last = lastReported,
               last.size == size, last.scale == scale, last.mode == mode {
                return
            }
            lastReported = (size, scale, mode)

            let widthPx = Int((size.width * scale).rounded())
            let heightPx = Int((size.height * scale).rounded())
            metalLayer.contentsScale = scale
            metalLayer.drawableSize = CGSize(width: widthPx, height: heightPx)

            let bridge = RuntimeBridge.shared
            bridge.setSurface(
                Unmanaged.passUnretained(metalLayer).toOpaque(),
                widthPx: widthPx, heightPx: heightPx)
            let rects = Self.layoutRects(
                surfaceWidthPx: CGFloat(widthPx),
                surfaceHeightPx: CGFloat(heightPx),
                mode: mode)
            bridge.setLayout(
                tv: rects.tv, drc: rects.drc,
                drcVisible: mode != .hidden,
                offTV: mode == .fullscreen)
        }

        /// TV/DRC rects in surface pixels for a layout mode. The DRC
        /// fraction comes from GamePadLayout.heightFraction so the
        /// rendered GamePad picture lines up with the touch strip.
        static func layoutRects(
            surfaceWidthPx: CGFloat, surfaceHeightPx: CGFloat, mode: GamePadLayout.Mode
        ) -> (tv: CGRect, drc: CGRect) {
            let drcHeight = surfaceHeightPx * CGFloat(GamePadLayout.heightFraction(for: mode))
            switch mode {
            case .hidden:
                return (
                    tv: CGRect(x: 0, y: 0, width: surfaceWidthPx, height: surfaceHeightPx),
                    drc: .zero)
            case .fullscreen:
                // tv_w < 0 hides the TV picture (bridge contract).
                return (
                    tv: CGRect(x: 0, y: 0, width: -1, height: 0),
                    drc: CGRect(x: 0, y: 0, width: surfaceWidthPx, height: surfaceHeightPx))
            case .strip, .overlay:
                return (
                    tv: CGRect(
                        x: 0, y: 0, width: surfaceWidthPx,
                        height: surfaceHeightPx - drcHeight),
                    drc: CGRect(
                        x: 0, y: surfaceHeightPx - drcHeight,
                        width: surfaceWidthPx, height: drcHeight))
            }
        }
    }
}

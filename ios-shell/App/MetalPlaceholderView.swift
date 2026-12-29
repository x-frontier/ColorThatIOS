import Foundation
import MetalKit
import SwiftUI

/// Placeholder Metal surface. In the real app this view hosts the
/// SDL3/MoltenVK Vulkan surface driven by the Paint Splash runtime;
/// here it just clears to a slowly cycling colour to prove the surface works.
struct MetalPlaceholderView: UIViewRepresentable {
    func makeCoordinator() -> Renderer { Renderer() }

    func makeUIView(context: Context) -> MTKView {
        let view = MTKView()
        view.device = MTLCreateSystemDefaultDevice()
        view.delegate = context.coordinator
        view.clearColor = MTLClearColor(red: 0.05, green: 0.05, blue: 0.08, alpha: 1)
        view.enableSetNeedsDisplay = false
        view.isPaused = false
        view.preferredFramesPerSecond = 30
        return view
    }

    func updateUIView(_ uiView: MTKView, context: Context) {}

    final class Renderer: NSObject, MTKViewDelegate {
        private var tick: Double = 0

        func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

        func draw(in view: MTKView) {
            tick += 1.0 / 30.0
            let phase = (sin(tick * 0.6) + 1) / 2
            view.clearColor = MTLClearColor(
                red: 0.05 + 0.10 * phase,
                green: 0.05 + 0.06 * phase,
                blue: 0.08 + 0.12 * (1 - phase),
                alpha: 1
            )
            guard let drawable = view.currentDrawable,
                  let descriptor = view.currentRenderPassDescriptor,
                  let queue = view.device?.makeCommandQueue(),
                  let buffer = queue.makeCommandBuffer(),
                  let encoder = buffer.makeRenderCommandEncoder(descriptor: descriptor)
            else { return }
            encoder.endEncoding()
            buffer.present(drawable)
            buffer.commit()
        }
    }
}

import CoreImage
import MetalKit
import SwiftUI

struct MetalImageView: UIViewRepresentable {
    let image: CIImage?

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> MTKView {
        let mtkView = MTKView()
        mtkView.device = RAWProcessingEngine.shared.mtlDevice
        mtkView.delegate = context.coordinator
        mtkView.framebufferOnly = false
        mtkView.isPaused = true
        mtkView.enableSetNeedsDisplay = true
        mtkView.backgroundColor = .black
        mtkView.clearColor = MTLClearColor(red: 0.0, green: 0.0, blue: 0.0, alpha: 1.0)
        mtkView.colorPixelFormat = .bgra8Unorm
        mtkView.clipsToBounds = true
        return mtkView
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: MTKView, context: Context) -> CGSize? {
        CGSize(
            width: proposal.width ?? uiView.bounds.width,
            height: proposal.height ?? uiView.bounds.height
        )
    }

    func updateUIView(_ uiView: MTKView, context: Context) {
        context.coordinator.currentImage = image
        uiView.setNeedsDisplay()
    }

    final class Coordinator: NSObject, MTKViewDelegate {
        var currentImage: CIImage?
        private let commandQueue: MTLCommandQueue?
        private let ciContext: CIContext
        private let colorSpace: CGColorSpace

        override init() {
            let engine = RAWProcessingEngine.shared
            self.commandQueue = engine.mtlDevice?.makeCommandQueue()
            self.ciContext = engine.ciContext
            self.colorSpace = CGColorSpace(name: CGColorSpace.displayP3)
                ?? CGColorSpaceCreateDeviceRGB()
            super.init()
        }

        func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
            view.setNeedsDisplay()
        }

        func draw(in view: MTKView) {
            guard
                let image = currentImage,
                let commandQueue,
                let commandBuffer = commandQueue.makeCommandBuffer(),
                let drawable = view.currentDrawable
            else {
                return
            }

            let drawableSize = view.drawableSize
            guard drawableSize.width > 0, drawableSize.height > 0 else { return }

            let extent = image.extent
            guard !extent.isEmpty, !extent.isInfinite, extent.width > 0, extent.height > 0 else { return }

            let drawableRect = CGRect(origin: .zero, size: drawableSize)

            // Exact aspect-fit centered in drawable
            let scaleX = drawableSize.width / extent.width
            let scaleY = drawableSize.height / extent.height
            let scale = min(scaleX, scaleY)

            let scaledWidth = extent.width * scale
            let scaledHeight = extent.height * scale
            let offsetX = (drawableSize.width - scaledWidth) * 0.5
            let offsetY = (drawableSize.height - scaledHeight) * 0.5

            let transformed = image
                .transformed(by: CGAffineTransform(translationX: -extent.origin.x, y: -extent.origin.y))
                .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
                .transformed(by: CGAffineTransform(translationX: offsetX, y: offsetY))

            let background = CIImage(color: CIColor.black).cropped(to: drawableRect)
            let composited = transformed.composited(over: background).cropped(to: drawableRect)

            ciContext.render(
                composited,
                to: drawable.texture,
                commandBuffer: commandBuffer,
                bounds: drawableRect,
                colorSpace: colorSpace
            )

            commandBuffer.present(drawable)
            commandBuffer.commit()
        }
    }
}

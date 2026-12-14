import AppKit
import CoreGraphics
import EmulatorCore
import Foundation

@MainActor
final class MetalFrameRenderer {
  private let frameView = FrameBitmapView()

  func configure(_ options: Options) { frameView.configure(options) }

  func makeView() -> NSView {
    frameView.translatesAutoresizingMaskIntoConstraints = false
    return frameView
  }

  func display(frame: VideoFrame) {
    frameView.display(frame: frame)
  }

}

@MainActor
private final class FrameBitmapView: NSView {
  private let imageLayer = CALayer()
  private var source = CGSize(width: 320, height: 240)
  private let overlay = ScreenMask()
  private var options = Options()

  func configure(_ value: Options) {
    options = value
    imageLayer.magnificationFilter = value.smooth ? .linear : .nearest
    imageLayer.minificationFilter = imageLayer.magnificationFilter
    overlay.options = value
    overlay.isHidden = !value.crt && value.lines == 0
    overlay.needsDisplay = true
    needsLayout = true
  }

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    wantsLayer = true
    layer?.backgroundColor = NSColor(calibratedWhite: 0.03, alpha: 1.0).cgColor

    imageLayer.contentsGravity = .resize
    imageLayer.magnificationFilter = .nearest
    imageLayer.minificationFilter = .nearest
    layer?.addSublayer(imageLayer)
    addSubview(overlay)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func layout() {
    super.layout()
    let availableBounds = bounds
    guard availableBounds.width > 0, availableBounds.height > 0 else {
      imageLayer.frame = .zero
      return
    }

    let currentFrameSize = options.aspect == 1 ? source : CGSize(width: 320, height: 240)
    var scale = min(
      availableBounds.width / currentFrameSize.width,
      availableBounds.height / currentFrameSize.height
    )
    if options.integer && scale >= 1 { scale = floor(scale) }
    let scaledSize =
      options.aspect == 2
      ? bounds.size
      : CGSize(
        width: currentFrameSize.width * scale,
        height: currentFrameSize.height * scale
      )
    let origin = CGPoint(
      x: floor(availableBounds.midX - scaledSize.width / 2.0),
      y: floor(availableBounds.midY - scaledSize.height / 2.0)
    )
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    imageLayer.frame = CGRect(origin: origin, size: scaledSize)
    overlay.frame = imageLayer.frame
    CATransaction.commit()
  }

  func display(frame: VideoFrame) {
    guard let image = makeImage(from: frame) else {
      return
    }

    CATransaction.begin()
    CATransaction.setDisableActions(true)
    let size = CGSize(width: frame.width, height: frame.height)
    if source != size {
      source = size
      needsLayout = true
    }
    imageLayer.contents = image
    CATransaction.commit()
  }

  private func makeImage(from frame: VideoFrame) -> CGImage? {
    let byteCount = frame.pixels.count
    guard let provider = CGDataProvider(data: NSData(bytes: frame.pixels, length: byteCount)) else {
      return nil
    }

    return CGImage(
      width: frame.width,
      height: frame.height,
      bitsPerComponent: 8,
      bitsPerPixel: 32,
      bytesPerRow: frame.width * 4,
      space: CGColorSpaceCreateDeviceRGB(),
      bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue),
      provider: provider,
      decode: nil,
      shouldInterpolate: false,
      intent: .defaultIntent
    )
  }
}

private final class ScreenMask: NSView {
  var options = Options()
  override func draw(_ dirtyRect: NSRect) {
    guard bounds.width > 0, bounds.height > 0 else { return }
    if options.crt {
      NSGradient(starting: .clear, ending: .black.withAlphaComponent(0.36))?.draw(
        in: bounds, relativeCenterPosition: .zero)
      let colors = [NSColor.red, .green, .blue]
      for x in 0..<Int(bounds.width) {
        colors[x % 3].withAlphaComponent(0.06).setFill()
        NSRect(x: CGFloat(x), y: 0, width: 1, height: bounds.height).fill()
      }
    }
    if options.lines > 0 {
      NSColor.black.withAlphaComponent(options.lines).setFill()
      let step = bounds.height / 240
      for row in 0..<240 {
        NSRect(x: 0, y: CGFloat(row) * step, width: bounds.width, height: step * 0.36).fill()
      }
    }
  }
}

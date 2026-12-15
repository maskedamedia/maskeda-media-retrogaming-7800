import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

extension VideoFrame {
  public func image() -> CGImage? {
    guard width > 0, height > 0, width <= pixels.count / 4,
      pixels.count.isMultiple(of: width * 4), pixels.count / (width * 4) == height,
      let provider = CGDataProvider(data: Data(pixels) as CFData)
    else { return nil }
    return CGImage(
      width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
      bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
      bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue),
      provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
  }

  public func png() throws -> Data {
    let buffer = NSMutableData()
    guard let image = image(),
      let writer = CGImageDestinationCreateWithData(
        buffer, UTType.png.identifier as CFString, 1, nil)
    else { throw CocoaError(.fileWriteUnknown) }
    CGImageDestinationAddImage(writer, image, nil)
    guard CGImageDestinationFinalize(writer) else { throw CocoaError(.fileWriteUnknown) }
    return buffer as Data
  }
}

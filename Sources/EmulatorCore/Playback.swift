import CProSystem
import CryptoKit
import Foundation

/// The upstream core owns one machine and reuses its output buffers on each run.
@MainActor
public enum Playback {
  public struct Frame {
    public let video: VideoFrame
    public let stereo: [Int16]
    public let fps: Double
    public let sampleRate: Double
  }

  public enum Failure: LocalizedError {
    case invalidImage, noFrame
    public var errorDescription: String? {
      switch self {
      case .invalidImage:
        "Choose an uncompressed Atari 7800 cartridge with a valid size and mapper."
      case .noFrame: "The cartridge did not produce a video frame."
      }
    }
  }

  private static var number: UInt64 = 0

  static func prepare(_ data: Data) throws -> Data {
    var image = data
    let header = image.dropFirst().starts(with: "ATARI7800".utf8)
    if !header {
      guard !image.starts(with: "ProSystem".utf8), image.count.isMultiple(of: 4096) else {
        throw Failure.invalidImage
      }
      image = Data(count: 128) + data
      image.replaceSubrange(1..<10, with: "ATARI7800".utf8)
      image[51] = UInt8(truncatingIfNeeded: data.count >> 8)
      image[50] = UInt8(truncatingIfNeeded: data.count >> 16)
      image[54] = data.count > 49152 ? 2 : 0
    }
    guard image.count >= 128 else { throw Failure.invalidImage }
    let size = image[49...52].reduce(0) { $0 * 256 + Int($1) }
    guard [4096, 8192, 16384, 32768, 49152, 65536, 131072, 147456].contains(size),
      [128, 136].contains(image.count - size), image[57] <= 1
    else { throw Failure.invalidImage }
    // Older dumps use other high-byte values. Let the digest database
    // override a size-based default, never select a bank outside the ROM.
    if image[53] != 0 {
      if !(image[53] == 1 && size == 65536 || image[53] == 2 && size == 131072) {
        image[53] = 0
        image[54] = size > 49152 ? 2 : 0
      }
    }
    if size < 65536 { image[54] &= 0xe1 }
    if size > 65536 && image[53] == 0 { image[54] |= 2 }
    // Nine-bank CC2 dumps can put the fixed low bank last. Only rotate
    // when the final vector is blank and bank seven has a high reset address.
    if size == 147456, image[54] & 0x0a == 0x0a {
      let end = 128 + size
      let fixed = end - 16384
      if image[end - 4] == 0, image[end - 3] == 0, image[fixed - 3] >= 0xc0 {
        return image.prefix(128) + image[fixed..<end] + image[128..<fixed]
      }
    }
    return image.prefix(128 + size)
  }

  public enum StateError: LocalizedError {
    case invalid, unavailable, bios
    public var errorDescription: String? {
      switch self {
      case .invalid: "This save is damaged or belongs to a different game or region."
      case .unavailable: "No cartridge is running."
      case .bios: "Choose a 4, 8, 12 or 16 KB BIOS file, or turn off BIOS boot."
      }
    }
  }

  public private(set) static var notice: CartridgeNotice?
  public private(set) static var gameID = ""
  private static var signature = Data()

  public static func open(_ url: URL, region: Int = -1, bios: String = "") throws {
    let handle = try FileHandle(forReadingFrom: url)
    defer { try? handle.close() }
    let image = try prepare(handle.read(upToCount: 147593) ?? Data())
    if !bios.isEmpty {
      let attrs = try FileManager.default.attributesOfItem(atPath: bios)
      guard let size = attrs[.size] as? Int, [4096, 8192, 12288, 16384].contains(size)
      else { throw StateError.bios }
    }
    guard image.withUnsafeBytes({ player_open($0.baseAddress, $0.count, Int32(region), bios) })
    else {
      throw Failure.invalidImage
    }
    notice = CartridgeNotice.identify(image)
    gameID = SHA256.hash(data: image).map { String(format: "%02x", $0) }.joined()
    signature = Data("R7800-v1-\(gameID)-\(region)-".utf8)
    number = 0
  }

  public static func close() {
    player_close()
    notice = nil
    gameID = ""
    signature = Data()
  }

  public static func snapshot() throws -> Data {
    let count = player_state_size()
    guard count > 0 else { throw StateError.unavailable }
    var payload = Data(count: count)
    guard payload.withUnsafeMutableBytes({ player_save($0.baseAddress, count) })
    else { throw StateError.unavailable }
    var result = signature + withUnsafeBytes(of: number.littleEndian) { Data($0) } + payload
    result.append(contentsOf: SHA256.hash(data: result))
    return result
  }

  public static func restore(_ file: Data) throws {
    let count = player_state_size()
    guard count > 0 else { throw StateError.unavailable }
    let offset = signature.count
    guard file.count == offset + 8 + count + 32, file.starts(with: signature),
      file.suffix(32).elementsEqual(SHA256.hash(data: file.dropLast(32))),
      file.withUnsafeBytes({ player_restore($0.baseAddress?.advanced(by: offset + 8), count) })
    else { throw StateError.invalid }
    number = UInt64(
      littleEndian: file.withUnsafeBytes {
        $0.loadUnaligned(fromByteOffset: offset, as: UInt64.self)
      })
  }

  private static func buttons(_ input: RuntimeInputState) -> UInt16 {
    // libretro joypad IDs 0...9. Atari reset starts play, start means pause.
    let keys = [
      input.button1, false, input.start2, input.pause, input.up, input.down,
      input.left, input.right, input.button2, input.start1,
    ]
    var mask: UInt16 = 0
    for i in keys.indices where keys[i] { mask |= 1 << i }
    return mask
  }

  public static func advance(
    _ input: RuntimeInputState = .init(), second: RuntimeInputState = .init(),
    leftB: Bool = false, rightB: Bool = false
  ) throws -> Frame {
    let mask = buttons(input) | (leftB ? 1024 : 0) | (rightB ? 2048 : 0)
    let out = player_run(mask, buttons(second))
    guard let pixels = out.pixels, out.width > 0, out.height > 0 else { throw Failure.noFrame }
    number += 1
    let video = VideoFrame(
      width: Int(out.width), height: Int(out.height),
      pixels: Array(UnsafeBufferPointer(start: pixels, count: Int(out.width * out.height * 4))),
      frameNumber: number)
    return Frame(
      video: video,
      stereo: Array(UnsafeBufferPointer(start: out.stereo, count: out.samples * 2)),
      fps: out.fps, sampleRate: out.rate)
  }
}

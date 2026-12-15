import Foundation
import Testing

@testable import EmulatorCore

@MainActor
@Test func validateCartridgesAndSwitchRegions() throws {
  #expect(throws: Playback.Failure.self) { try Playback.prepare(Data()) }
  #expect(throws: Playback.Failure.self) { try Playback.prepare(Data("ATARI".utf8)) }
  var raw = Data(repeating: 0xea, count: 16384)
  raw.replaceSubrange(0..<3, with: [0x4c, 0, 0xc0])
  raw[16380] = 0
  raw[16381] = 0xc0
  var image = try Playback.prepare(raw)
  #expect(image.count == raw.count + 128)
  #expect(try Playback.prepare(image + Data(count: 8)) == image)
  #expect(throws: Playback.Failure.self) { try Playback.prepare(image.dropLast()) }
  let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  defer {
    Playback.close()
    try? FileManager.default.removeItem(at: file)
  }
  for region in [UInt8(0), 1, 0] {
    image[57] = region
    try image.write(to: file)
    try Playback.open(file)
    let frame = try Playback.advance()
    #expect(frame.fps == (region == 0 ? 60 : 50))
    #expect(frame.video.width == 320)
    #expect(frame.video.pixels.count == frame.video.width * frame.video.height * 4)
    #expect(frame.video.frameNumber == 1)
    #expect(frame.stereo.count == 2 * Int(frame.sampleRate / frame.fps))
    #expect(try Playback.advance().video.frameNumber == 2)
  }
  Playback.close()
  #expect(throws: Playback.Failure.self) { try Playback.advance() }
}

@MainActor
@Test func cc2BankOrderUsesResetVector() throws {
  var image = try Playback.prepare(Data(count: 147456))
  image[54] = 10
  let last = image.count - 16384
  image[last - 3] = 0xff
  image[last] = 42
  let rotated = try Playback.prepare(image)
  #expect(rotated[128] == 42)
  #expect(rotated[rotated.count - 3] == 0xff)
  #expect(try Playback.prepare(rotated) == rotated)
}

@MainActor
@Test func savesValidateIdentityAndRestoreBothJoystickPorts() throws {
  let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  defer {
    Playback.close()
    try? FileManager.default.removeItem(at: file)
  }
  var rom = Data(repeating: 0xea, count: 16384)
  rom.replaceSubrange(0..<3, with: [0x4c, 0, 0xc0])
  rom[16380] = 0
  rom[16381] = 0xc0
  try rom.write(to: file)
  try Playback.open(file, region: 1)
  let first = try Playback.advance(.init(up: true), second: .init(right: true), leftB: true)
  #expect(first.fps == 50)
  let saved = try Playback.snapshot()
  // The core's standard format starts RAM at byte 61 of its 49221-byte payload.
  let ram = saved.count - 32 - 49221 + 61
  #expect(saved[ram + 640] == 0xe7)
  #expect(saved[ram + 642] & 0xc0 == 0x80)
  _ = try Playback.advance()
  #expect(try Playback.snapshot() != saved)
  try Playback.restore(saved)
  #expect(try Playback.snapshot() == saved)
  #expect(try Playback.advance().video.frameNumber == 2)
  var damaged = saved
  damaged[ram] ^= 1
  #expect(throws: Playback.StateError.self) { try Playback.restore(damaged) }
  #expect(throws: Playback.StateError.self) { try Playback.restore(saved.dropLast()) }
  try Playback.open(file, region: 0)
  #expect(try Playback.advance().fps == 60)
  #expect(throws: Playback.StateError.self) { try Playback.restore(saved) }
  rom[10] = 1
  try rom.write(to: file)
  try Playback.open(file, region: 1)
  #expect(throws: Playback.StateError.self) { try Playback.restore(saved) }
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["RETRO7800_TEST_ROMS"] != nil))
@MainActor func cartridgeSaveRoundTrips() throws {
  let path = try #require(ProcessInfo.processInfo.environment["RETRO7800_TEST_ROMS"])
  let files = try #require(
    FileManager.default.enumerator(at: URL(fileURLWithPath: path), includingPropertiesForKeys: nil))
  var total = 0
  defer { Playback.close() }
  for case let url as URL in files where url.pathExtension.lowercased() == "a78" {
    try Playback.open(url)
    for i in 0..<180 {
      _ = try Playback.advance(.init(button1: i > 160, start1: (110..<118).contains(i)))
    }
    let state = try Playback.snapshot()
    _ = try Playback.advance(.init(left: true))
    try Playback.restore(state)
    let loaded = try Playback.snapshot()
    #expect(loaded.elementsEqual(state), "State mismatch for \(url.lastPathComponent)")
    #expect(try Playback.advance().video.frameNumber == 181)
    total += 1
  }
  #expect(total > 0)
  print("Cartridge save round trips: \(total)")
}

@Test func screenshotEncodingAndBounds() throws {
  let frame = VideoFrame(width: 1, height: 1, pixels: [255, 0, 0, 255], frameNumber: 42)
  #expect(try frame.png().starts(with: [137, 80, 78, 71, 13, 10, 26, 10]))
  for width in [0, 2, Int.max] {
    let invalid = VideoFrame(width: width, height: 1, pixels: frame.pixels, frameNumber: 1)
    #expect(invalid.image() == nil)
  }
}

@Test func cartridgeWarningsArePayloadSpecific() {
  #expect(CartridgeNotice.identify(Data(count: 16512)) == nil)
  #expect(
    CartridgeNotice.match("179e9afea35eec782e254723881962f0c88b116ec0236c0e34525272c24d7c91")
      == .alteredPrototype)
  #expect(
    CartridgeNotice.match("248faac52d828b3542b74ff478e87afc6748949ad0f294fe75e6be94966a7558")
      == .diagnostic)
  #expect(
    CartridgeNotice.match("dac2d8848b4776f2f660107ef1d52a6b6816dbd827277c4405785094ac405574")
      == .debugger)
}

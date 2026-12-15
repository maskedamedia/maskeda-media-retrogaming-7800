import CryptoKit
import Foundation

/// Match only verified payloads. A different dump may share its title and header.
public enum CartridgeNotice: String {
  case alteredPrototype, diagnostic, debugger

  public var message: String {
    switch self {
    case .alteredPrototype:
      "This prototype has altered bytes. Press Esc and choose a different dump."
    case .diagnostic:
      "This diagnostic cartridge produces audio with no picture. Press Esc to return."
    case .debugger:
      "This debugger produces no picture in Retro7800. Press Esc to return."
    }
  }

  static func identify(_ image: Data) -> Self? {
    let digest = SHA256.hash(data: image.dropFirst(128)).map { String(format: "%02x", $0) }.joined()
    return match(digest)
  }

  static func match(_ digest: String) -> Self? {
    switch digest {
    case "179e9afea35eec782e254723881962f0c88b116ec0236c0e34525272c24d7c91",
      "aa6291510390daa66a0a168d3c0278704ba8700793b18c7568d378217002f959":
      .alteredPrototype
    case "248faac52d828b3542b74ff478e87afc6748949ad0f294fe75e6be94966a7558":
      .diagnostic
    case "dac2d8848b4776f2f660107ef1d52a6b6816dbd827277c4405785094ac405574",
      "38f93572d59fb8871f3e2b04f75e3bc7d46b16029ce209a644b4638958a50e13":
      .debugger
    default: nil
    }
  }
}

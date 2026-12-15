/// macOS key codes in the order used by saved controller settings.
public struct KeyboardMapping {
  public static let defaults = [126, 125, 123, 124, 6, 7, 34, 40, 38, 37, 45, 46, 36, 48, 35]
  private static let aliases = [13: 0, 1: 1, 0: 2, 2: 3, 49: 4, 76: 12]
  private let keys: [Int]

  public init(keys: [Int] = Self.defaults) {
    self.keys = keys.count == Self.defaults.count ? keys : Self.defaults
  }

  public func action(_ code: Int) -> Int? {
    // A user's explicit binding wins. Remapping an action retires its default alias.
    if let index = keys.firstIndex(of: code) { return index }
    guard let index = Self.aliases[code], keys[index] == Self.defaults[index] else { return nil }
    return index
  }

  public func input(held: Set<Int>, port: Int, reset: Bool = false) -> RuntimeInputState {
    guard port == 0 || port == 1 else { return RuntimeInputState() }
    let base = port * 6
    func pressed(_ index: Int) -> Bool { held.contains { action($0) == index } }
    return RuntimeInputState(
      up: pressed(base), down: pressed(base + 1),
      left: pressed(base + 2), right: pressed(base + 3),
      button1: pressed(base + 4), button2: pressed(base + 5),
      start1: port == 0 && (pressed(12) || reset), start2: port == 0 && pressed(13))
  }
}

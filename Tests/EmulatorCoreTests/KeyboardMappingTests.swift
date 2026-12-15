import EmulatorCore
import Testing

@Test func spaceAndZFireWithoutResetting() {
  let mapping = KeyboardMapping()
  for held: Set<Int> in [[49], [6], [49, 6]] {
    #expect(mapping.input(held: held, port: 0) == RuntimeInputState(button1: true))
    #expect(mapping.input(held: held, port: 1) == RuntimeInputState())
  }
  #expect(mapping.input(held: [], port: 0) == RuntimeInputState())
  #expect(
    mapping.input(held: [49, 7, 2], port: 0)
      == RuntimeInputState(right: true, button1: true, button2: true))
}

@Test func consoleResetStillWorksSeparately() {
  let mapping = KeyboardMapping()
  for code in [36, 76] {
    #expect(mapping.input(held: [code], port: 0) == RuntimeInputState(start1: true))
    #expect(mapping.input(held: [code], port: 1) == RuntimeInputState())
  }
  #expect(
    mapping.input(held: [49], port: 0, reset: true)
      == RuntimeInputState(button1: true, start1: true))
  #expect(mapping.input(held: [], port: 1, reset: true) == RuntimeInputState())
}

@Test func explicitSpaceBindingsOverrideDefaults() {
  var keys = KeyboardMapping.defaults
  keys[12] = 49
  let customReset = KeyboardMapping(keys: keys)
  #expect(customReset.input(held: [49], port: 0) == RuntimeInputState(start1: true))
  #expect(customReset.action(76) == nil)
  keys[12] = 36
  keys[4] = 11
  #expect(KeyboardMapping(keys: keys).action(49) == nil)
  keys[10] = 49
  let second = KeyboardMapping(keys: keys)
  #expect(second.input(held: [49], port: 0) == RuntimeInputState())
  #expect(second.input(held: [49], port: 1) == RuntimeInputState(button1: true))
}

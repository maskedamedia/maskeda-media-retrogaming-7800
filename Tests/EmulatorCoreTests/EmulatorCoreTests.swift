import Foundation
import Testing

@testable import EmulatorCore

@Test
func defaultConfigurationMatchesProjectBaseline() {
  let configuration = EmulatorConfiguration.default

  #expect(configuration.systemName == "Atari 7800")
  #expect(configuration.targetDescription == "Native Swift/Metal macOS emulator core")
}

@Test
func sessionStoresProvidedConfiguration() {
  let configuration = EmulatorConfiguration(
    systemName: "Test System",
    targetDescription: "Test Target"
  )

  let session = EmulatorSession(configuration: configuration)

  #expect(session.configuration.systemName == "Test System")
  #expect(session.configuration.targetDescription == "Test Target")
}

@Test
func cartridgeLoaderParsesA78HeaderAndStripsContainerBytes() throws {
  let romPayload = Data([
    0xA9, 0x42,
    0x8D, 0x00, 0x00,
    0x00,
  ])
  let fileURL = try writeTemporaryROM(
    named: "header-test.a78", data: makeA78ROM(title: "Header Test", payload: romPayload))
  let cartridge = try CartridgeLoader.load(from: fileURL)

  #expect(cartridge.data == romPayload)
  #expect(cartridge.romStartAddress == Atari7800MemoryMap.cartridgeStart)

  if case .a78(let header) = cartridge.format {
    #expect(header.title == "Header Test")
    #expect(header.declaredROMSize == romPayload.count)
  } else {
    Issue.record("Expected A78 cartridge format")
  }
}

@Test
func headlessRunnerExecutesDeterministicBringUpSequence() throws {
  let romPayload = makeBringUpROM()
  let fileURL = try writeTemporaryROM(
    named: "bringup.a78", data: makeA78ROM(title: "Bring Up", payload: romPayload))
  let cartridge = try CartridgeLoader.load(from: fileURL)
  let session = EmulatorSession(configuration: .default)
  let result = try session.runHeadless(cartridge: cartridge, steps: 3, trace: true)

  #expect(result.stepsExecuted == 3)
  #expect(result.cpuState.registers.accumulator == 0x42)
  #expect(result.cpuState.registers.programCounter == 0x8006)
  #expect(result.cpuState.registers.cycleCount == 13)
  #expect(result.cpuState.haltReason == .brk)
  #expect(result.traces.count == 3)
}

@Test
func cartridgeResetVectorUsesMirroredCartridgeWindow() throws {
  var payload = Array(repeating: UInt8(0xEA), count: 0x4000)
  payload[0x3FFC] = 0x00
  payload[0x3FFD] = 0xD0

  let fileURL = try writeTemporaryROM(
    named: "mirrored-reset.a78",
    data: makeA78ROM(title: "Mirrored Reset", payload: Data(payload))
  )
  let cartridge = try CartridgeLoader.load(from: fileURL)

  #expect(cartridge.resetVector == 0xD000)
}

@Test
func cliArgumentParserBuildsHeadlessOptions() throws {
  let options = try CLIArgumentsParser.parseHeadless([
    "--headless",
    "--rom", "/tmp/demo.a78",
    "--steps", "12",
    "--visible-frames", "34",
    "--trace",
    "--dump-frame", "/tmp/frame.ppm",
    "--dump-maria", "/tmp/maria.txt",
  ])

  #expect(options?.romURL.path == "/tmp/demo.a78")
  #expect(options?.steps == 12)
  #expect(options?.visibleFrames == 34)
  #expect(options?.trace == true)
  #expect(options?.dumpFrameURL?.path == "/tmp/frame.ppm")
  #expect(options?.dumpMariaURL?.path == "/tmp/maria.txt")
}

@Test
func appArgumentParserAcceptsVisibleRomPath() throws {
  let options = try CLIArgumentsParser.parseApp([
    "--rom", "/tmp/visible.a78",
  ])

  #expect(options.romURL?.path == "/tmp/visible.a78")
}

@Test
func visibleRuntimeProducesFramebufferOutput() throws {
  let cartridge = CartridgeImage(
    sourceURL: URL(fileURLWithPath: "/tmp/runtime.bin"),
    data: makeLoopingROM(),
    format: .raw
  )
  let runtime = try VisibleRuntime(cartridge: cartridge)
  let frame = try runtime.advanceFrame()

  #expect(frame.width == VisibleRuntime.frameWidth)
  #expect(frame.height == VisibleRuntime.frameHeight)
  #expect(frame.pixels.count == frame.width * frame.height * 4)
  #expect(frame.frameNumber == 1)
  #expect(runtime.runner.cpuState.registers.cycleCount > 1_000)
}

@Test
func visibleRuntimeInputChangesOverlayPixels() throws {
  let cartridge = CartridgeImage(
    sourceURL: URL(fileURLWithPath: "/tmp/runtime.bin"),
    data: makeBringUpROM(),
    format: .raw
  )
  let runtime = try VisibleRuntime(cartridge: cartridge)
  let baseline = runtime.renderCurrentFrame()

  runtime.inputState = RuntimeInputState(right: true, button1: true)
  let shifted = runtime.renderCurrentFrame()

  let sampleX = 64
  let sampleY = 40
  let pixelIndex = (sampleY * shifted.width + sampleX) * 4
  let baselinePixel = Array(baseline.pixels[pixelIndex..<(pixelIndex + 4)])
  let shiftedPixel = Array(shifted.pixels[pixelIndex..<(pixelIndex + 4)])

  #expect(baselinePixel != shiftedPixel)
}

@Test
func visibleRuntimeWritesInputShadowStateIntoRam() throws {
  let cartridge = CartridgeImage(
    sourceURL: URL(fileURLWithPath: "/tmp/runtime.bin"),
    data: makeBringUpROM(),
    format: .raw
  )
  let runtime = try VisibleRuntime(cartridge: cartridge)
  runtime.inputState = RuntimeInputState(up: true, right: true, button1: true)
  _ = runtime.renderCurrentFrame()

  let directionShadow = runtime.runner.bus.read(Atari7800MemoryMap.inputShadowBase)
  let buttonShadow = runtime.runner.bus.read(Atari7800MemoryMap.inputShadowBase &+ 1)

  #expect(directionShadow == 0b0110_1111)
  #expect(buttonShadow == 0b0111_1111)
  #expect(runtime.runner.bus.read(Atari7800MemoryMap.deviceRegisterBase) == directionShadow)
  #expect(runtime.runner.bus.read(Atari7800MemoryMap.deviceRegisterBase &+ 1) == buttonShadow)
}

@Test
func visibleRuntimeWritesConsoleBitsIntoDeviceRegisterTwo() throws {
  let cartridge = CartridgeImage(
    sourceURL: URL(fileURLWithPath: "/tmp/runtime.bin"),
    data: makeBringUpROM(),
    format: .raw
  )
  let runtime = try VisibleRuntime(cartridge: cartridge)
  runtime.inputState = RuntimeInputState(start1: true, start2: true, pause: true)
  _ = runtime.renderCurrentFrame()

  #expect(runtime.runner.bus.read(Atari7800MemoryMap.deviceRegisterBase &+ 2) == 0b1111_0100)
}

@Test
func visibleRuntimeMirrorsButtonsIntoTIAInputs() throws {
  let cartridge = CartridgeImage(
    sourceURL: URL(fileURLWithPath: "/tmp/runtime.bin"),
    data: makeBringUpROM(),
    format: .raw
  )
  let runtime = try VisibleRuntime(cartridge: cartridge)
  runtime.inputState = RuntimeInputState(button1: true, button2: true)
  _ = runtime.renderCurrentFrame()

  #expect(runtime.runner.bus.read(Atari7800MemoryMap.inpt0) == 0x80)
  #expect(runtime.runner.bus.read(Atari7800MemoryMap.inpt1) == 0x80)
  #expect(runtime.runner.bus.read(Atari7800MemoryMap.inpt4) == 0x00)
  #expect(runtime.runner.bus.read(Atari7800MemoryMap.inpt5) == 0x00)
}

@Test
func visibleRuntimeSupportsTwoButtonTIAInputsWhenEnabled() throws {
  let cartridge = CartridgeImage(
    sourceURL: URL(fileURLWithPath: "/tmp/runtime.bin"),
    data: makeBringUpROM(),
    format: .raw
  )
  let runtime = try VisibleRuntime(cartridge: cartridge)
  runtime.writeMemory(0b0000_0100, to: Atari7800MemoryMap.deviceRegisterBase &+ 3)
  runtime.writeMemory(0b1111_1011, to: Atari7800MemoryMap.deviceRegisterBase &+ 2)
  runtime.inputState = RuntimeInputState(button1: true, button2: true)
  _ = runtime.renderCurrentFrame()

  #expect(runtime.runner.bus.read(Atari7800MemoryMap.inpt0) == 0x00)
  #expect(runtime.runner.bus.read(Atari7800MemoryMap.inpt1) == 0x00)
  #expect(runtime.runner.bus.read(Atari7800MemoryMap.inpt4) == 0x80)
}

@Test
func galagaProfileWritesConsoleStartIntoDeviceRegisters() throws {
  let cartridge = CartridgeImage(
    sourceURL: URL(fileURLWithPath: "/tmp/Galaga.a78"),
    data: makeBringUpROM(),
    format: .raw
  )
  let runtime = try VisibleRuntime(cartridge: cartridge)
  runtime.inputState = RuntimeInputState(start1: true, start2: true)
  _ = try runtime.advanceFrame()

  let consoleRegister = runtime.runner.bus.read(Atari7800MemoryMap.deviceRegisterBase &+ 2)
  #expect(consoleRegister == 0b1111_1100)
}

@Test
func galagaProfilePreservesControlPortDirectionRegister() throws {
  let cartridge = CartridgeImage(
    sourceURL: URL(fileURLWithPath: "/tmp/Galaga.a78"),
    data: makeBringUpROM(),
    format: .raw
  )
  let runtime = try VisibleRuntime(cartridge: cartridge)
  runtime.writeMemory(0x5A, to: Atari7800MemoryMap.deviceRegisterBase &+ 3)
  _ = try runtime.advanceFrame()

  #expect(runtime.runner.bus.read(Atari7800MemoryMap.deviceRegisterBase &+ 3) == 0x5A)
}

@Test
func galagaProfileDoesNotInjectSyntheticInputIntoRam() throws {
  let cartridge = CartridgeImage(
    sourceURL: URL(fileURLWithPath: "/tmp/Galaga.a78"),
    data: makeBringUpROM(),
    format: .raw
  )
  let runtime = try VisibleRuntime(cartridge: cartridge)
  runtime.writeMemory(0xAA, to: 0x007B)
  runtime.writeMemory(0x55, to: 0x007C)
  runtime.inputState = RuntimeInputState(left: true, button1: true, button2: true)

  _ = try runtime.advanceFrame()

  #expect(runtime.runner.bus.read(0x007B) == 0xAA)
  #expect(runtime.runner.bus.read(0x007C) == 0x55)
}

@Test
func riotTimerCountsDownAndSetsUnderflowFlag() {
  var bus = SystemBus(
    cartridge: CartridgeImage(
      sourceURL: URL(fileURLWithPath: "/tmp/timer.bin"),
      data: Data([0x00]),
      format: .raw
    )
  )
  bus.write(0x02, to: Atari7800MemoryMap.tim1t)
  #expect(bus.read(Atari7800MemoryMap.intim) == 0x02)
  #expect(bus.read(Atari7800MemoryMap.instat) == 0x00)

  bus.advanceRiotTimer(by: 1)
  #expect(bus.read(Atari7800MemoryMap.intim) == 0x01)
  bus.advanceRiotTimer(by: 1)
  #expect(bus.read(Atari7800MemoryMap.intim) == 0x00)
  bus.advanceRiotTimer(by: 1)
  #expect(bus.read(Atari7800MemoryMap.intim) == 0xFF)
  #expect(bus.read(Atari7800MemoryMap.instat) == 0x80)
}

@Test
func asteroidsProfileWritesInputIntoTitleSpecificLocations() throws {
  let cartridge = CartridgeImage(
    sourceURL: URL(fileURLWithPath: "/tmp/Asteroids.a78"),
    data: makeBringUpROM(),
    format: .raw
  )
  let runtime = try VisibleRuntime(cartridge: cartridge)
  runtime.inputState = RuntimeInputState(left: true, button1: true)
  _ = runtime.renderCurrentFrame()

  #expect(runtime.runner.bus.read(0x007E) != 0)
  #expect(runtime.runner.bus.read(0x007F) != 0)
  #expect(runtime.runner.bus.read(Atari7800MemoryMap.deviceRegisterBase) != 0)
}

@Test
func visibleRuntimeExposesStableAudioState() throws {
  let cartridge = CartridgeImage(
    sourceURL: URL(fileURLWithPath: "/tmp/Asteroids.a78"),
    data: makeBringUpROM(),
    format: .raw
  )
  let runtime = try VisibleRuntime(cartridge: cartridge)
  runtime.inputState = RuntimeInputState(button1: true)
  _ = try runtime.advanceFrame()

  let audioState = runtime.currentAudioState()
  #expect(audioState.tone == 0)
  #expect(audioState.modulation == 0)
  #expect(audioState.level == 0)
}

@Test
func visibleRuntimeWarmUpAdvancesExecutionForInteractiveUse() throws {
  let cartridge = CartridgeImage(
    sourceURL: URL(fileURLWithPath: "/tmp/Galaga.a78"),
    data: makeLoopingROM(),
    format: .raw
  )
  let runtime = try VisibleRuntime(cartridge: cartridge)

  let frame = try runtime.warmUpForInteractiveUse()

  #expect(runtime.frameNumber > 0)
  #expect(frame.frameNumber == runtime.frameNumber)
  #expect(runtime.runner.cpuState.registers.cycleCount > 10_000)
}

@Test
func galagaProfileStartsIdleWithoutSyntheticInput() throws {
  let cartridge = CartridgeImage(
    sourceURL: URL(fileURLWithPath: "/tmp/Galaga.a78"),
    data: makeLoopingROM(),
    format: .a78(
      header: try #require(A78Header(data: makeA78ROM(title: "Galaga", payload: makeLoopingROM()))))
  )
  let runtime = try VisibleRuntime(cartridge: cartridge)

  _ = runtime.renderCurrentFrame()

  #expect(runtime.runner.bus.read(Atari7800MemoryMap.deviceRegisterBase &+ 1) == 0xFF)
  #expect(runtime.runner.bus.read(Atari7800MemoryMap.deviceRegisterBase &+ 2) == 0xFF)
}

@Test
func galagaProfileKeepsSyntheticStatusShadowEnabledAfterStartupStability() throws {
  let rom = makeLoopingROM()
  let cartridge = CartridgeImage(
    sourceURL: URL(fileURLWithPath: "/tmp/Galaga.a78"),
    data: rom,
    format: .a78(header: try #require(A78Header(data: makeA78ROM(title: "Galaga", payload: rom))))
  )
  let runtime = try VisibleRuntime(cartridge: cartridge)

  runtime.writeMemory(0x40, to: 0x003C)
  runtime.writeMemory(0x01, to: 0x002C)
  runtime.writeMemory(0x00, to: 0x0030)

  for _ in 0..<9 {
    _ = try runtime.advanceFrame()
  }

  #expect(runtime.runner.automaticSyntheticStatusShadowEnabled)
  #expect(
    [UInt8(0x00), UInt8(0x80)].contains(
      runtime.runner.bus.read(Atari7800MemoryMap.statusShadowAddress)))
}

@Test
func genericProfilesKeepSyntheticStatusShadowEnabledDuringBlankStartup() throws {
  let rom = makeLoopingROM()
  let cartridge = CartridgeImage(
    sourceURL: URL(fileURLWithPath: "/tmp/Xenophobe.a78"),
    data: rom,
    format: .a78(
      header: try #require(A78Header(data: makeA78ROM(title: "Xenophobe", payload: rom))))
  )
  let runtime = try VisibleRuntime(cartridge: cartridge)

  runtime.writeMemory(0x00, to: Atari7800MemoryMap.statusShadowAddress)
  runtime.writeMemory(0x7F, to: 0x003C)
  runtime.writeMemory(0x18, to: 0x002C)
  runtime.writeMemory(0x00, to: 0x0030)

  for _ in 0..<4 {
    _ = try runtime.advanceFrame()
  }

  #expect(runtime.runner.automaticSyntheticStatusShadowEnabled)
}

@Test
func genericProfilesDisableSyntheticStatusShadowAfterValidMariaSceneAppears() throws {
  let rom = makeLoopingROM()
  let cartridge = CartridgeImage(
    sourceURL: URL(fileURLWithPath: "/tmp/Generic-Active.a78"),
    data: rom,
    format: .a78(
      header: try #require(A78Header(data: makeA78ROM(title: "Generic Active", payload: rom))))
  )
  let runtime = try VisibleRuntime(cartridge: cartridge)

  runtime.writeMemory(0x00, to: Atari7800MemoryMap.statusShadowAddress)
  runtime.writeMemory(0x00, to: 0x003C)
  runtime.writeMemory(0x18, to: 0x002C)
  runtime.writeMemory(0x00, to: 0x0030)
  runtime.writeMemory(0x00, to: 0x1800)
  runtime.writeMemory(0x19, to: 0x1801)
  runtime.writeMemory(0x00, to: 0x1802)

  runtime.writeMemory(0x40, to: 0x003C)
  for _ in 0..<2 {
    _ = try runtime.advanceFrame()
  }

  #expect(runtime.runner.automaticSyntheticStatusShadowEnabled == false)
}

@Test
func genericProfilesClearStatusShadowByteWhenSyntheticShimDisables() throws {
  let rom = makeLoopingROM()
  let cartridge = CartridgeImage(
    sourceURL: URL(fileURLWithPath: "/tmp/Generic-StatusClear.a78"),
    data: rom,
    format: .a78(
      header: try #require(A78Header(data: makeA78ROM(title: "Generic Status Clear", payload: rom)))
    )
  )
  let runtime = try VisibleRuntime(cartridge: cartridge)

  runtime.writeMemory(0x80, to: Atari7800MemoryMap.statusShadowAddress)
  runtime.writeMemory(0x00, to: 0x003C)
  runtime.writeMemory(0x18, to: 0x002C)
  runtime.writeMemory(0x00, to: 0x0030)
  runtime.writeMemory(0x00, to: 0x1800)
  runtime.writeMemory(0x19, to: 0x1801)
  runtime.writeMemory(0x00, to: 0x1802)

  runtime.writeMemory(0x40, to: 0x003C)
  _ = runtime.renderCurrentFrame()

  #expect(runtime.runner.automaticSyntheticStatusShadowEnabled == false)
  #expect(runtime.runner.bus.read(Atari7800MemoryMap.statusShadowAddress) == 0x00)
}

@Test
func genericProfilesKeepSyntheticStatusShadowEnabledDuringActiveStatusPollingLoop() throws {
  let rom = makeTestROMPayload(
    [],
    resetVector: 0x9EE8,
    extraWrites: [
      (0x1EE8, [0x24, 0x28, 0x10, 0xFC])
    ]
  )
  let cartridge = CartridgeImage(
    sourceURL: URL(fileURLWithPath: "/tmp/Xenophobe-StatusPolling.a78"),
    data: rom,
    format: .a78(
      header: try #require(A78Header(data: makeA78ROM(title: "Xenophobe", payload: rom))))
  )
  let runtime = try VisibleRuntime(cartridge: cartridge)

  runtime.writeMemory(0x40, to: 0x003C)
  runtime.writeMemory(0x18, to: 0x002C)
  runtime.writeMemory(0x00, to: 0x0030)
  runtime.writeMemory(0x00, to: 0x1800)
  runtime.writeMemory(0x19, to: 0x1801)
  runtime.writeMemory(0x00, to: 0x1802)

  _ = runtime.renderCurrentFrame()

  #expect(runtime.runner.automaticSyntheticStatusShadowEnabled)
}

@Test
func xenophobeProfileDisablesSyntheticStatusShadowInIntroScene() throws {
  let rom = makeLoopingROM()
  let cartridge = CartridgeImage(
    sourceURL: URL(fileURLWithPath: "/tmp/Xenophobe-LateStatusLoop.a78"),
    data: rom,
    format: .a78(
      header: try #require(A78Header(data: makeA78ROM(title: "Xenophobe", payload: rom))))
  )
  let runtime = try VisibleRuntime(cartridge: cartridge)

  runtime.writeMemory(0x80, to: Atari7800MemoryMap.statusShadowAddress)
  runtime.writeMemory(0x40, to: 0x003C)
  runtime.writeMemory(0x18, to: 0x002C)
  runtime.writeMemory(0x00, to: 0x0030)
  runtime.writeMemory(0x00, to: 0x1800)
  runtime.writeMemory(0x19, to: 0x1801)
  runtime.writeMemory(0x00, to: 0x1802)
  runtime.writeMemory(0xA0, to: 0x0074)
  runtime.writeMemory(0x0E, to: 0x0090)

  _ = runtime.renderCurrentFrame()

  #expect(runtime.runner.automaticSyntheticStatusShadowEnabled == false)
}

@Test
func xenophobeProfileKeepsSyntheticStatusShadowEnabledDuringBlankStartup() throws {
  let rom = makeLoopingROM()
  let cartridge = CartridgeImage(
    sourceURL: URL(fileURLWithPath: "/tmp/Xenophobe-BlankStartup.a78"),
    data: rom,
    format: .a78(
      header: try #require(A78Header(data: makeA78ROM(title: "Xenophobe", payload: rom))))
  )
  let runtime = try VisibleRuntime(cartridge: cartridge)

  runtime.writeMemory(0x80, to: Atari7800MemoryMap.statusShadowAddress)
  runtime.writeMemory(0x7F, to: 0x003C)
  runtime.writeMemory(0x18, to: 0x002C)
  runtime.writeMemory(0x00, to: 0x0030)

  _ = runtime.renderCurrentFrame()

  #expect(runtime.runner.automaticSyntheticStatusShadowEnabled)
}

@Test
func xenophobeProfileKeepsSyntheticStatusShadowEnabledDuringPreLatchLatePollingLoop() throws {
  let rom = makeTestROMPayload(
    [],
    resetVector: 0x9EE8,
    extraWrites: [
      (0x1EE8, [0x24, 0x28, 0x10, 0xFC])
    ]
  )
  let cartridge = CartridgeImage(
    sourceURL: URL(fileURLWithPath: "/tmp/Xenophobe-PreLatchLatePollingLoop.a78"),
    data: rom,
    format: .a78(
      header: try #require(A78Header(data: makeA78ROM(title: "Xenophobe", payload: rom))))
  )
  let runtime = try VisibleRuntime(cartridge: cartridge)

  runtime.writeMemory(0x00, to: Atari7800MemoryMap.statusShadowAddress)
  runtime.writeMemory(0x40, to: 0x003C)
  runtime.writeMemory(0x18, to: 0x002C)
  runtime.writeMemory(0x00, to: 0x0030)
  runtime.writeMemory(0x00, to: 0x1800)
  runtime.writeMemory(0x19, to: 0x1801)
  runtime.writeMemory(0x00, to: 0x1802)
  runtime.writeMemory(0x00, to: 0x0074)
  runtime.writeMemory(0x00, to: 0x0090)

  _ = runtime.renderCurrentFrame()

  #expect(runtime.runner.automaticSyntheticStatusShadowEnabled)
}

@Test
func xenophobeProfileLatchesSyntheticStatusShadowOffInLateStartupScene() throws {
  let rom = makeLoopingROM()
  let cartridge = CartridgeImage(
    sourceURL: URL(fileURLWithPath: "/tmp/Xenophobe-LateStatusLoop.a78"),
    data: rom,
    format: .a78(
      header: try #require(A78Header(data: makeA78ROM(title: "Xenophobe", payload: rom))))
  )
  let runtime = try VisibleRuntime(cartridge: cartridge)

  runtime.writeMemory(0x80, to: Atari7800MemoryMap.statusShadowAddress)
  runtime.writeMemory(0x40, to: 0x003C)
  runtime.writeMemory(0x18, to: 0x002C)
  runtime.writeMemory(0x00, to: 0x0030)
  runtime.writeMemory(0x00, to: 0x1800)
  runtime.writeMemory(0x19, to: 0x1801)
  runtime.writeMemory(0x00, to: 0x1802)
  runtime.writeMemory(0xA0, to: 0x0074)
  runtime.writeMemory(0x1A, to: 0x0090)

  _ = runtime.renderCurrentFrame()

  #expect(runtime.runner.automaticSyntheticStatusShadowEnabled == false)
  #expect(runtime.runner.bus.read(Atari7800MemoryMap.statusShadowAddress) == 0x00)
}

@Test
func xenophobeProfileReEnablesSyntheticStatusShadowDuringLatePollingLoop() throws {
  let rom = makeTestROMPayload(
    [],
    resetVector: 0x9EE8,
    extraWrites: [
      (0x1EE8, [0x24, 0x28, 0x10, 0xFC])
    ]
  )
  let cartridge = CartridgeImage(
    sourceURL: URL(fileURLWithPath: "/tmp/Xenophobe-LatePollingLoop.a78"),
    data: rom,
    format: .a78(
      header: try #require(A78Header(data: makeA78ROM(title: "Xenophobe", payload: rom))))
  )
  let runtime = try VisibleRuntime(cartridge: cartridge)

  runtime.writeMemory(0x00, to: Atari7800MemoryMap.statusShadowAddress)
  runtime.writeMemory(0x40, to: 0x003C)
  runtime.writeMemory(0x18, to: 0x002C)
  runtime.writeMemory(0x00, to: 0x0030)
  runtime.writeMemory(0x00, to: 0x1800)
  runtime.writeMemory(0x19, to: 0x1801)
  runtime.writeMemory(0x00, to: 0x1802)
  runtime.writeMemory(0xA0, to: 0x0074)
  runtime.writeMemory(0x1A, to: 0x0090)

  _ = runtime.renderCurrentFrame()

  #expect(runtime.runner.automaticSyntheticStatusShadowEnabled)
}

@Test
func genericProfilesKeepDLLDrivenSyntheticNMIDisabled() throws {
  let rom = makeLoopingROM()
  let cartridge = CartridgeImage(
    sourceURL: URL(fileURLWithPath: "/tmp/Xenophobe-CoarseSyntheticNMI.a78"),
    data: rom,
    format: .a78(
      header: try #require(A78Header(data: makeA78ROM(title: "Xenophobe", payload: rom))))
  )
  let runtime = try VisibleRuntime(cartridge: cartridge)

  runtime.writeMemory(0x40, to: 0x003C)
  runtime.writeMemory(0x18, to: 0x002C)
  runtime.writeMemory(0x00, to: 0x0030)
  runtime.writeMemory(0x00, to: 0x1800)
  runtime.writeMemory(0x19, to: 0x1801)
  runtime.writeMemory(0x00, to: 0x1802)

  _ = runtime.renderCurrentFrame()

  #expect(runtime.runner.dllDrivenSyntheticNMIEnabled == false)
}

@Test
func xenophobeProfileKeepsDLLDrivenSyntheticNMIDisabledInIntroScene() throws {
  let rom = makeLoopingROM()
  let cartridge = CartridgeImage(
    sourceURL: URL(fileURLWithPath: "/tmp/Xenophobe-IntroDLLDrivenNMI.a78"),
    data: rom,
    format: .a78(
      header: try #require(A78Header(data: makeA78ROM(title: "Xenophobe", payload: rom))))
  )
  let runtime = try VisibleRuntime(cartridge: cartridge)

  runtime.writeMemory(0x40, to: 0x003C)
  runtime.writeMemory(0x18, to: 0x002C)
  runtime.writeMemory(0x00, to: 0x0030)
  runtime.writeMemory(0x00, to: 0x1800)
  runtime.writeMemory(0x19, to: 0x1801)
  runtime.writeMemory(0x00, to: 0x1802)
  runtime.writeMemory(0xA0, to: 0x0074)
  runtime.writeMemory(0x00, to: 0x007B)
  runtime.writeMemory(0x0E, to: 0x0090)

  _ = runtime.renderCurrentFrame()

  #expect(runtime.runner.dllDrivenSyntheticNMIEnabled == false)
}

@Test
func xenophobeProfileReEnablesDLLDrivenSyntheticNMIInIntroInputScene() throws {
  let rom = makeLoopingROM()
  let cartridge = CartridgeImage(
    sourceURL: URL(fileURLWithPath: "/tmp/Xenophobe-IntroInputDLLDrivenNMI.a78"),
    data: rom,
    format: .a78(
      header: try #require(A78Header(data: makeA78ROM(title: "Xenophobe", payload: rom))))
  )
  let runtime = try VisibleRuntime(cartridge: cartridge)

  runtime.writeMemory(0x40, to: 0x003C)
  runtime.writeMemory(0x18, to: 0x002C)
  runtime.writeMemory(0x00, to: 0x0030)
  runtime.writeMemory(0x00, to: 0x1800)
  runtime.writeMemory(0x19, to: 0x1801)
  runtime.writeMemory(0x00, to: 0x1802)
  runtime.writeMemory(0xA0, to: 0x0074)
  runtime.writeMemory(0x00, to: 0x0076)
  runtime.writeMemory(0x00, to: 0x0077)
  runtime.writeMemory(0x00, to: 0x007B)
  runtime.writeMemory(0x0E, to: 0x0090)
  runtime.inputState = RuntimeInputState(button1: true)

  _ = runtime.renderCurrentFrame()

  #expect(runtime.runner.automaticSyntheticStatusShadowEnabled == false)
  #expect(runtime.runner.coarseSyntheticNMIEnabled == false)
  #expect(runtime.runner.dllDrivenSyntheticNMIEnabled)
}

@Test
func xenophobeProfileReEnablesDLLDrivenSyntheticNMIInLateIntroInputScene() throws {
  let rom = makeLoopingROM()
  let cartridge = CartridgeImage(
    sourceURL: URL(fileURLWithPath: "/tmp/Xenophobe-LateIntroInputDLLDrivenNMI.a78"),
    data: rom,
    format: .a78(
      header: try #require(A78Header(data: makeA78ROM(title: "Xenophobe", payload: rom))))
  )
  let runtime = try VisibleRuntime(cartridge: cartridge)

  runtime.writeMemory(0x40, to: 0x003C)
  runtime.writeMemory(0x18, to: 0x002C)
  runtime.writeMemory(0x00, to: 0x0030)
  runtime.writeMemory(0x00, to: 0x1800)
  runtime.writeMemory(0x19, to: 0x1801)
  runtime.writeMemory(0x00, to: 0x1802)
  runtime.writeMemory(0xA0, to: 0x0074)
  runtime.writeMemory(0x00, to: 0x0076)
  runtime.writeMemory(0x00, to: 0x0077)
  runtime.writeMemory(0x00, to: 0x007B)
  runtime.writeMemory(0x1A, to: 0x0090)
  runtime.inputState = RuntimeInputState(button1: true)

  _ = runtime.renderCurrentFrame()

  #expect(runtime.runner.automaticSyntheticStatusShadowEnabled == false)
  #expect(runtime.runner.coarseSyntheticNMIEnabled == false)
  #expect(runtime.runner.dllDrivenSyntheticNMIEnabled)
}

@Test
func xenophobeProfileKeepsSyntheticStatusShadowEnabledOnTitleScene() throws {
  let rom = makeLoopingROM()
  let cartridge = CartridgeImage(
    sourceURL: URL(fileURLWithPath: "/tmp/Xenophobe-TitleStatusShadow.a78"),
    data: rom,
    format: .a78(
      header: try #require(A78Header(data: makeA78ROM(title: "Xenophobe", payload: rom))))
  )
  let runtime = try VisibleRuntime(cartridge: cartridge)

  runtime.writeMemory(0x00, to: Atari7800MemoryMap.statusShadowAddress)
  runtime.writeMemory(0x40, to: 0x003C)
  runtime.writeMemory(0x18, to: 0x002C)
  runtime.writeMemory(0x00, to: 0x0030)
  runtime.writeMemory(0x00, to: 0x1800)
  runtime.writeMemory(0x19, to: 0x1801)
  runtime.writeMemory(0x00, to: 0x1802)
  runtime.writeMemory(0x00, to: 0x0074)
  runtime.writeMemory(0x00, to: 0x0076)
  runtime.writeMemory(0x00, to: 0x0077)
  runtime.writeMemory(0x05, to: 0x007B)
  runtime.writeMemory(0x00, to: 0x0090)

  _ = runtime.renderCurrentFrame()

  #expect(runtime.runner.automaticSyntheticStatusShadowEnabled)
  #expect(runtime.runner.coarseSyntheticNMIEnabled == false)
  #expect(runtime.runner.dllDrivenSyntheticNMIEnabled == false)
}

@Test
func xenophobeProfileReEnablesDLLDrivenSyntheticNMIOnTitleSceneWhileInputIsActive() throws {
  let rom = makeLoopingROM()
  let cartridge = CartridgeImage(
    sourceURL: URL(fileURLWithPath: "/tmp/Xenophobe-TitleInputCoarseNMI.a78"),
    data: rom,
    format: .a78(
      header: try #require(A78Header(data: makeA78ROM(title: "Xenophobe", payload: rom))))
  )
  let runtime = try VisibleRuntime(cartridge: cartridge)

  runtime.writeMemory(0x00, to: Atari7800MemoryMap.statusShadowAddress)
  runtime.writeMemory(0x40, to: 0x003C)
  runtime.writeMemory(0x18, to: 0x002C)
  runtime.writeMemory(0x00, to: 0x0030)
  runtime.writeMemory(0x00, to: 0x1800)
  runtime.writeMemory(0x19, to: 0x1801)
  runtime.writeMemory(0x00, to: 0x1802)
  runtime.writeMemory(0x00, to: 0x0074)
  runtime.writeMemory(0x00, to: 0x0076)
  runtime.writeMemory(0x00, to: 0x0077)
  runtime.writeMemory(0x05, to: 0x007B)
  runtime.writeMemory(0x00, to: 0x0090)
  runtime.inputState = RuntimeInputState(button1: true)

  _ = runtime.renderCurrentFrame()

  #expect(runtime.runner.automaticSyntheticStatusShadowEnabled)
  #expect(runtime.runner.coarseSyntheticNMIEnabled == false)
  #expect(runtime.runner.dllDrivenSyntheticNMIEnabled)
}

@Test
func xenophobeProfileKeepsTitleInputCoarseNMIAliveBrieflyAfterRelease() throws {
  let rom = makeLoopingROM()
  let cartridge = CartridgeImage(
    sourceURL: URL(fileURLWithPath: "/tmp/Xenophobe-TitleInputCoarseNMIHold.a78"),
    data: rom,
    format: .a78(
      header: try #require(A78Header(data: makeA78ROM(title: "Xenophobe", payload: rom))))
  )
  let runtime = try VisibleRuntime(cartridge: cartridge)

  runtime.writeMemory(0x00, to: Atari7800MemoryMap.statusShadowAddress)
  runtime.writeMemory(0x40, to: 0x003C)
  runtime.writeMemory(0x18, to: 0x002C)
  runtime.writeMemory(0x00, to: 0x0030)
  runtime.writeMemory(0x00, to: 0x1800)
  runtime.writeMemory(0x19, to: 0x1801)
  runtime.writeMemory(0x00, to: 0x1802)
  runtime.writeMemory(0x00, to: 0x0074)
  runtime.writeMemory(0x00, to: 0x0076)
  runtime.writeMemory(0x00, to: 0x0077)
  runtime.writeMemory(0x05, to: 0x007B)
  runtime.writeMemory(0x00, to: 0x0090)

  runtime.inputState = RuntimeInputState(button1: true)
  _ = runtime.renderCurrentFrame()
  runtime.inputState = RuntimeInputState()
  _ = runtime.renderCurrentFrame()

  #expect(runtime.runner.coarseSyntheticNMIEnabled == false)
  #expect(runtime.runner.dllDrivenSyntheticNMIEnabled)
}

@Test
func xenophobeProfileKeepsTitleInputAssistOffTheStatusShadowHoldPath() throws {
  let rom = makeLoopingROM()
  let cartridge = CartridgeImage(
    sourceURL: URL(fileURLWithPath: "/tmp/Xenophobe-TitleInputStatusHold.a78"),
    data: rom,
    format: .a78(
      header: try #require(A78Header(data: makeA78ROM(title: "Xenophobe", payload: rom))))
  )
  let runtime = try VisibleRuntime(cartridge: cartridge)

  runtime.writeMemory(0x40, to: 0x003C)
  runtime.writeMemory(0x18, to: 0x002C)
  runtime.writeMemory(0x00, to: 0x0030)
  runtime.writeMemory(0x00, to: 0x1800)
  runtime.writeMemory(0x19, to: 0x1801)
  runtime.writeMemory(0x00, to: 0x1802)
  runtime.writeMemory(0x00, to: 0x0074)
  runtime.writeMemory(0x00, to: 0x0076)
  runtime.writeMemory(0x00, to: 0x0077)
  runtime.writeMemory(0x05, to: 0x007B)
  runtime.writeMemory(0x00, to: 0x0090)

  runtime.inputState = RuntimeInputState(button1: true)
  _ = runtime.renderCurrentFrame()

  #expect(runtime.runner.coarseSyntheticNMIEnabled == false)
  #expect(runtime.runner.dllDrivenSyntheticNMIEnabled)
  #expect(runtime.runner.syntheticStatusShadowHoldCycles == 0)

  runtime.inputState = RuntimeInputState()
  _ = runtime.renderCurrentFrame()

  #expect(runtime.runner.coarseSyntheticNMIEnabled == false)
  #expect(runtime.runner.dllDrivenSyntheticNMIEnabled)
  #expect(runtime.runner.syntheticStatusShadowHoldCycles == 0)
}

@Test
func xenophobeProfileKeepsDLLDrivenSyntheticNMIAliveAcrossTitleMenuTransition() throws {
  let rom = makeLoopingROM()
  let cartridge = CartridgeImage(
    sourceURL: URL(fileURLWithPath: "/tmp/Xenophobe-TitleMenuTransitionDLLDrivenNMI.a78"),
    data: rom,
    format: .a78(
      header: try #require(A78Header(data: makeA78ROM(title: "Xenophobe", payload: rom))))
  )
  let runtime = try VisibleRuntime(cartridge: cartridge)

  runtime.writeMemory(0x40, to: 0x003C)
  runtime.writeMemory(0x18, to: 0x002C)
  runtime.writeMemory(0x00, to: 0x0030)
  runtime.writeMemory(0x00, to: 0x1800)
  runtime.writeMemory(0x19, to: 0x1801)
  runtime.writeMemory(0x00, to: 0x1802)
  runtime.writeMemory(0x00, to: 0x0074)
  runtime.writeMemory(0x00, to: 0x0076)
  runtime.writeMemory(0x00, to: 0x0077)
  runtime.writeMemory(0x05, to: 0x007B)
  runtime.writeMemory(0x00, to: 0x0090)

  runtime.inputState = RuntimeInputState(button1: true)
  _ = runtime.renderCurrentFrame()

  runtime.inputState = RuntimeInputState()
  runtime.writeMemory(0x43, to: 0x003C)
  _ = runtime.renderCurrentFrame()

  #expect(runtime.runner.automaticSyntheticStatusShadowEnabled == false)
  #expect(runtime.runner.coarseSyntheticNMIEnabled == false)
  #expect(runtime.runner.dllDrivenSyntheticNMIEnabled)
  #expect(runtime.runner.syntheticStatusShadowHoldCycles == 0)
}

@Test
func xenophobeProfileKeepsSyntheticStatusShadowEnabledInTitleInputWindowScene() throws {
  let rom = makeLoopingROM()
  let cartridge = CartridgeImage(
    sourceURL: URL(fileURLWithPath: "/tmp/Xenophobe-TitleInputWindowStatusShadow.a78"),
    data: rom,
    format: .a78(
      header: try #require(A78Header(data: makeA78ROM(title: "Xenophobe", payload: rom))))
  )
  let runtime = try VisibleRuntime(cartridge: cartridge)

  runtime.writeMemory(0x43, to: 0x003C)
  runtime.writeMemory(0x18, to: 0x002C)
  runtime.writeMemory(0x00, to: 0x0030)
  runtime.writeMemory(0x00, to: 0x1800)
  runtime.writeMemory(0x19, to: 0x1801)
  runtime.writeMemory(0x00, to: 0x1802)
  runtime.writeMemory(0x00, to: 0x0074)
  runtime.writeMemory(0x00, to: 0x0076)
  runtime.writeMemory(0x00, to: 0x0077)
  runtime.writeMemory(0x00, to: 0x007B)
  runtime.writeMemory(0x02, to: 0x007C)
  runtime.writeMemory(0x02, to: 0x007D)
  runtime.writeMemory(0x00, to: 0x0090)

  _ = runtime.renderCurrentFrame()

  #expect(runtime.runner.automaticSyntheticStatusShadowEnabled)
  #expect(runtime.runner.coarseSyntheticNMIEnabled == false)
  #expect(runtime.runner.dllDrivenSyntheticNMIEnabled == false)
}

@Test
func xenophobeProfileReEnablesCoarseSyntheticNMIInTitleInputWindowSceneWhileInputIsActive() throws {
  let rom = makeLoopingROM()
  let cartridge = CartridgeImage(
    sourceURL: URL(fileURLWithPath: "/tmp/Xenophobe-TitleInputWindowCoarseNMI.a78"),
    data: rom,
    format: .a78(
      header: try #require(A78Header(data: makeA78ROM(title: "Xenophobe", payload: rom))))
  )
  let runtime = try VisibleRuntime(cartridge: cartridge)

  runtime.writeMemory(0x43, to: 0x003C)
  runtime.writeMemory(0x18, to: 0x002C)
  runtime.writeMemory(0x00, to: 0x0030)
  runtime.writeMemory(0x00, to: 0x1800)
  runtime.writeMemory(0x19, to: 0x1801)
  runtime.writeMemory(0x00, to: 0x1802)
  runtime.writeMemory(0x00, to: 0x0074)
  runtime.writeMemory(0x00, to: 0x0076)
  runtime.writeMemory(0x00, to: 0x0077)
  runtime.writeMemory(0x00, to: 0x007B)
  runtime.writeMemory(0x02, to: 0x007C)
  runtime.writeMemory(0x02, to: 0x007D)
  runtime.writeMemory(0x00, to: 0x0090)
  runtime.inputState = RuntimeInputState(button1: true)

  _ = runtime.renderCurrentFrame()

  #expect(runtime.runner.automaticSyntheticStatusShadowEnabled)
  #expect(runtime.runner.coarseSyntheticNMIEnabled)
  #expect(runtime.runner.dllDrivenSyntheticNMIEnabled == false)
  #expect(runtime.runner.syntheticStatusShadowHoldCycles == 0)
}

@Test
func xenophobeProfileReEnablesDLLDrivenSyntheticNMIInCutsceneInputScene() throws {
  let rom = makeLoopingROM()
  let cartridge = CartridgeImage(
    sourceURL: URL(fileURLWithPath: "/tmp/Xenophobe-CutsceneInputDLLDrivenNMI.a78"),
    data: rom,
    format: .a78(
      header: try #require(A78Header(data: makeA78ROM(title: "Xenophobe", payload: rom))))
  )
  let runtime = try VisibleRuntime(cartridge: cartridge)

  runtime.writeMemory(0x43, to: 0x003C)
  runtime.writeMemory(0x18, to: 0x002C)
  runtime.writeMemory(0x00, to: 0x0030)
  runtime.writeMemory(0x00, to: 0x1800)
  runtime.writeMemory(0x19, to: 0x1801)
  runtime.writeMemory(0x00, to: 0x1802)
  runtime.writeMemory(0xA0, to: 0x0074)
  runtime.writeMemory(0x00, to: 0x0076)
  runtime.writeMemory(0x00, to: 0x0077)
  runtime.writeMemory(0x00, to: 0x007B)
  runtime.writeMemory(0x0E, to: 0x0090)
  runtime.inputState = RuntimeInputState(button2: true)

  _ = runtime.renderCurrentFrame()

  #expect(runtime.runner.automaticSyntheticStatusShadowEnabled == false)
  #expect(runtime.runner.coarseSyntheticNMIEnabled == false)
  #expect(runtime.runner.dllDrivenSyntheticNMIEnabled)
  #expect(runtime.runner.syntheticStatusShadowHoldCycles == 0)
}

@Test
func xenophobeProfileKeepsDLLDrivenSyntheticNMIDisabledInCutsceneInputSceneWithoutInput() throws {
  let rom = makeLoopingROM()
  let cartridge = CartridgeImage(
    sourceURL: URL(fileURLWithPath: "/tmp/Xenophobe-CutsceneInputDLLDrivenNMI-NoInput.a78"),
    data: rom,
    format: .a78(
      header: try #require(A78Header(data: makeA78ROM(title: "Xenophobe", payload: rom))))
  )
  let runtime = try VisibleRuntime(cartridge: cartridge)

  runtime.writeMemory(0x43, to: 0x003C)
  runtime.writeMemory(0x18, to: 0x002C)
  runtime.writeMemory(0x00, to: 0x0030)
  runtime.writeMemory(0x00, to: 0x1800)
  runtime.writeMemory(0x19, to: 0x1801)
  runtime.writeMemory(0x00, to: 0x1802)
  runtime.writeMemory(0xA0, to: 0x0074)
  runtime.writeMemory(0x00, to: 0x0076)
  runtime.writeMemory(0x00, to: 0x0077)
  runtime.writeMemory(0x00, to: 0x007B)
  runtime.writeMemory(0x0E, to: 0x0090)

  _ = runtime.renderCurrentFrame()

  #expect(runtime.runner.automaticSyntheticStatusShadowEnabled == false)
  #expect(runtime.runner.coarseSyntheticNMIEnabled == false)
  #expect(runtime.runner.dllDrivenSyntheticNMIEnabled == false)
  #expect(runtime.runner.syntheticStatusShadowHoldCycles == 0)
}

@Test
func xenophobeProfileKeepsDLLDrivenSyntheticNMIDisabledInBadLoopInputScene() throws {
  let rom = makeLoopingROM()
  let cartridge = CartridgeImage(
    sourceURL: URL(fileURLWithPath: "/tmp/Xenophobe-BadLoopInputDLLDrivenNMI.a78"),
    data: rom,
    format: .a78(
      header: try #require(A78Header(data: makeA78ROM(title: "Xenophobe", payload: rom))))
  )
  let runtime = try VisibleRuntime(cartridge: cartridge)

  runtime.writeMemory(0x43, to: 0x003C)
  runtime.writeMemory(0x18, to: 0x002C)
  runtime.writeMemory(0x00, to: 0x0030)
  runtime.writeMemory(0x00, to: 0x1800)
  runtime.writeMemory(0x19, to: 0x1801)
  runtime.writeMemory(0x00, to: 0x1802)
  runtime.writeMemory(0x00, to: 0x0074)
  runtime.writeMemory(0x00, to: 0x0076)
  runtime.writeMemory(0x00, to: 0x0077)
  runtime.writeMemory(0x00, to: 0x007B)
  runtime.writeMemory(0x00, to: 0x0090)
  runtime.inputState = RuntimeInputState(button1: true)

  _ = runtime.renderCurrentFrame()

  #expect(runtime.runner.automaticSyntheticStatusShadowEnabled == false)
  #expect(runtime.runner.coarseSyntheticNMIEnabled == false)
  #expect(runtime.runner.dllDrivenSyntheticNMIEnabled == false)
  #expect(runtime.runner.syntheticStatusShadowHoldCycles == 0)
}

@Test
func xenophobeProfileLatchesDLLDrivenSyntheticNMIOnInGameplayScene() throws {
  let rom = makeLoopingROM()
  let cartridge = CartridgeImage(
    sourceURL: URL(fileURLWithPath: "/tmp/Xenophobe-GameplayDLLDrivenNMI.a78"),
    data: rom,
    format: .a78(
      header: try #require(A78Header(data: makeA78ROM(title: "Xenophobe", payload: rom))))
  )
  let runtime = try VisibleRuntime(cartridge: cartridge)

  runtime.writeMemory(0x40, to: 0x003C)
  runtime.writeMemory(0x18, to: 0x002C)
  runtime.writeMemory(0x00, to: 0x0030)
  runtime.writeMemory(0x00, to: 0x1800)
  runtime.writeMemory(0x19, to: 0x1801)
  runtime.writeMemory(0x00, to: 0x1802)
  runtime.writeMemory(0xE0, to: 0x0074)
  runtime.writeMemory(0xA0, to: 0x0076)
  runtime.writeMemory(0x37, to: 0x0077)
  runtime.writeMemory(0x00, to: 0x0083)

  _ = runtime.renderCurrentFrame()

  #expect(runtime.runner.dllDrivenSyntheticNMIEnabled)
}

@Test
func galagaProfileDoesNotEnableDLLDrivenNMIWhileStuckInLoaderLoop() throws {
  let rom = makeTestROMPayload(
    [0x4C, 0xFE, 0x82],
    extraWrites: [(0x02FE, [0x4C, 0xFE, 0x82])]
  )
  let cartridge = CartridgeImage(
    sourceURL: URL(fileURLWithPath: "/tmp/GalagaLoaderLoop.a78"),
    data: rom,
    format: .a78(header: try #require(A78Header(data: makeA78ROM(title: "Galaga", payload: rom))))
  )
  let runtime = try VisibleRuntime(cartridge: cartridge)

  runtime.writeMemory(0x40, to: 0x003C)
  runtime.writeMemory(0x01, to: 0x002C)
  runtime.writeMemory(0x00, to: 0x0030)
  runtime.writeMemory(0xAB, to: 0x0076)
  runtime.writeMemory(0x00, to: 0x0077)
  runtime.writeMemory(0xFC, to: 0x1E59)
  runtime.writeMemory(0x48, to: 0x1E5A)

  for _ in 0..<12 {
    _ = try runtime.advanceFrame()
  }

  #expect(runtime.runner.cpuState.registers.programCounter == 0x82FE)
  #expect(runtime.runner.dllDrivenSyntheticNMIEnabled == false)
}

@Test
func galagaProfileDoesNotLatchDLLDrivenNMIInBadFC48State() throws {
  let rom = makeLoopingROM()
  let cartridge = CartridgeImage(
    sourceURL: URL(fileURLWithPath: "/tmp/GalagaBadLatch.a78"),
    data: rom,
    format: .a78(header: try #require(A78Header(data: makeA78ROM(title: "Galaga", payload: rom))))
  )
  let runtime = try VisibleRuntime(cartridge: cartridge)

  runtime.writeMemory(0x40, to: 0x003C)
  runtime.writeMemory(0x01, to: 0x002C)
  runtime.writeMemory(0x00, to: 0x0030)
  runtime.writeMemory(0xAB, to: 0x0076)
  runtime.writeMemory(0x08, to: 0x0077)
  runtime.writeMemory(0xFC, to: 0x1E59)
  runtime.writeMemory(0x48, to: 0x1E5A)

  for _ in 0..<10 {
    _ = try runtime.advanceFrame()
  }

  #expect(runtime.runner.dllDrivenSyntheticNMIEnabled == false)
}

@Test
func galagaProfileDoesNotLatchDLLDrivenNMIInBadFD49State() throws {
  let rom = makeLoopingROM()
  let cartridge = CartridgeImage(
    sourceURL: URL(fileURLWithPath: "/tmp/GalagaBadLatchFD49.a78"),
    data: rom,
    format: .a78(header: try #require(A78Header(data: makeA78ROM(title: "Galaga", payload: rom))))
  )
  let runtime = try VisibleRuntime(cartridge: cartridge)

  runtime.writeMemory(0x40, to: 0x003C)
  runtime.writeMemory(0x01, to: 0x002C)
  runtime.writeMemory(0x00, to: 0x0030)
  runtime.writeMemory(0xAB, to: 0x0076)
  runtime.writeMemory(0x08, to: 0x0077)
  runtime.writeMemory(0xFD, to: 0x1E59)
  runtime.writeMemory(0x49, to: 0x1E5A)

  for _ in 0..<10 {
    _ = try runtime.advanceFrame()
  }

  #expect(runtime.runner.dllDrivenSyntheticNMIEnabled == false)
}

@Test
func galagaProfileKeepsDLLDrivenNMIDisabledAtKnownGoodStates() throws {
  let rom = makeLoopingROM()
  let cartridge = CartridgeImage(
    sourceURL: URL(fileURLWithPath: "/tmp/GalagaLatch.a78"),
    data: rom,
    format: .a78(header: try #require(A78Header(data: makeA78ROM(title: "Galaga", payload: rom))))
  )
  let runtime = try VisibleRuntime(cartridge: cartridge)

  runtime.writeMemory(0x40, to: 0x003C)
  runtime.writeMemory(0x01, to: 0x002C)
  runtime.writeMemory(0x00, to: 0x0030)
  runtime.writeMemory(0xAB, to: 0x0076)
  runtime.writeMemory(0x08, to: 0x0077)
  runtime.writeMemory(0xDE, to: 0x1E59)
  runtime.writeMemory(0x52, to: 0x1E5A)

  for _ in 0..<10 {
    _ = try runtime.advanceFrame()
  }

  #expect(runtime.runner.dllDrivenSyntheticNMIEnabled == false)
}

@Test
func mariaDirectObjectUsesSeparateRasterPages() throws {
  let runtime = try makeSyntheticMariaRuntime()
  seedMariaPalettes(into: runtime, palette0: [0x1C, 0x3C, 0x5C])
  seedMariaDLL(into: runtime, dllBase: 0x0100, displayListBase: 0x0200, offset: 0x01, zoneHeight: 2)
  seedMariaDirectObject(
    into: runtime,
    displayListBase: 0x0200,
    dataAddress: 0x3000,
    horizontalPosition: 0x08,
    paletteIndex: 0,
    widthBytes: 1
  )
  runtime.writeMemory(0b1010_1010, to: 0x3100)
  runtime.writeMemory(0x00, to: 0x3000)

  let frame = runtime.renderCurrentFrame()
  let firstRowPixel = rgba(atX: 16, y: 0, in: frame)
  let secondRowPixel = rgba(atX: 16, y: 1, in: frame)

  #expect(firstRowPixel != [0, 0, 0, 255])
  #expect(secondRowPixel == [0, 0, 0, 255])
}

@Test
func mariaIndirectObjectAdvancesGraphicsPageForwardPerRaster() throws {
  let runtime = try makeSyntheticMariaRuntime()
  seedMariaPalettes(into: runtime, palette0: [0x1C, 0x3C, 0x5C])
  runtime.writeMemory(0x20, to: 0x0034)
  seedMariaDLL(into: runtime, dllBase: 0x0100, displayListBase: 0x0200, offset: 0x01, zoneHeight: 2)
  seedMariaExtendedObject(
    into: runtime,
    displayListBase: 0x0200,
    dataAddress: 0x0300,
    horizontalPosition: 0x08,
    paletteIndex: 0,
    widthBytes: 1,
    indirect: true,
    writeMode: false
  )

  runtime.writeMemory(0x22, to: 0x0300)
  runtime.writeMemory(0x00, to: 0x2022)
  runtime.writeMemory(0b1010_1010, to: 0x2122)

  let frame = runtime.renderCurrentFrame()
  let firstRowPixel = rgba(atX: 16, y: 0, in: frame)
  let secondRowPixel = rgba(atX: 16, y: 1, in: frame)

  #expect(firstRowPixel != [0, 0, 0, 255])
  #expect(secondRowPixel == [0, 0, 0, 255])
}

@Test
func mariaIndirectObjectIgnoresHoleyMaskForCharacterGlyphData() throws {
  let runtime = try makeSyntheticMariaRuntime()
  seedMariaPalettes(into: runtime, palette0: [0x1C, 0x3C, 0x5C])
  runtime.writeMemory(0x90, to: 0x0034)
  seedMariaDLL(
    into: runtime,
    dllBase: 0x0100,
    displayListBase: 0x0200,
    offset: 0x00,
    zoneHeight: 1,
    holey16: true
  )
  seedMariaExtendedObject(
    into: runtime,
    displayListBase: 0x0200,
    dataAddress: 0x0300,
    horizontalPosition: 0x08,
    paletteIndex: 0,
    widthBytes: 1,
    indirect: true,
    writeMode: false
  )

  runtime.writeMemory(0x22, to: 0x0300)
  runtime.writeMemory(0b1111_0000, to: 0x9022)

  let frame = runtime.renderCurrentFrame()
  let pixel = rgba(atX: 16, y: 0, in: frame)

  #expect(pixel != [0, 0, 0, 255])
}

@Test
func mariaIndirectObjectUsesDoubleByteCharactersWhenCtrlBitFourIsClear() throws {
  let runtime = try makeSyntheticMariaRuntime()
  seedMariaPalettes(into: runtime, palette0: [0x1C, 0x3C, 0x5C])
  runtime.writeMemory(0x90, to: 0x0034)
  seedMariaDLL(into: runtime, dllBase: 0x0100, displayListBase: 0x0200, offset: 0x00, zoneHeight: 1)
  seedMariaExtendedObject(
    into: runtime,
    displayListBase: 0x0200,
    dataAddress: 0x0300,
    horizontalPosition: 0x08,
    paletteIndex: 0,
    widthBytes: 1,
    indirect: true,
    writeMode: false
  )

  runtime.writeMemory(0x22, to: 0x0300)
  runtime.writeMemory(0b1111_0000, to: 0x9022)
  runtime.writeMemory(0b1111_0000, to: 0x9023)

  let frame = runtime.renderCurrentFrame()
  let firstBytePixel = rgba(atX: 16, y: 0, in: frame)
  let secondBytePixel = rgba(atX: 24, y: 0, in: frame)

  #expect(firstBytePixel != [0, 0, 0, 255])
  #expect(secondBytePixel != [0, 0, 0, 255])
}

@Test
func mariaIndirectObjectUsesSingleByteCharactersWhenCtrlBitFourIsSet() throws {
  let runtime = try makeSyntheticMariaRuntime()
  runtime.writeMemory(0x50, to: 0x003C)
  seedMariaPalettes(into: runtime, palette0: [0x1C, 0x3C, 0x5C])
  runtime.writeMemory(0x90, to: 0x0034)
  seedMariaDLL(into: runtime, dllBase: 0x0100, displayListBase: 0x0200, offset: 0x00, zoneHeight: 1)
  seedMariaExtendedObject(
    into: runtime,
    displayListBase: 0x0200,
    dataAddress: 0x0300,
    horizontalPosition: 0x08,
    paletteIndex: 0,
    widthBytes: 1,
    indirect: true,
    writeMode: false
  )

  runtime.writeMemory(0x22, to: 0x0300)
  runtime.writeMemory(0b1111_0000, to: 0x9022)
  runtime.writeMemory(0b1111_0000, to: 0x9023)

  let frame = runtime.renderCurrentFrame()
  let firstBytePixel = rgba(atX: 16, y: 0, in: frame)
  let secondBytePixel = rgba(atX: 24, y: 0, in: frame)

  #expect(firstBytePixel != [0, 0, 0, 255])
  #expect(secondBytePixel == [0, 0, 0, 255])
}

@Test
func mariaFrameRenderLatchesDLLPointerAcrossScanlines() throws {
  let runtime = try makeSyntheticMariaRuntime()
  seedMariaPalettes(into: runtime, palette0: [0x1C, 0x3C, 0x5C])
  runtime.writeMemory(0x90, to: 0x0034)

  seedMariaDLL(into: runtime, dllBase: 0x0100, displayListBase: 0x0200, offset: 0x00, zoneHeight: 1)
  seedMariaDirectObject(
    into: runtime,
    displayListBase: 0x0200,
    dataAddress: 0x3000,
    horizontalPosition: 0x08,
    paletteIndex: 0,
    widthBytes: 1
  )
  runtime.writeMemory(0b1100_0000, to: 0x3000)

  seedMariaDLL(into: runtime, dllBase: 0x0400, displayListBase: 0x0500, offset: 0x00, zoneHeight: 1)
  seedMariaDirectObject(
    into: runtime,
    displayListBase: 0x0500,
    dataAddress: 0x3100,
    horizontalPosition: 0x08,
    paletteIndex: 0,
    widthBytes: 1
  )
  runtime.writeMemory(0b0000_0000, to: 0x3100)

  runtime.writeMemory(0x01, to: 0x002C)
  runtime.writeMemory(0x00, to: 0x0030)
  _ = runtime.renderCurrentFrame()

  runtime.writeMemory(0x04, to: 0x002C)
  runtime.writeMemory(0x00, to: 0x0030)
  let frame = runtime.renderCurrentFrame()

  let latchedPixel = rgba(atX: 16, y: 0, in: frame)
  #expect(latchedPixel != [0, 0, 0, 255])
}

@Test
func mariaDirectHeaderAllowsPaletteBitSixWithoutBecomingExtended() throws {
  let runtime = try makeSyntheticMariaRuntime()
  seedMariaPalettes(into: runtime, palette0: [0x1C, 0x3C, 0x5C])
  seedMariaPalettes(into: runtime, palette2: [0x2C, 0x4C, 0x6C])
  seedMariaDLL(into: runtime, dllBase: 0x0100, displayListBase: 0x0200, offset: 0x00, zoneHeight: 1)
  seedMariaDirectObject(
    into: runtime,
    displayListBase: 0x0200,
    dataAddress: 0x3000,
    horizontalPosition: 0x08,
    paletteIndex: 2,
    widthBytes: 1
  )
  seedMariaDirectObject(
    into: runtime,
    displayListBase: 0x0204,
    dataAddress: 0x3100,
    horizontalPosition: 0x10,
    paletteIndex: 0,
    widthBytes: 1
  )

  runtime.writeMemory(0b1111_0000, to: 0x3000)
  runtime.writeMemory(0b1111_0000, to: 0x3100)

  let frame = runtime.renderCurrentFrame()
  let firstObjectPixel = rgba(atX: 16, y: 0, in: frame)
  let secondObjectPixel = rgba(atX: 32, y: 0, in: frame)

  #expect(firstObjectPixel != [0, 0, 0, 255])
  #expect(secondObjectPixel != [0, 0, 0, 255])
}

@Test
func mariaExtendedWidthThirtyTwoObjectAtLeftEdgeStillRenders() throws {
  let runtime = try makeSyntheticMariaRuntime()
  seedMariaPalettes(into: runtime, palette0: [0x1C, 0x3C, 0x5C])
  seedMariaDLL(into: runtime, dllBase: 0x0100, displayListBase: 0x0200, offset: 0x00, zoneHeight: 1)
  seedMariaExtendedObject(
    into: runtime,
    displayListBase: 0x0200,
    dataAddress: 0x3000,
    horizontalPosition: 0x00,
    paletteIndex: 0,
    widthBytes: 32,
    indirect: false,
    writeMode: false
  )

  runtime.writeMemory(0b1111_0000, to: 0x3000)

  let frame = runtime.renderCurrentFrame()
  let leftEdgePixel = rgba(atX: 0, y: 0, in: frame)

  #expect(leftEdgePixel != [0, 0, 0, 255])
}

@Test
func mariaExtendedWriteModePersistsToFollowingDirectObjects() throws {
  let runtime = try makeSyntheticMariaRuntime()
  seedMariaPalettes(into: runtime, palette0: [0x1C, 0x3C, 0x5C])
  seedMariaDLL(into: runtime, dllBase: 0x0100, displayListBase: 0x0200, offset: 0x00, zoneHeight: 1)
  seedMariaExtendedObject(
    into: runtime,
    displayListBase: 0x0200,
    dataAddress: 0x3000,
    horizontalPosition: 0x00,
    paletteIndex: 0,
    widthBytes: 1,
    indirect: false,
    writeMode: true
  )
  seedMariaDirectObject(
    into: runtime,
    displayListBase: 0x0205,
    dataAddress: 0x3100,
    horizontalPosition: 0x08,
    paletteIndex: 0,
    widthBytes: 1
  )

  runtime.writeMemory(0b1111_0000, to: 0x3000)
  runtime.writeMemory(0b1100_0000, to: 0x3100)

  let frame = runtime.renderCurrentFrame()
  let persistedWriteModePixel = rgba(atX: 16, y: 0, in: frame)

  #expect(persistedWriteModePixel != [0, 0, 0, 255])
}

@Test
func maria320BObjectsUseTwoPixelXGridAndFourPixelByteWidth() throws {
  let runtime = try makeSyntheticMariaRuntime()
  runtime.writeMemory(0x42, to: 0x003C)
  seedMariaPalettes(into: runtime, palette0: [0x1C, 0x3C, 0x5C])
  seedMariaDLL(into: runtime, dllBase: 0x0100, displayListBase: 0x0200, offset: 0x00, zoneHeight: 1)
  seedMariaExtendedObject(
    into: runtime,
    displayListBase: 0x0200,
    dataAddress: 0x3000,
    horizontalPosition: 0x08,
    paletteIndex: 0,
    widthBytes: 1,
    indirect: false,
    writeMode: true
  )
  runtime.writeMemory(0b1111_0000, to: 0x3000)

  let frame = runtime.renderCurrentFrame()
  let objectLeft = rgba(atX: 16, y: 0, in: frame)
  let objectRight = rgba(atX: 19, y: 0, in: frame)
  let pixelBeforeObject = rgba(atX: 15, y: 0, in: frame)
  let pixelAfterObject = rgba(atX: 20, y: 0, in: frame)

  #expect(objectLeft != [0, 0, 0, 255])
  #expect(objectRight != [0, 0, 0, 255])
  #expect(pixelBeforeObject == [0, 0, 0, 255])
  #expect(pixelAfterObject == [0, 0, 0, 255])
}

@Test
func mariaBackgroundZeroRendersBlack() throws {
  let runtime = try makeSyntheticMariaRuntime()
  seedMariaDLL(into: runtime, dllBase: 0x0100, displayListBase: 0x0200, offset: 0x00, zoneHeight: 1)

  let frame = runtime.renderCurrentFrame()
  let backgroundPixel = rgba(atX: 0, y: 0, in: frame)

  #expect(backgroundPixel == [0, 0, 0, 255])
}

@Test
func mariaLowLumaHueEightRendersAsNeutral() throws {
  let runtime = try makeSyntheticMariaRuntime()
  seedMariaPalettes(into: runtime, palette0: [0x87, 0x87, 0x87])
  seedMariaDLL(into: runtime, dllBase: 0x0100, displayListBase: 0x0200, offset: 0x00, zoneHeight: 1)
  seedMariaDirectObject(
    into: runtime,
    displayListBase: 0x0200,
    dataAddress: 0x3000,
    horizontalPosition: 0x08,
    paletteIndex: 0,
    widthBytes: 1
  )
  runtime.writeMemory(0b0100_0000, to: 0x3000)

  let frame = runtime.renderCurrentFrame()
  let pixel = rgba(atX: 16, y: 0, in: frame)

  #expect(pixel[0] == pixel[1])
  #expect(pixel[1] == pixel[2])
}

@Test
func headlessRunnerSupportsMilestone3OpcodeBringUpSet() throws {
  let romPayload = makeTestROMPayload([
    0xA9, 0x01,
    0x85, 0x10,
    0x05, 0x10,
    0x09, 0x04,
    0xA2, 0x05,
    0x86, 0x20,
    0xE4, 0x20,
    0xA0, 0x07,
    0x84, 0x21,
    0xC4, 0x21,
    0x38,
    0xA9, 0x03,
    0x8D, 0x00, 0x02,
    0xCE, 0x00, 0x02,
    0xED, 0x00, 0x02,
    0x8D, 0x01, 0x02,
    0xA9, 0xF0,
    0x8D, 0x02, 0x02,
    0xA9, 0x0F,
    0x4D, 0x02, 0x02,
    0x8D, 0x03, 0x02,
    0xA9, 0x3E,
    0x8D, 0x08, 0x02,
    0xA9, 0x80,
    0x8D, 0x09, 0x02,
    0x50, 0x03,
    0xA9, 0x00,
    0x00,
    0x6C, 0x08, 0x02,
  ])
  let fileURL = try writeTemporaryROM(
    named: "milestone3-opcodes.a78",
    data: makeA78ROM(title: "Milestone 3 Opcodes", payload: romPayload)
  )
  let cartridge = try CartridgeLoader.load(from: fileURL)
  var runner = try HeadlessRunner(cartridge: cartridge)
  let result = try runner.run(steps: 28, captureTrace: false)

  #expect(result.cpuState.haltReason == .brk)
  #expect(result.cpuState.registers.accumulator == 0x80)
  #expect(result.cpuState.registers.x == 0x05)
  #expect(result.cpuState.registers.y == 0x07)
  #expect(runner.bus.read(0x0201) == 0x01)
  #expect(runner.bus.read(0x0203) == 0xFF)
}

@Test
func headlessRunnerServicesSyntheticNMI() throws {
  let payload = makeTestROMPayload(
    [
      0x78,  // SEI - NMI should still fire
      0xEA,  // NOP
      0x4C, 0x01, 0x80,  // JMP $8001
    ],
    nmiVector: 0x9000,
    extraWrites: [(0x1000, [0xE6, 0x10, 0x40])]  // INC $10 ; RTI
  )
  let cartridge = CartridgeImage(
    sourceURL: URL(fileURLWithPath: "/tmp/irq-test.bin"),
    data: payload,
    format: .raw
  )
  var runner = try HeadlessRunner(cartridge: cartridge)
  runner.write(0x40, to: 0x003C)
  runner.write(0x01, to: 0x002C)
  runner.write(0x00, to: 0x0030)
  runner.write(0x80, to: 0x0100)
  runner.write(0x02, to: 0x0101)
  runner.write(0x00, to: 0x0102)
  runner.write(0x00, to: 0x0103)
  runner.write(0x00, to: 0x0104)
  runner.write(0x00, to: 0x0105)
  runner.write(0x00, to: 0x0200)
  runner.write(0x00, to: 0x0201)
  _ = try runner.run(steps: 3_000, captureTrace: false)

  #expect(runner.bus.read(0x0010) > 0)
  #expect(runner.cpuState.haltReason == nil)
}

@Test
func syntheticStatusShadowHoldCanOverrideLowPhase() throws {
  let payload = makeTestROMPayload(
    [
      0x78,  // SEI - synthetic NMI should still fire
      0xEA,  // NOP
      0x4C, 0x01, 0x80,  // JMP $8001
    ],
    nmiVector: 0x9000,
    extraWrites: [(0x1000, [0xE6, 0x10, 0x40])]  // INC $10 ; RTI
  )
  let cartridge = CartridgeImage(
    sourceURL: URL(fileURLWithPath: "/tmp/status-hold-test.bin"),
    data: payload,
    format: .raw
  )
  var runner = try HeadlessRunner(cartridge: cartridge)
  runner.syntheticStatusShadowHoldCycles = 10_000
  runner.write(0x40, to: 0x003C)
  runner.write(0x01, to: 0x002C)
  runner.write(0x00, to: 0x0030)
  runner.write(0x80, to: 0x0100)
  runner.write(0x02, to: 0x0101)
  runner.write(0x00, to: 0x0102)
  runner.write(0x00, to: 0x0103)
  runner.write(0x00, to: 0x0104)
  runner.write(0x00, to: 0x0105)
  runner.write(0x00, to: 0x0200)
  runner.write(0x00, to: 0x0201)
  _ = try runner.run(steps: 3_000, captureTrace: false)

  #expect(runner.cpuState.registers.cycleCount % 4096 >= 1024)
  #expect(runner.bus.read(Atari7800MemoryMap.statusShadowAddress) == 0x80)
}

@Test
func syntheticNMIContextRemainsDiagnosticWithoutBlockingScheduling() throws {
  let payload = makeTestROMPayload(
    [
      0x78,  // SEI - synthetic NMI should still fire
      0xEA,  // NOP
      0x4C, 0x01, 0x80,  // JMP $8001
    ],
    nmiVector: 0x9000,
    extraWrites: [(0x1000, [0xE6, 0x10, 0x40])]  // INC $10 ; RTI
  )
  let cartridge = CartridgeImage(
    sourceURL: URL(fileURLWithPath: "/tmp/irq-test.bin"),
    data: payload,
    format: .raw
  )
  var runner = try HeadlessRunner(cartridge: cartridge)
  runner.write(0x40, to: 0x003C)
  runner.write(0x01, to: 0x002C)
  runner.write(0x00, to: 0x0030)
  runner.write(0x80, to: 0x0100)
  runner.write(0x02, to: 0x0101)
  runner.write(0x00, to: 0x0102)
  runner.write(0x00, to: 0x0103)
  runner.write(0x00, to: 0x0104)
  runner.write(0x00, to: 0x0105)
  runner.write(0x00, to: 0x0200)
  runner.write(0x00, to: 0x0201)

  runner.setSyntheticNMIContext(
    scanline: 37,
    activeDLLZoneIndex: 1,
    activeDLLZoneHeight: 1,
    activeDLLZoneLine: 0,
    activeDLLZoneGeneratesDLI: false,
    previousDLLZoneIndex: 0,
    previousDLLZoneGeneratesDLI: false,
    atZoneStart: true,
    expectedDLIBoundary: false
  )
  _ = try runner.run(steps: 5_000, captureTrace: false)

  #expect(runner.bus.read(0x0010) > 0)
  #expect(
    runner.recentSyntheticNMIEvents.contains(where: {
      $0.kind == "schedule" && $0.expectedDLIBoundary == false
    }))
  #expect(
    runner.recentSyntheticNMIEvents.contains(where: {
      $0.kind == "service" && $0.expectedDLIBoundary == false
    }))
}

@Test
func dllDrivenSyntheticNMIUsesLatchedDLIContextInsteadOfLiveBusState() throws {
  let payload = makeTestROMPayload(
    [
      0x78,  // SEI
      0xEA,  // NOP
      0x4C, 0x01, 0x80,  // JMP $8001
    ],
    nmiVector: 0x9000,
    extraWrites: [(0x1000, [0xE6, 0x10, 0x40])]  // INC $10 ; RTI
  )
  let cartridge = CartridgeImage(
    sourceURL: URL(fileURLWithPath: "/tmp/dll-driven-irq-test.bin"),
    data: payload,
    format: .raw
  )
  var runner = try HeadlessRunner(cartridge: cartridge)
  runner.dllDrivenSyntheticNMIEnabled = true
  runner.write(0x00, to: 0x003C)
  runner.write(0x00, to: 0x002C)
  runner.write(0x00, to: 0x0030)

  runner.setSyntheticNMIContext(
    scanline: 37,
    activeDLLZoneIndex: 1,
    activeDLLZoneHeight: 8,
    activeDLLZoneLine: 0,
    activeDLLZoneGeneratesDLI: false,
    previousDLLZoneIndex: 0,
    previousDLLZoneGeneratesDLI: true,
    atZoneStart: true,
    expectedDLIBoundary: true
  )
  _ = try runner.run(steps: 5_000, captureTrace: false)

  #expect(runner.bus.read(0x0010) > 0)
  #expect(
    runner.recentSyntheticNMIEvents.contains(where: { event in
      event.kind == "schedule" && event.previousDLLZoneGeneratesDLI == true
    })
  )
}

@Test
func headlessRunnerSupportsAdditionalOraAddressingModes() throws {
  let romPayload = makeTestROMPayload([
    0xA2, 0x01,  // LDX #$01
    0xA0, 0x02,  // LDY #$02
    0xA9, 0x00,  // LDA #$00
    0x15, 0x10,  // ORA $10,X
    0x19, 0x00, 0x02,  // ORA $0200,Y
    0x1D, 0x10, 0x02,  // ORA $0210,X
    0x01, 0x20,  // ORA ($20,X)
    0x11, 0x30,  // ORA ($30),Y
    0x00,  // BRK
  ])
  let cartridge = CartridgeImage(
    sourceURL: URL(fileURLWithPath: "/tmp/ora-addressing.bin"),
    data: romPayload,
    format: .raw
  )
  var runner = try HeadlessRunner(cartridge: cartridge)
  runner.write(0x01, to: 0x0011)
  runner.write(0x02, to: 0x0202)
  runner.write(0x04, to: 0x0211)
  runner.write(0x21, to: 0x0021)
  runner.write(0x02, to: 0x0022)
  runner.write(0x08, to: 0x0221)
  runner.write(0x40, to: 0x0030)
  runner.write(0x02, to: 0x0031)
  runner.write(0x10, to: 0x0242)

  let result = try runner.run(steps: 9, captureTrace: false)

  #expect(result.cpuState.haltReason == .brk)
  #expect(result.cpuState.registers.accumulator == 0x1F)
}

@Test
func headlessRunnerSupportsDecAbsoluteX() throws {
  let romPayload = makeTestROMPayload([
    0xA2, 0x01,  // LDX #$01
    0xDE, 0x0F, 0x02,  // DEC $020F,X
    0x00,  // BRK
  ])
  let cartridge = CartridgeImage(
    sourceURL: URL(fileURLWithPath: "/tmp/dec-absx.bin"),
    data: romPayload,
    format: .raw
  )
  var runner = try HeadlessRunner(cartridge: cartridge)
  runner.write(0x10, to: 0x0210)

  let result = try runner.run(steps: 3, captureTrace: false)

  #expect(result.cpuState.haltReason == .brk)
  #expect(runner.bus.read(0x0210) == 0x0F)
}

@Test
func headlessRunnerSupportsSed() throws {
  let romPayload = makeTestROMPayload([
    0xF8,  // SED
    0x00,  // BRK
  ])
  let cartridge = CartridgeImage(
    sourceURL: URL(fileURLWithPath: "/tmp/sed.bin"),
    data: romPayload,
    format: .raw
  )
  var runner = try HeadlessRunner(cartridge: cartridge)

  let result = try runner.run(steps: 2, captureTrace: false)

  #expect(result.cpuState.haltReason == .brk)
  #expect((result.cpuState.registers.status & 0x08) != 0)
}

@Test
func headlessRunnerSupportsLdaIndexedIndirect() throws {
  let romPayload = makeTestROMPayload([
    0xA2, 0x04,  // LDX #$04
    0xA1, 0x20,  // LDA ($20,X)
    0x00,  // BRK
  ])
  let cartridge = CartridgeImage(
    sourceURL: URL(fileURLWithPath: "/tmp/lda-indirectx.bin"),
    data: romPayload,
    format: .raw
  )
  var runner = try HeadlessRunner(cartridge: cartridge)
  runner.write(0x40, to: 0x0024)
  runner.write(0x02, to: 0x0025)
  runner.write(0x7E, to: 0x0240)

  let result = try runner.run(steps: 3, captureTrace: false)

  #expect(result.cpuState.haltReason == .brk)
  #expect(result.cpuState.registers.accumulator == 0x7E)
}

@Test
func headlessRunnerSupportsStaIndexedIndirect() throws {
  let romPayload = makeTestROMPayload([
    0xA2, 0x04,  // LDX #$04
    0xA9, 0x5A,  // LDA #$5A
    0x81, 0x20,  // STA ($20,X)
    0xAD, 0x40, 0x02,  // LDA $0240
    0x00,  // BRK
  ])
  let cartridge = CartridgeImage(
    sourceURL: URL(fileURLWithPath: "/tmp/sta-indirectx.bin"),
    data: romPayload,
    format: .raw
  )
  var runner = try HeadlessRunner(cartridge: cartridge)
  runner.write(0x40, to: 0x0024)
  runner.write(0x02, to: 0x0025)

  let result = try runner.run(steps: 5, captureTrace: false)

  #expect(result.cpuState.haltReason == .brk)
  #expect(result.cpuState.registers.accumulator == 0x5A)
  #expect(runner.bus.read(0x0240) == 0x5A)
}

@Test
func headlessRunnerSupportsOraAbsolute() throws {
  let romPayload = makeTestROMPayload([
    0xA9, 0x0F,  // LDA #$0F
    0x0D, 0x40, 0x02,  // ORA $0240
    0x00,  // BRK
  ])
  let cartridge = CartridgeImage(
    sourceURL: URL(fileURLWithPath: "/tmp/ora-absolute.bin"),
    data: romPayload,
    format: .raw
  )
  var runner = try HeadlessRunner(cartridge: cartridge)
  runner.write(0xF0, to: 0x0240)

  let result = try runner.run(steps: 3, captureTrace: false)

  #expect(result.cpuState.haltReason == .brk)
  #expect(result.cpuState.registers.accumulator == 0xFF)
}

@Test
func headlessRunnerSupportsEorAbsoluteY() throws {
  let romPayload = makeTestROMPayload([
    0xA0, 0x02,  // LDY #$02
    0xA9, 0xF0,  // LDA #$F0
    0x59, 0x40, 0x02,  // EOR $0240,Y
    0x00,  // BRK
  ])
  let cartridge = CartridgeImage(
    sourceURL: URL(fileURLWithPath: "/tmp/eor-absy.bin"),
    data: romPayload,
    format: .raw
  )
  var runner = try HeadlessRunner(cartridge: cartridge)
  runner.write(0x0F, to: 0x0242)

  let result = try runner.run(steps: 4, captureTrace: false)

  #expect(result.cpuState.haltReason == .brk)
  #expect(result.cpuState.registers.accumulator == 0xFF)
}

@Test
func headlessRunnerSupportsAslZeroPage() throws {
  let romPayload = makeTestROMPayload([
    0x06, 0x10,  // ASL $10
    0xA5, 0x10,  // LDA $10
    0x00,  // BRK
  ])
  let cartridge = CartridgeImage(
    sourceURL: URL(fileURLWithPath: "/tmp/asl-zp.bin"),
    data: romPayload,
    format: .raw
  )
  var runner = try HeadlessRunner(cartridge: cartridge)
  runner.write(0x81, to: 0x0010)

  let result = try runner.run(steps: 3, captureTrace: false)

  #expect(result.cpuState.haltReason == .brk)
  #expect(runner.bus.read(0x0010) == 0x02)
  #expect(result.cpuState.registers.accumulator == 0x02)
  #expect((result.cpuState.registers.status & 0x01) != 0)
}

@Test
func headlessRunnerSupportsAslAbsolute() throws {
  let romPayload = makeTestROMPayload([
    0x0E, 0x40, 0x02,  // ASL $0240
    0xAD, 0x40, 0x02,  // LDA $0240
    0x00,  // BRK
  ])
  let cartridge = CartridgeImage(
    sourceURL: URL(fileURLWithPath: "/tmp/asl-abs.bin"),
    data: romPayload,
    format: .raw
  )
  var runner = try HeadlessRunner(cartridge: cartridge)
  runner.write(0x81, to: 0x0240)

  let result = try runner.run(steps: 3, captureTrace: false)

  #expect(result.cpuState.haltReason == .brk)
  #expect(runner.bus.read(0x0240) == 0x02)
  #expect(result.cpuState.registers.accumulator == 0x02)
  #expect((result.cpuState.registers.status & 0x01) != 0)
}

@Test
func headlessRunnerSupportsAslAbsoluteX() throws {
  let romPayload = makeTestROMPayload([
    0xA2, 0x02,  // LDX #$02
    0x1E, 0x40, 0x02,  // ASL $0240,X
    0xAD, 0x42, 0x02,  // LDA $0242
    0x00,  // BRK
  ])
  let cartridge = CartridgeImage(
    sourceURL: URL(fileURLWithPath: "/tmp/asl-absx.bin"),
    data: romPayload,
    format: .raw
  )
  var runner = try HeadlessRunner(cartridge: cartridge)
  runner.write(0x81, to: 0x0242)

  let result = try runner.run(steps: 4, captureTrace: false)

  #expect(result.cpuState.haltReason == .brk)
  #expect(runner.bus.read(0x0242) == 0x02)
  #expect(result.cpuState.registers.accumulator == 0x02)
  #expect((result.cpuState.registers.status & 0x01) != 0)
}

@Test
func headlessRunnerSupportsRolAbsolute() throws {
  let romPayload = makeTestROMPayload([
    0x38,  // SEC
    0x2E, 0x40, 0x02,  // ROL $0240
    0xAD, 0x40, 0x02,  // LDA $0240
    0x00,  // BRK
  ])
  let cartridge = CartridgeImage(
    sourceURL: URL(fileURLWithPath: "/tmp/rol-abs.bin"),
    data: romPayload,
    format: .raw
  )
  var runner = try HeadlessRunner(cartridge: cartridge)
  runner.write(0x80, to: 0x0240)

  let result = try runner.run(steps: 4, captureTrace: false)

  #expect(result.cpuState.haltReason == .brk)
  #expect(runner.bus.read(0x0240) == 0x01)
  #expect(result.cpuState.registers.accumulator == 0x01)
  #expect((result.cpuState.registers.status & 0x01) != 0)
}

@Test
func headlessRunnerSupportsRolAbsoluteX() throws {
  let romPayload = makeTestROMPayload([
    0xA2, 0x02,  // LDX #$02
    0x38,  // SEC
    0x3E, 0x40, 0x02,  // ROL $0240,X
    0xAD, 0x42, 0x02,  // LDA $0242
    0x00,  // BRK
  ])
  let cartridge = CartridgeImage(
    sourceURL: URL(fileURLWithPath: "/tmp/rol-absx.bin"),
    data: romPayload,
    format: .raw
  )
  var runner = try HeadlessRunner(cartridge: cartridge)
  runner.write(0x80, to: 0x0242)

  let result = try runner.run(steps: 5, captureTrace: false)

  #expect(result.cpuState.haltReason == .brk)
  #expect(runner.bus.read(0x0242) == 0x01)
  #expect(result.cpuState.registers.accumulator == 0x01)
  #expect((result.cpuState.registers.status & 0x01) != 0)
}

@Test
func headlessRunnerSupportsNopAbsoluteX() throws {
  let romPayload = makeTestROMPayload([
    0xA2, 0x03,  // LDX #$03
    0x3C, 0x40, 0x02,  // NOP $0240,X
    0xA9, 0x5A,  // LDA #$5A
    0x00,  // BRK
  ])
  let cartridge = CartridgeImage(
    sourceURL: URL(fileURLWithPath: "/tmp/nop-absx.bin"),
    data: romPayload,
    format: .raw
  )
  var runner = try HeadlessRunner(cartridge: cartridge)

  let result = try runner.run(steps: 4, captureTrace: false)

  #expect(result.cpuState.haltReason == .brk)
  #expect(result.cpuState.registers.accumulator == 0x5A)
  #expect(result.cpuState.registers.x == 0x03)
}

@Test
func headlessRunnerSupportsSaxZeroPage() throws {
  let romPayload = makeTestROMPayload([
    0xA9, 0xCC,  // LDA #$CC
    0xA2, 0xAA,  // LDX #$AA
    0x87, 0x10,  // SAX $10
    0xA5, 0x10,  // LDA $10
    0x00,  // BRK
  ])
  let cartridge = CartridgeImage(
    sourceURL: URL(fileURLWithPath: "/tmp/sax-zp.bin"),
    data: romPayload,
    format: .raw
  )
  var runner = try HeadlessRunner(cartridge: cartridge)

  let result = try runner.run(steps: 5, captureTrace: false)

  #expect(result.cpuState.haltReason == .brk)
  #expect(runner.bus.read(0x0010) == 0x88)
  #expect(result.cpuState.registers.accumulator == 0x88)
}

@Test
func headlessRunnerSupportsAdcIndexedIndirect() throws {
  let romPayload = makeTestROMPayload([
    0xA2, 0x04,  // LDX #$04
    0x18,  // CLC
    0xA9, 0x10,  // LDA #$10
    0x61, 0x20,  // ADC ($20,X)
    0x00,  // BRK
  ])
  let cartridge = CartridgeImage(
    sourceURL: URL(fileURLWithPath: "/tmp/adc-indirectx.bin"),
    data: romPayload,
    format: .raw
  )
  var runner = try HeadlessRunner(cartridge: cartridge)
  runner.write(0x40, to: 0x0024)
  runner.write(0x02, to: 0x0025)
  runner.write(0x22, to: 0x0240)

  let result = try runner.run(steps: 5, captureTrace: false)

  #expect(result.cpuState.haltReason == .brk)
  #expect(result.cpuState.registers.accumulator == 0x32)
}

@Test
func headlessRunnerSupportsAdcIndirectIndexed() throws {
  let romPayload = makeTestROMPayload([
    0xA0, 0x02,  // LDY #$02
    0x18,  // CLC
    0xA9, 0x10,  // LDA #$10
    0x71, 0x20,  // ADC ($20),Y
    0x00,  // BRK
  ])
  let cartridge = CartridgeImage(
    sourceURL: URL(fileURLWithPath: "/tmp/adc-indirecty.bin"),
    data: romPayload,
    format: .raw
  )
  var runner = try HeadlessRunner(cartridge: cartridge)
  runner.write(0x40, to: 0x0020)
  runner.write(0x02, to: 0x0021)
  runner.write(0x22, to: 0x0242)

  let result = try runner.run(steps: 5, captureTrace: false)

  #expect(result.cpuState.haltReason == .brk)
  #expect(result.cpuState.registers.accumulator == 0x32)
}

@Test
func headlessRunnerSupportsAdcZeroPageIndexed() throws {
  let romPayload = makeTestROMPayload([
    0xA2, 0x04,  // LDX #$04
    0x18,  // CLC
    0xA9, 0x10,  // LDA #$10
    0x75, 0x20,  // ADC $20,X
    0x00,  // BRK
  ])
  let cartridge = CartridgeImage(
    sourceURL: URL(fileURLWithPath: "/tmp/adc-zpx.bin"),
    data: romPayload,
    format: .raw
  )
  var runner = try HeadlessRunner(cartridge: cartridge)
  runner.write(0x22, to: 0x0024)

  let result = try runner.run(steps: 5, captureTrace: false)

  #expect(result.cpuState.haltReason == .brk)
  #expect(result.cpuState.registers.accumulator == 0x32)
}

@Test
func headlessRunnerSupportsBranchOnOverflowSet() throws {
  let romPayload = makeTestROMPayload([
    0xA9, 0x50,  // LDA #$50
    0x18,  // CLC
    0x69, 0x50,  // ADC #$50 (sets overflow)
    0x70, 0x02,  // BVS +2
    0xA9, 0x00,  // LDA #$00
    0xA9, 0x7F,  // LDA #$7F
    0x00,  // BRK
  ])
  let cartridge = CartridgeImage(
    sourceURL: URL(fileURLWithPath: "/tmp/bvs.bin"),
    data: romPayload,
    format: .raw
  )
  var runner = try HeadlessRunner(cartridge: cartridge)

  let result = try runner.run(steps: 6, captureTrace: false)

  #expect(result.cpuState.haltReason == .brk)
  #expect(result.cpuState.registers.accumulator == 0x7F)
}

@Test
func headlessRunnerSupportsRolZeroPage() throws {
  let romPayload = makeTestROMPayload([
    0x38,  // SEC
    0x26, 0x10,  // ROL $10
    0xA5, 0x10,  // LDA $10
    0x00,  // BRK
  ])
  let cartridge = CartridgeImage(
    sourceURL: URL(fileURLWithPath: "/tmp/rol-zp.bin"),
    data: romPayload,
    format: .raw
  )
  var runner = try HeadlessRunner(cartridge: cartridge)
  runner.write(0x80, to: 0x0010)

  let result = try runner.run(steps: 4, captureTrace: false)

  #expect(result.cpuState.haltReason == .brk)
  #expect(runner.bus.read(0x0010) == 0x01)
  #expect(result.cpuState.registers.accumulator == 0x01)
  #expect((result.cpuState.registers.status & 0x01) != 0)
}

@Test
func headlessRunnerSupportsLsrAbsoluteAndEorAbsoluteX() throws {
  let romPayload = makeTestROMPayload([
    0x4E, 0x40, 0x02,  // LSR $0240
    0xA2, 0x02,  // LDX #$02
    0xA9, 0xF0,  // LDA #$F0
    0x5D, 0x40, 0x02,  // EOR $0240,X
    0x00,  // BRK
  ])
  let cartridge = CartridgeImage(
    sourceURL: URL(fileURLWithPath: "/tmp/lsr-eor-absx.bin"),
    data: romPayload,
    format: .raw
  )
  var runner = try HeadlessRunner(cartridge: cartridge)
  runner.write(0x03, to: 0x0240)
  runner.write(0x0F, to: 0x0242)

  let result = try runner.run(steps: 5, captureTrace: false)

  #expect(result.cpuState.haltReason == .brk)
  #expect(runner.bus.read(0x0240) == 0x01)
  #expect(result.cpuState.registers.accumulator == 0xFF)
  #expect((result.cpuState.registers.status & 0x01) != 0)
}

@Test
func headlessRunnerSupportsLsrAbsoluteX() throws {
  let romPayload = makeTestROMPayload([
    0xA2, 0x02,  // LDX #$02
    0x5E, 0x40, 0x02,  // LSR $0240,X
    0xAD, 0x42, 0x02,  // LDA $0242
    0x00,  // BRK
  ])
  let cartridge = CartridgeImage(
    sourceURL: URL(fileURLWithPath: "/tmp/lsr-absx.bin"),
    data: romPayload,
    format: .raw
  )
  var runner = try HeadlessRunner(cartridge: cartridge)
  runner.write(0x05, to: 0x0242)

  let result = try runner.run(steps: 4, captureTrace: false)

  #expect(result.cpuState.haltReason == .brk)
  #expect(runner.bus.read(0x0242) == 0x02)
  #expect(result.cpuState.registers.accumulator == 0x02)
  #expect((result.cpuState.registers.status & 0x01) != 0)
}

@Test
func headlessRunnerSupportsCpyAbsolute() throws {
  let romPayload = makeTestROMPayload([
    0xA0, 0x20,  // LDY #$20
    0xCC, 0x40, 0x02,  // CPY $0240
    0x00,  // BRK
  ])
  let cartridge = CartridgeImage(
    sourceURL: URL(fileURLWithPath: "/tmp/cpy-abs.bin"),
    data: romPayload,
    format: .raw
  )
  var runner = try HeadlessRunner(cartridge: cartridge)
  runner.write(0x10, to: 0x0240)

  let result = try runner.run(steps: 3, captureTrace: false)

  #expect(result.cpuState.haltReason == .brk)
  #expect((result.cpuState.registers.status & 0x01) != 0)
  #expect((result.cpuState.registers.status & 0x02) == 0)
  #expect((result.cpuState.registers.status & 0x80) == 0)
}

@Test
func headlessRunnerSupportsTsx() throws {
  let romPayload = makeTestROMPayload([
    0xBA,  // TSX
    0x00,  // BRK
  ])
  let cartridge = CartridgeImage(
    sourceURL: URL(fileURLWithPath: "/tmp/tsx.bin"),
    data: romPayload,
    format: .raw
  )
  var runner = try HeadlessRunner(cartridge: cartridge)
  let result = try runner.run(steps: 2, captureTrace: false)

  #expect(result.cpuState.haltReason == CPUHaltReason.brk)
  #expect(result.cpuState.registers.x == 0xFD)
}

@Test
func headlessRunnerSupportsLinearFortyEightKilobyteMapping() throws {
  var payload = Array(repeating: UInt8(0xEA), count: 0xC000)
  payload[0xBFFC] = 0x00
  payload[0xBFFD] = 0x40
  let cartridge = CartridgeImage(
    sourceURL: URL(fileURLWithPath: "/tmp/linear-48k.bin"),
    data: Data(payload),
    format: .raw
  )

  let runner = try HeadlessRunner(cartridge: cartridge)

  #expect(runner.cpuState.registers.programCounter == 0x4000)
  #expect(runner.bus.read(0x4000) == 0xEA)
  #expect(runner.bus.read(0xFFFF) == 0xEA)
}

@Test
func superGameMapperBanks8000WindowAndFixesTopBank() throws {
  var payload = Array(repeating: UInt8(0), count: 0x10000)
  for bank in 0..<4 {
    let base = bank * 0x4000
    payload[base] = UInt8(0x10 + bank)
  }
  payload[0xFFFC] = 0x00
  payload[0xFFFD] = 0xC0

  let rom = makeA78ROM(title: "SuperGame Test", payload: Data(payload))
  var bytes = Array(rom)
  bytes[53] = 0x00
  bytes[54] = 0x02
  let fileURL = try writeTemporaryROM(named: "supergame-test.a78", data: Data(bytes))
  let cartridge = try CartridgeLoader.load(from: fileURL)
  var bus = SystemBus(cartridge: cartridge)

  #expect(bus.read(0x8000) == 0x10)
  #expect(bus.read(0xC000) == 0x13)

  bus.write(0x02, to: 0x8000)

  #expect(bus.read(0x8000) == 0x12)
  #expect(bus.read(0xC000) == 0x13)
}

@Test
func superGameMapperSupportsRamWindowAt4000() throws {
  var payload = Array(repeating: UInt8(0xEA), count: 0x8000)
  payload[0x7FFC] = 0x00
  payload[0x7FFD] = 0xC0

  let rom = makeA78ROM(title: "SuperGame RAM", payload: Data(payload))
  var bytes = Array(rom)
  bytes[53] = 0x00
  bytes[54] = 0x06
  let fileURL = try writeTemporaryROM(named: "supergame-ram.a78", data: Data(bytes))
  let cartridge = try CartridgeLoader.load(from: fileURL)
  var bus = SystemBus(cartridge: cartridge)

  bus.write(0x5A, to: 0x4000)
  bus.write(0xA5, to: 0x7FFF)

  #expect(bus.read(0x4000) == 0x5A)
  #expect(bus.read(0x7FFF) == 0xA5)
}

@Test
func superGameMapperSupportsPokeyWindowAt4000() throws {
  var payload = Array(repeating: UInt8(0xEA), count: 0x8000)
  payload[0x7FFC] = 0x00
  payload[0x7FFD] = 0xC0

  let rom = makeA78ROM(title: "SuperGame POKEY", payload: Data(payload))
  var bytes = Array(rom)
  bytes[53] = 0x00
  bytes[54] = 0x03
  let fileURL = try writeTemporaryROM(named: "supergame-pokey.a78", data: Data(bytes))
  let cartridge = try CartridgeLoader.load(from: fileURL)
  var bus = SystemBus(cartridge: cartridge)

  bus.write(0x55, to: 0x400C)

  #expect(bus.read(0x400C) == 0x55)
  #expect(bus.read(0x4008) == 0xFF)
  #expect(bus.read(0x400A) != 0x00)
}

@Test
func oldWorldSuperGameDefaultsToExfixWindowAt4000() throws {
  var payload = Array(repeating: UInt8(0xEA), count: 0x1C000)
  let exfixBankBase = 5 * 0x4000
  payload[exfixBankBase + 0x2ABC] = 0x5A
  let topBankBase = 6 * 0x4000
  payload[topBankBase + 0x3FFC] = 0x00
  payload[topBankBase + 0x3FFD] = 0xC0

  let rom = makeA78ROM(title: "Old World SUPER", payload: Data(payload))
  var bytes = Array(rom)
  bytes[53] = 0x00
  bytes[54] = 0x02
  bytes[64] = 0x00
  bytes[65] = 0x00
  let fileURL = try writeTemporaryROM(named: "oldworld-super-exfix.a78", data: Data(bytes))
  let cartridge = try CartridgeLoader.load(from: fileURL)
  let bus = SystemBus(cartridge: cartridge)

  #expect(bus.read(0x6ABC) == 0x5A)
}

@Test
func singleBankSuperGameHeaderFallsBackToLinearMapping() throws {
  var payload = Array(repeating: UInt8(0xEA), count: 0x4000)
  payload[0x3FFC] = 0x00
  payload[0x3FFD] = 0xC0

  let rom = makeA78ROM(title: "Devcard", payload: Data(payload))
  var bytes = Array(rom)
  bytes[53] = 0x00
  bytes[54] = 0x02
  let fileURL = try writeTemporaryROM(named: "single-bank-supergame.a78", data: Data(bytes))
  let cartridge = try CartridgeLoader.load(from: fileURL)
  let runner = try HeadlessRunner(cartridge: cartridge)

  #expect(runner.cpuState.registers.programCounter == 0xC000)
  switch cartridge.mapper {
  case .linear:
    #expect(Bool(true))
  default:
    Issue.record("expected single-bank SuperGame header to fall back to linear mapping")
  }
}

@Test
func superGameMapperChoosesNonEmptyInitialBankForSwitchableResetVector() throws {
  var payload = Array(repeating: UInt8(0x00), count: 0x10000)
  let resetVector: UInt16 = 0xA030
  payload[0xFFFC] = UInt8(resetVector & 0x00FF)
  payload[0xFFFD] = UInt8(resetVector >> 8)

  // Bank 0 at $A030 is empty/BRK, but a later switchable bank carries code.
  payload[0x6030] = 0xEA
  payload[0x6031] = 0xEA

  let rom = makeA78ROM(title: "SG Init Bank", payload: Data(payload))
  var bytes = Array(rom)
  bytes[53] = 0x00
  bytes[54] = 0x02
  let fileURL = try writeTemporaryROM(named: "supergame-init-bank.a78", data: Data(bytes))
  let cartridge = try CartridgeLoader.load(from: fileURL)
  let runner = try HeadlessRunner(cartridge: cartridge)

  #expect(runner.cpuState.registers.programCounter == resetVector)
  #expect(runner.bus.read(resetVector) == 0xEA)
}

@Test
func mariaRenderSnapshotPreservesSuperGameBankedReads() throws {
  var payload = Array(repeating: UInt8(0x00), count: 0x10000)
  payload[0x0000] = 0x11
  payload[0x4000] = 0x22
  payload[0xC000 - 0x8000 + 0x3FFC] = 0x00
  payload[0xC000 - 0x8000 + 0x3FFD] = 0xC0

  let rom = makeA78ROM(title: "Maria Snapshot Bank", payload: Data(payload))
  var bytes = Array(rom)
  bytes[53] = 0x00
  bytes[54] = 0x02
  let fileURL = try writeTemporaryROM(named: "maria-snapshot-bank.a78", data: Data(bytes))
  let cartridge = try CartridgeLoader.load(from: fileURL)
  var bus = SystemBus(cartridge: cartridge)

  bus.write(0x00, to: 0x8000)
  let firstSnapshot = bus.mariaRenderSnapshot()
  bus.write(0x01, to: 0x8000)
  let secondSnapshot = bus.mariaRenderSnapshot()

  #expect(bus.readMariaRender(0x8000, using: firstSnapshot) == 0x11)
  #expect(bus.readMariaRender(0x8000, using: secondSnapshot) == 0x22)
}

@Test
func mariaRenderSnapshotPreservesSuperGameRamWindow() throws {
  var payload = Array(repeating: UInt8(0xEA), count: 0x8000)
  payload[0x7FFC] = 0x00
  payload[0x7FFD] = 0xC0

  let rom = makeA78ROM(title: "Maria Snapshot RAM", payload: Data(payload))
  var bytes = Array(rom)
  bytes[53] = 0x00
  bytes[54] = 0x06
  let fileURL = try writeTemporaryROM(named: "maria-snapshot-ram.a78", data: Data(bytes))
  let cartridge = try CartridgeLoader.load(from: fileURL)
  var bus = SystemBus(cartridge: cartridge)

  bus.write(0x5A, to: 0x4000)
  let firstSnapshot = bus.mariaRenderSnapshot()
  bus.write(0xA5, to: 0x4000)
  let secondSnapshot = bus.mariaRenderSnapshot()

  #expect(bus.readMariaRender(0x4000, using: firstSnapshot) == 0x5A)
  #expect(bus.readMariaRender(0x4000, using: secondSnapshot) == 0xA5)
}

@Test
func headlessRunnerSupportsLaxAbsoluteY() throws {
  var romPayload = Array(repeating: UInt8(0xEA), count: 0xC000)
  romPayload[0x0000] = 0xA0
  romPayload[0x0001] = 0x01
  romPayload[0x0002] = 0xBF
  romPayload[0x0003] = 0x10
  romPayload[0x0004] = 0xC0
  romPayload[0x0005] = 0x00
  romPayload[0x8011] = 0x5A
  romPayload[0xBFFC] = 0x00
  romPayload[0xBFFD] = 0x40
  let cartridge = CartridgeImage(
    sourceURL: URL(fileURLWithPath: "/tmp/lax-abs-y.bin"),
    data: Data(romPayload),
    format: .raw
  )
  var runner = try HeadlessRunner(cartridge: cartridge)

  let result = try runner.run(steps: 3, captureTrace: false)

  #expect(result.cpuState.haltReason == .brk)
  #expect(result.cpuState.registers.accumulator == 0x5A)
  #expect(result.cpuState.registers.x == 0x5A)
}

@Test
func headlessRunnerSupportsAncImmediate() throws {
  var romPayload = Array(repeating: UInt8(0xEA), count: 0xC000)
  romPayload[0x0000] = 0xA9  // LDA #$C3
  romPayload[0x0001] = 0xC3
  romPayload[0x0002] = 0x0B  // ANC #$7F
  romPayload[0x0003] = 0x7F
  romPayload[0x0004] = 0x00  // BRK
  romPayload[0xBFFC] = 0x00
  romPayload[0xBFFD] = 0x40

  let cartridge = CartridgeImage(
    sourceURL: URL(fileURLWithPath: "/tmp/anc-immediate.bin"),
    data: Data(romPayload),
    format: .raw
  )
  var runner = try HeadlessRunner(cartridge: cartridge)

  let result = try runner.run(steps: 3, captureTrace: false)

  #expect(result.cpuState.haltReason == .brk)
  #expect(result.cpuState.registers.accumulator == 0x43)
  #expect((result.cpuState.registers.status & CPUStatus.carry.rawValue) == 0)
}

@Test
func headlessRunnerExposesRtsControlTransferProvenance() throws {
  let cartridge = CartridgeImage(
    sourceURL: URL(fileURLWithPath: "/tmp/rts-provenance.bin"),
    data: makeTestROMPayload([
      0xA2, 0xFD,  // LDX #$FD
      0x9A,  // TXS
      0x60,  // RTS
      0x00,  // BRK
    ]),
    format: .raw
  )
  var runner = try HeadlessRunner(cartridge: cartridge)
  runner.write(0x34, to: 0x01FE)
  runner.write(0x12, to: 0x01FF)

  _ = try runner.step()
  _ = try runner.step()

  let provenance = runner.decodedControlTransferProvenance()

  #expect(provenance?.kind == "RTS")
  #expect(provenance?.targetAddress == 0x1235)
  #expect(provenance?.sourceAddress == 0x1234)
  #expect(runner.stackSnapshot(limit: 2) == [0x34, 0x12])
}

@Test
func headlessRunnerExposesRtiControlTransferProvenance() throws {
  let cartridge = CartridgeImage(
    sourceURL: URL(fileURLWithPath: "/tmp/rti-provenance.bin"),
    data: makeTestROMPayload([
      0xA2, 0xFC,  // LDX #$FC
      0x9A,  // TXS
      0x40,  // RTI
      0x00,  // BRK
    ]),
    format: .raw
  )
  var runner = try HeadlessRunner(cartridge: cartridge)
  runner.write(0x24, to: 0x01FD)
  runner.write(0x78, to: 0x01FE)
  runner.write(0x56, to: 0x01FF)

  _ = try runner.step()
  _ = try runner.step()

  let provenance = runner.decodedControlTransferProvenance()

  #expect(provenance?.kind == "RTI")
  #expect(provenance?.targetAddress == 0x5678)
  #expect(provenance?.detail.contains("status=24") == true)
  #expect(runner.stackSnapshot(limit: 3) == [0x24, 0x78, 0x56])
}

@Test
func headlessRunnerExposesIndirectJumpControlTransferProvenance() throws {
  let cartridge = CartridgeImage(
    sourceURL: URL(fileURLWithPath: "/tmp/jmp-indirect-provenance.bin"),
    data: makeTestROMPayload(
      [
        0x6C, 0x10, 0x90,  // JMP ($9010)
        0x00,
      ],
      extraWrites: [
        (0x1010, [0xCD, 0xAB])
      ]
    ),
    format: .raw
  )
  let runner = try HeadlessRunner(cartridge: cartridge)

  let provenance = runner.decodedControlTransferProvenance()

  #expect(provenance?.kind == "JMPIND")
  #expect(provenance?.sourceAddress == 0x9010)
  #expect(provenance?.targetAddress == 0xABCD)
}

private func makeSyntheticMariaRuntime() throws -> VisibleRuntime {
  let cartridge = CartridgeImage(
    sourceURL: URL(fileURLWithPath: "/tmp/maria-test.bin"),
    data: makeLoopingROM(),
    format: .raw
  )
  let runtime = try VisibleRuntime(cartridge: cartridge)
  runtime.writeMemory(0x40, to: 0x003C)
  runtime.writeMemory(0x01, to: 0x002C)
  runtime.writeMemory(0x00, to: 0x0030)
  runtime.writeMemory(0x00, to: 0x0020)
  return runtime
}

private func seedMariaPalettes(into runtime: VisibleRuntime, palette0: [UInt8]) {
  runtime.writeMemory(palette0[0], to: 0x0021)
  runtime.writeMemory(palette0[1], to: 0x0022)
  runtime.writeMemory(palette0[2], to: 0x0023)
}

private func seedMariaPalettes(into runtime: VisibleRuntime, palette2: [UInt8]) {
  runtime.writeMemory(palette2[0], to: 0x0029)
  runtime.writeMemory(palette2[1], to: 0x002A)
  runtime.writeMemory(palette2[2], to: 0x002B)
}

private func seedMariaDLL(
  into runtime: VisibleRuntime,
  dllBase: UInt16,
  displayListBase: UInt16,
  offset: UInt8,
  zoneHeight: Int,
  holey16: Bool = false,
  holey8: Bool = false,
  dli: Bool = false
) {
  var flags = (UInt8(zoneHeight - 1) & 0x0F) | (offset & 0x0F)
  if holey8 { flags |= 0x20 }
  if holey16 { flags |= 0x40 }
  if dli { flags |= 0x80 }
  runtime.writeMemory(flags, to: dllBase)
  runtime.writeMemory(UInt8(displayListBase >> 8), to: dllBase &+ 1)
  runtime.writeMemory(UInt8(displayListBase & 0x00FF), to: dllBase &+ 2)
  runtime.writeMemory(0x00, to: dllBase &+ 3)
  runtime.writeMemory(0x00, to: dllBase &+ 4)
  runtime.writeMemory(0x00, to: dllBase &+ 5)
}

private func seedMariaDirectObject(
  into runtime: VisibleRuntime,
  displayListBase: UInt16,
  dataAddress: UInt16,
  horizontalPosition: UInt8,
  paletteIndex: UInt8,
  widthBytes: Int
) {
  runtime.writeMemory(UInt8(dataAddress & 0x00FF), to: displayListBase)
  runtime.writeMemory(mariaPackedWidth(widthBytes) | (paletteIndex << 5), to: displayListBase &+ 1)
  runtime.writeMemory(UInt8(dataAddress >> 8), to: displayListBase &+ 2)
  runtime.writeMemory(horizontalPosition, to: displayListBase &+ 3)
  runtime.writeMemory(0x00, to: displayListBase &+ 4)
  runtime.writeMemory(0x00, to: displayListBase &+ 5)
}

private func seedMariaExtendedObject(
  into runtime: VisibleRuntime,
  displayListBase: UInt16,
  dataAddress: UInt16,
  horizontalPosition: UInt8,
  paletteIndex: UInt8,
  widthBytes: Int,
  indirect: Bool,
  writeMode: Bool
) {
  runtime.writeMemory(UInt8(dataAddress & 0x00FF), to: displayListBase)
  var header: UInt8 = 0x40
  if indirect { header |= 0x20 }
  if writeMode { header |= 0x80 }
  runtime.writeMemory(header, to: displayListBase &+ 1)
  runtime.writeMemory(UInt8(dataAddress >> 8), to: displayListBase &+ 2)
  runtime.writeMemory(mariaPackedWidth(widthBytes) | (paletteIndex << 5), to: displayListBase &+ 3)
  runtime.writeMemory(horizontalPosition, to: displayListBase &+ 4)
  runtime.writeMemory(0x00, to: displayListBase &+ 5)
  runtime.writeMemory(0x00, to: displayListBase &+ 6)
}

private func mariaPackedWidth(_ widthBytes: Int) -> UInt8 {
  UInt8((32 - widthBytes) & 0x1F)
}

private func rgba(atX x: Int, y: Int, in frame: VideoFrame) -> [UInt8] {
  let index = (y * frame.width + x) * 4
  return Array(frame.pixels[index..<(index + 4)])
}

private func makeBringUpROM() -> Data {
  makeTestROMPayload([
    0xA9, 0x42,
    0x8D, 0x00, 0x00,
    0x00,
  ])
}

private func makeLoopingROM() -> Data {
  makeTestROMPayload([
    0xE8,
    0x4C, 0x00, 0x80,
  ])
}

private func makeTestROMPayload(
  _ payload: [UInt8],
  resetVector: UInt16 = 0x8000,
  nmiVector: UInt16? = nil,
  irqVector: UInt16? = nil,
  extraWrites: [(Int, [UInt8])] = []
) -> Data {
  let size = 0x8000
  var bytes = Array(repeating: UInt8(0xEA), count: size)
  for (index, byte) in payload.enumerated() where index < size - 4 {
    bytes[index] = byte
  }
  for (offset, chunk) in extraWrites {
    guard offset >= 0, offset < size else {
      continue
    }
    for (index, byte) in chunk.enumerated() where offset + index < size {
      bytes[offset + index] = byte
    }
  }
  bytes[0x7FFC] = UInt8(resetVector & 0x00FF)
  bytes[0x7FFD] = UInt8((resetVector >> 8) & 0x00FF)
  if let nmiVector {
    bytes[0x7FFA] = UInt8(nmiVector & 0x00FF)
    bytes[0x7FFB] = UInt8((nmiVector >> 8) & 0x00FF)
  }
  if let irqVector {
    bytes[0x7FFE] = UInt8(irqVector & 0x00FF)
    bytes[0x7FFF] = UInt8((irqVector >> 8) & 0x00FF)
  }
  return Data(bytes)
}

private func makeA78ROM(title: String, payload: Data) -> Data {
  var header = Array(repeating: UInt8(0), count: A78Header.byteCount)
  header[0] = 0x01

  let magic = Array("ATARI7800".utf8)
  for (index, byte) in magic.enumerated() {
    header[1 + index] = byte
  }

  let titleBytes = Array(title.utf8.prefix(32))
  for (index, byte) in titleBytes.enumerated() {
    header[17 + index] = byte
  }

  let payloadSize = payload.count
  header[49] = UInt8((payloadSize >> 24) & 0xFF)
  header[50] = UInt8((payloadSize >> 16) & 0xFF)
  header[51] = UInt8((payloadSize >> 8) & 0xFF)
  header[52] = UInt8(payloadSize & 0xFF)

  return Data(header) + payload
}

private func writeTemporaryROM(named name: String, data: Data) throws -> URL {
  let directory = FileManager.default.temporaryDirectory
    .appendingPathComponent(UUID().uuidString, isDirectory: true)
  try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

  let fileURL = directory.appendingPathComponent(name)
  try data.write(to: fileURL)
  return fileURL
}

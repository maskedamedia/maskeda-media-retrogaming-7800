import Foundation

public struct EmulatorConfiguration: Sendable {
  public let systemName: String
  public let targetDescription: String

  public static let `default` = EmulatorConfiguration(
    systemName: "Atari 7800",
    targetDescription: "Native Swift/Metal macOS emulator core"
  )

  public init(systemName: String, targetDescription: String) {
    self.systemName = systemName
    self.targetDescription = targetDescription
  }
}

public struct CartridgeImage: Sendable {
  public let sourceURL: URL
  public let data: Data
  public let romStartAddress: UInt16
  public let format: CartridgeFormat

  public init(
    sourceURL: URL,
    data: Data,
    romStartAddress: UInt16 = Atari7800MemoryMap.cartridgeStart,
    format: CartridgeFormat = .raw
  ) {
    self.sourceURL = sourceURL
    self.data = data
    self.romStartAddress = romStartAddress
    self.format = format
  }

  public var title: String {
    sourceURL.deletingPathExtension().lastPathComponent
  }

  public var resetVector: UInt16 {
    guard data.count >= 4 else {
      return romStartAddress
    }
    let resetVectorOffset = data.count - 4
    return UInt16(data[resetVectorOffset]) | (UInt16(data[resetVectorOffset + 1]) << 8)
  }

  var mapper: CartridgeMapper {
    switch format {
    case .raw:
      return .linear
    case .a78(let header):
      if header.isF18HornetStyle, data.count == 0x10000 {
        return .f18Hornet
      }
      // Some utility/dev carts advertise SuperGame in the A78 header even
      // though they only carry a single 16K bank. Treat those as fixed linear
      // carts so they can boot instead of tripping the larger-bank guard.
      if header.mapperKind == .superGame, data.count < 0x8000 {
        return .linear
      }
      switch header.mapperKind {
      case .linear:
        return .linear
      case .superGame:
        return .superGame(
          optionAt4000: header.superGameOptionAt4000,
          pokeyAt4000: header.hasPokeyAt4000,
          ramAt4000: header.hasRamAt4000
        )
      case .unsupported:
        return .unsupported(description: header.mapperDescription)
      }
    }
  }
}

public enum CartridgeLoader {
  public static func load(from url: URL) throws -> CartridgeImage {
    let data = try Data(contentsOf: url)
    guard !data.isEmpty else {
      throw EmulatorError.emptyROM(url.path)
    }

    if let header = A78Header(data: data) {
      return CartridgeImage(
        sourceURL: url,
        data: Data(data.dropFirst(A78Header.byteCount)),
        format: .a78(header: header)
      )
    }

    return CartridgeImage(sourceURL: url, data: data, format: .raw)
  }
}

public enum CartridgeFormat: Sendable {
  case raw
  case a78(header: A78Header)
}

public struct A78Header: Sendable {
  public static let byteCount = 128

  public let title: String
  public let declaredROMSize: Int
  public let cartType: UInt16
  public let mapperV4: UInt8
  public let mapperOptionsV4: UInt8

  public init?(data: Data) {
    guard data.count >= Self.byteCount else {
      return nil
    }

    let magicRange = 1..<10
    guard let magic = String(data: data.subdata(in: magicRange), encoding: .ascii),
      magic == "ATARI7800"
    else {
      return nil
    }

    let titleBytes = data.subdata(in: 17..<49)
    let parsedTitle = String(decoding: titleBytes, as: UTF8.self)
      .trimmingCharacters(in: CharacterSet(charactersIn: "\0 "))
    let sizeRange = 49..<53
    let sizeBytes = data.subdata(in: sizeRange)
    let declaredROMSize = sizeBytes.reduce(0) { partial, byte in
      (partial << 8) | Int(byte)
    }
    let cartType = (UInt16(data[53]) << 8) | UInt16(data[54])
    let mapperV4 = data[64]
    let mapperOptionsV4 = data[65]

    self.title = parsedTitle
    self.declaredROMSize = declaredROMSize
    self.cartType = cartType
    self.mapperV4 = mapperV4
    self.mapperOptionsV4 = mapperOptionsV4
  }

  var hasPokeyAt4000: Bool {
    (cartType & 0x0001) != 0
  }

  var hasRamAt4000: Bool {
    (cartType & 0x0004) != 0
  }

  var isSuperGameV3: Bool {
    (cartType & 0x0002) != 0
  }

  var hasRomAt4000: Bool {
    (cartType & 0x0008) != 0
  }

  var hasBank6At4000: Bool {
    (cartType & 0x0010) != 0
  }

  var usesAbsoluteBanking: Bool {
    (cartType & 0x0200) != 0 || mapperV4 == 3
  }

  var usesActivisionBanking: Bool {
    (cartType & 0x0100) != 0 || mapperV4 == 2
  }

  var isF18HornetStyle: Bool {
    cartType == 0x0300 || title.localizedCaseInsensitiveContains("F-18 Hornet")
  }

  var superGameOptionAt4000: SuperGameOptionAt4000 {
    if mapperV4 == 1 {
      switch mapperOptionsV4 & 0x07 {
      case 4:
        return .rom
      case 5:
        return .bank6
      default:
        return .none
      }
    }

    if hasRomAt4000 {
      return .rom
    }
    if hasBank6At4000 {
      return .bank6
    }
    // Old-world SUPER headers frequently omitted EXFIX even when the cart
    // needs the last-bank-1 window mapped at $4000-$7FFF. Commercial carts
    // such as Xenophobe rely on this quirk.
    if mapperV4 == 0 && isSuperGameV3 && !hasPokeyAt4000 && !hasRamAt4000 {
      return .bank6
    }
    return .none
  }

  var mapperKind: HeaderMapperKind {
    if mapperV4 == 1 || isSuperGameV3 {
      return .superGame
    }
    if usesAbsoluteBanking || usesActivisionBanking {
      return .unsupported
    }
    return .linear
  }

  var mapperDescription: String {
    if usesAbsoluteBanking {
      return "Absolute banking"
    }
    if usesActivisionBanking {
      return "Activision banking"
    }
    return "Unknown mapper"
  }
}

enum HeaderMapperKind: Sendable {
  case linear
  case superGame
  case unsupported
}

enum SuperGameOptionAt4000: Sendable {
  case none
  case bank6
  case rom
}

enum CartridgeMapper: Sendable {
  case linear
  case superGame(optionAt4000: SuperGameOptionAt4000, pokeyAt4000: Bool, ramAt4000: Bool)
  case f18Hornet
  case unsupported(description: String)
}

struct MariaRenderBusSnapshot: Sendable {
  let ram: [UInt8]
  let cartridgeRAMAt4000: [UInt8]
  let selectedBank: Int
  let selectedF18Bank: Int
}

public enum EmulatorError: Error, CustomStringConvertible, Sendable {
  case emptyROM(String)
  case unsupportedROMSize(Int)
  case missingROMArgument
  case invalidStepCount(String)
  case unknownInstruction(UInt8, UInt16)
  case unsupportedMapper(String)

  public var description: String {
    switch self {
    case .emptyROM(let path):
      return "ROM is empty: \(path)"
    case .unsupportedROMSize(let size):
      return "ROM size is not supported by the Milestone 1 cartridge mapper: \(size) bytes"
    case .missingROMArgument:
      return "Missing ROM path. Use --rom /path/to/game.a78"
    case .invalidStepCount(let value):
      return "Invalid step count: \(value)"
    case .unknownInstruction(let opcode, let address):
      return String(format: "Unknown opcode %02X at %04X", opcode, address)
    case .unsupportedMapper(let description):
      return "ROM uses an unsupported cartridge mapper: \(description)"
    }
  }
}

public enum Atari7800MemoryMap {
  public static let ramSize = 0x4000
  public static let cartridgeStart: UInt16 = 0x8000
  public static let resetVector: UInt16 = 0xFFFC
  public static let statusShadowAddress: UInt16 = 0x0028
  public static let inputShadowBase: UInt16 = 0x03F0
  public static let deviceRegisterBase: UInt16 = 0x0280
  public static let deviceRegisterEnd: UInt16 = 0x0287
  public static let intim: UInt16 = 0x0284
  public static let instat: UInt16 = 0x0285
  public static let tim1t: UInt16 = 0x0294
  public static let tim8t: UInt16 = 0x0295
  public static let tim64t: UInt16 = 0x0296
  public static let t1024t: UInt16 = 0x0297
  public static let inpt0: UInt16 = 0x0008
  public static let inpt1: UInt16 = 0x0009
  public static let inpt2: UInt16 = 0x000A
  public static let inpt3: UInt16 = 0x000B
  public static let inpt4: UInt16 = 0x000C
  public static let inpt5: UInt16 = 0x000D
}

public struct CPURegisters: Sendable {
  public var accumulator: UInt8
  public var x: UInt8
  public var y: UInt8
  public var stackPointer: UInt8
  public var status: UInt8
  public var programCounter: UInt16
  public var cycleCount: UInt64

  public init(
    accumulator: UInt8 = 0,
    x: UInt8 = 0,
    y: UInt8 = 0,
    stackPointer: UInt8 = 0xFD,
    status: UInt8 = 0x24,
    programCounter: UInt16 = Atari7800MemoryMap.cartridgeStart,
    cycleCount: UInt64 = 0
  ) {
    self.accumulator = accumulator
    self.x = x
    self.y = y
    self.stackPointer = stackPointer
    self.status = status
    self.programCounter = programCounter
    self.cycleCount = cycleCount
  }
}

public enum CPUHaltReason: Sendable, Equatable {
  case brk
  case unknownOpcode(UInt8)
}

public struct CPUState: Sendable {
  public var registers: CPURegisters
  public var haltReason: CPUHaltReason?

  public init(registers: CPURegisters, haltReason: CPUHaltReason? = nil) {
    self.registers = registers
    self.haltReason = haltReason
  }

  public var isHalted: Bool {
    haltReason != nil
  }
}

public struct StepTrace: Sendable {
  public let stepNumber: Int
  public let opcodeAddress: UInt16
  public let opcode: UInt8
  public let registers: CPURegisters
  public let haltReason: CPUHaltReason?
}

public struct HeadlessRunResult: Sendable {
  public let cartridge: CartridgeImage
  public let stepsExecuted: Int
  public let cpuState: CPUState
  public let traces: [StepTrace]

  public init(
    cartridge: CartridgeImage, stepsExecuted: Int, cpuState: CPUState, traces: [StepTrace]
  ) {
    self.cartridge = cartridge
    self.stepsExecuted = stepsExecuted
    self.cpuState = cpuState
    self.traces = traces
  }
}

public struct RuntimeInputState: Sendable, Equatable {
  public var up: Bool
  public var down: Bool
  public var left: Bool
  public var right: Bool
  public var button1: Bool
  public var button2: Bool
  public var start1: Bool
  public var start2: Bool
  public var pause: Bool

  public init(
    up: Bool = false,
    down: Bool = false,
    left: Bool = false,
    right: Bool = false,
    button1: Bool = false,
    button2: Bool = false,
    start1: Bool = false,
    start2: Bool = false,
    pause: Bool = false
  ) {
    self.up = up
    self.down = down
    self.left = left
    self.right = right
    self.button1 = button1
    self.button2 = button2
    self.start1 = start1
    self.start2 = start2
    self.pause = pause
  }
}

public struct VideoFrame: Sendable {
  public let width: Int
  public let height: Int
  public let pixels: [UInt8]
  public let frameNumber: UInt64

  public init(width: Int, height: Int, pixels: [UInt8], frameNumber: UInt64) {
    self.width = width
    self.height = height
    self.pixels = pixels
    self.frameNumber = frameNumber
  }
}

public struct RuntimeAudioState: Sendable, Equatable {
  public let tone: UInt8
  public let modulation: UInt8
  public let level: UInt8

  public init(tone: UInt8, modulation: UInt8, level: UInt8) {
    self.tone = tone
    self.modulation = modulation
    self.level = level
  }
}

public struct RuntimeInspection: Sendable {
  public let frameSourceBase: UInt16
  public let frameSourceRows: Int
  public let frameSourceBytesPerRow: Int
  public let renderedFrameChecksum: UInt64
  public let renderedFrameChangedSamples: Int
  public let renderedChangedLineCount: Int
  public let renderedChangedLines: [Int]
  public let renderedObjectLineCount: Int
  public let renderedObjectCount: Int
  public let renderedDataByteCount: Int
  public let renderedObjectLines: [Int]
  public let renderedCommittedLineCount: Int
  public let renderedCommittedLines: [Int]
  public let renderedSourceChecksum: UInt64
  public let programCounter: UInt16
  public let cycleCount: UInt64
  public let yRegister: UInt8
  public let audioState: RuntimeAudioState
  public let trackedZeroPage: [UInt16: UInt8]
  public let frameSample: [UInt8]
  public let framePointers: [UInt16]
  public let pointerSample: [UInt8]
  public let mariaSummary: String
  public let mariaBytes: String
  public let mariaDetails: String
  public let mariaDLLSummary: String
  public let recentProgramCounters: [UInt16]
  public let watchedWrites: [WatchedWriteEvent]
  public let galagaTraceEvents: [GalagaTraceEvent]
  public let syntheticNMIEvents: [SyntheticNMIEvent]
  public let genericControlFlowEvents: [GenericControlFlowEvent]

  public init(
    frameSourceBase: UInt16,
    frameSourceRows: Int,
    frameSourceBytesPerRow: Int,
    renderedFrameChecksum: UInt64,
    renderedFrameChangedSamples: Int,
    renderedChangedLineCount: Int,
    renderedChangedLines: [Int],
    renderedObjectLineCount: Int,
    renderedObjectCount: Int,
    renderedDataByteCount: Int,
    renderedObjectLines: [Int],
    renderedCommittedLineCount: Int,
    renderedCommittedLines: [Int],
    renderedSourceChecksum: UInt64,
    programCounter: UInt16,
    cycleCount: UInt64,
    yRegister: UInt8,
    audioState: RuntimeAudioState,
    trackedZeroPage: [UInt16: UInt8],
    frameSample: [UInt8],
    framePointers: [UInt16],
    pointerSample: [UInt8],
    mariaSummary: String,
    mariaBytes: String,
    mariaDetails: String,
    mariaDLLSummary: String,
    recentProgramCounters: [UInt16],
    watchedWrites: [WatchedWriteEvent],
    galagaTraceEvents: [GalagaTraceEvent],
    syntheticNMIEvents: [SyntheticNMIEvent],
    genericControlFlowEvents: [GenericControlFlowEvent]
  ) {
    self.frameSourceBase = frameSourceBase
    self.frameSourceRows = frameSourceRows
    self.frameSourceBytesPerRow = frameSourceBytesPerRow
    self.renderedFrameChecksum = renderedFrameChecksum
    self.renderedFrameChangedSamples = renderedFrameChangedSamples
    self.renderedChangedLineCount = renderedChangedLineCount
    self.renderedChangedLines = renderedChangedLines
    self.renderedObjectLineCount = renderedObjectLineCount
    self.renderedObjectCount = renderedObjectCount
    self.renderedDataByteCount = renderedDataByteCount
    self.renderedObjectLines = renderedObjectLines
    self.renderedCommittedLineCount = renderedCommittedLineCount
    self.renderedCommittedLines = renderedCommittedLines
    self.renderedSourceChecksum = renderedSourceChecksum
    self.programCounter = programCounter
    self.cycleCount = cycleCount
    self.yRegister = yRegister
    self.audioState = audioState
    self.trackedZeroPage = trackedZeroPage
    self.frameSample = frameSample
    self.framePointers = framePointers
    self.pointerSample = pointerSample
    self.mariaSummary = mariaSummary
    self.mariaBytes = mariaBytes
    self.mariaDetails = mariaDetails
    self.mariaDLLSummary = mariaDLLSummary
    self.recentProgramCounters = recentProgramCounters
    self.watchedWrites = watchedWrites
    self.galagaTraceEvents = galagaTraceEvents
    self.syntheticNMIEvents = syntheticNMIEvents
    self.genericControlFlowEvents = genericControlFlowEvents
  }
}

public struct WatchedWriteEvent: Sendable {
  public let frameNumber: UInt64
  public let programCounter: UInt16
  public let address: UInt16
  public let oldValue: UInt8
  public let newValue: UInt8
}

public struct GalagaTraceEvent: Sendable {
  public let frameNumber: UInt64
  public let scanline: Int
  public let programCounter: UInt16
  public let opcode: UInt8
  public let operand1: UInt8
  public let operand2: UInt8
  public let accumulator: UInt8
  public let xRegister: UInt8
  public let yRegister: UInt8
  public let status: UInt8
  public let cycleCount: UInt64
  public let activeDLLZoneIndex: Int?
  public let activeDLLEntryAddress: UInt16?
  public let activeDisplayListAddress: UInt16?
  public let activeDLLZoneHeight: Int?
  public let activeDLLZoneLine: Int?
  public let activeDLLZoneGeneratesDLI: Bool?
  public let activeDLLObjectSummary: String
  public let trackedZeroPage: [UInt16: UInt8]
  public let detail: String
}

public struct SyntheticNMIEvent: Sendable {
  public let cycleCount: UInt64
  public let programCounter: UInt16
  public let kind: String
  public let vectorAddress: UInt16
  public let targetAddress: UInt16
  public let targetBytes: [UInt8]
  public let scanline: Int?
  public let activeDLLZoneIndex: Int?
  public let activeDLLZoneHeight: Int?
  public let activeDLLZoneLine: Int?
  public let activeDLLZoneGeneratesDLI: Bool?
  public let previousDLLZoneIndex: Int?
  public let previousDLLZoneGeneratesDLI: Bool?
  public let activeDLLZoneEntryAddress: UInt16?
  public let activeDLLZoneEntryBytes: [UInt8]
  public let previousDLLZoneEntryAddress: UInt16?
  public let previousDLLZoneEntryBytes: [UInt8]
  public let atZoneStart: Bool?
  public let expectedDLIBoundary: Bool?
}

public struct GenericControlFlowEvent: Sendable {
  public let frameNumber: UInt64
  public let scanline: Int?
  public let programCounter: UInt16
  public let opcode: UInt8
  public let operand1: UInt8
  public let operand2: UInt8
  public let accumulator: UInt8
  public let xRegister: UInt8
  public let yRegister: UInt8
  public let status: UInt8
  public let stackPointer: UInt8
  public let cycleCount: UInt64
  public let kind: String
  public let stackBytes: [UInt8]
  public let resetVector: UInt16
  public let nmiVector: UInt16
  public let irqVector: UInt16
  public let trackedState: String
  public let transferSummary: String
  public let syntheticNMIContext: String
}

public struct HeadlessLaunchOptions: Sendable {
  public let romURL: URL
  public let steps: Int
  public let visibleFrames: Int
  public let trace: Bool
  public let inspectRuntime: Bool
  public let dumpFrameURL: URL?
  public let dumpMariaURL: URL?

  public init(
    romURL: URL,
    steps: Int = 32,
    visibleFrames: Int = 0,
    trace: Bool = false,
    inspectRuntime: Bool = false,
    dumpFrameURL: URL? = nil,
    dumpMariaURL: URL? = nil
  ) {
    self.romURL = romURL
    self.steps = steps
    self.visibleFrames = visibleFrames
    self.trace = trace
    self.inspectRuntime = inspectRuntime
    self.dumpFrameURL = dumpFrameURL
    self.dumpMariaURL = dumpMariaURL
  }
}

public struct AppLaunchOptions: Sendable {
  public let romURL: URL?

  public init(romURL: URL?) {
    self.romURL = romURL
  }
}

public struct EmulatorSession: Sendable {
  public let configuration: EmulatorConfiguration

  public init(configuration: EmulatorConfiguration) {
    self.configuration = configuration
  }

  public func makeHeadlessRunner(cartridge: CartridgeImage) throws -> HeadlessRunner {
    try HeadlessRunner(cartridge: cartridge)
  }

  public func runHeadless(cartridge: CartridgeImage, steps: Int, trace: Bool = false) throws
    -> HeadlessRunResult
  {
    var runner = try makeHeadlessRunner(cartridge: cartridge)
    return try runner.run(steps: steps, captureTrace: trace)
  }

  public func makeVisibleRuntime(cartridge: CartridgeImage) throws -> VisibleRuntime {
    try VisibleRuntime(cartridge: cartridge)
  }
}

public struct HeadlessRunner: Sendable {
  public private(set) var cartridge: CartridgeImage
  public private(set) var bus: SystemBus
  public private(set) var cpuState: CPUState
  public var automaticSyntheticStatusShadowEnabled: Bool
  public var syntheticStatusShadowHoldCycles: UInt64
  public var coarseSyntheticNMIEnabled: Bool
  public var dllDrivenSyntheticNMIEnabled: Bool
  public var recentSyntheticNMIEvents: [SyntheticNMIEvent] { syntheticNMIEvents }
  private var pendingSyntheticNMI: Bool
  private var lastSyntheticNMITick: UInt64
  private var syntheticStatusShadowHighUntilCycle: UInt64
  private var syntheticNMIEvents: [SyntheticNMIEvent]
  private var syntheticNMIScanline: Int?
  private var syntheticNMIActiveDLLZoneIndex: Int?
  private var syntheticNMIActiveDLLZoneHeight: Int?
  private var syntheticNMIActiveDLLZoneLine: Int?
  private var syntheticNMIActiveDLLZoneGeneratesDLI: Bool?
  private var syntheticNMIPreviousDLLZoneIndex: Int?
  private var syntheticNMIPreviousDLLZoneGeneratesDLI: Bool?
  private var syntheticNMIAtZoneStart: Bool?
  private var syntheticNMIExpectedDLIBoundary: Bool?
  private var syntheticNMIDLIBoundaryArmed: Bool
  private static let syntheticNMIEventLimit = 32

  struct ControlTransferProvenance: Sendable, Equatable {
    let kind: String
    let targetAddress: UInt16?
    let sourceAddress: UInt16?
    let detail: String
  }

  public init(cartridge: CartridgeImage) throws {
    switch cartridge.mapper {
    case .linear:
      guard cartridge.data.count <= 0xC000 else {
        throw EmulatorError.unsupportedROMSize(cartridge.data.count)
      }
    case .superGame:
      guard cartridge.data.count >= 0x8000, cartridge.data.count % 0x4000 == 0 else {
        throw EmulatorError.unsupportedROMSize(cartridge.data.count)
      }
    case .f18Hornet:
      guard cartridge.data.count == 0x10000 else {
        throw EmulatorError.unsupportedROMSize(cartridge.data.count)
      }
    case .unsupported(let description):
      throw EmulatorError.unsupportedMapper(description)
    }

    self.cartridge = cartridge
    self.bus = SystemBus(cartridge: cartridge)
    self.cpuState = CPUState(registers: CPURegisters(programCounter: cartridge.resetVector))
    self.automaticSyntheticStatusShadowEnabled = true
    self.syntheticStatusShadowHoldCycles = 0
    self.coarseSyntheticNMIEnabled = true
    self.dllDrivenSyntheticNMIEnabled = false
    self.pendingSyntheticNMI = false
    self.lastSyntheticNMITick = 0
    self.syntheticStatusShadowHighUntilCycle = 0
    self.syntheticNMIEvents = []
    self.syntheticNMIScanline = nil
    self.syntheticNMIActiveDLLZoneIndex = nil
    self.syntheticNMIActiveDLLZoneHeight = nil
    self.syntheticNMIActiveDLLZoneLine = nil
    self.syntheticNMIActiveDLLZoneGeneratesDLI = nil
    self.syntheticNMIPreviousDLLZoneIndex = nil
    self.syntheticNMIPreviousDLLZoneGeneratesDLI = nil
    self.syntheticNMIAtZoneStart = nil
    self.syntheticNMIExpectedDLIBoundary = nil
    self.syntheticNMIDLIBoundaryArmed = false
  }

  public mutating func run(steps: Int, captureTrace: Bool = false) throws -> HeadlessRunResult {
    let requestedSteps = max(steps, 0)
    var traces: [StepTrace] = []
    traces.reserveCapacity(captureTrace ? requestedSteps : 0)

    var executedSteps = 0
    while executedSteps < requestedSteps && !cpuState.isHalted {
      let trace = try step(stepNumber: executedSteps + 1)
      if captureTrace {
        traces.append(trace)
      }
      executedSteps += 1
    }

    return HeadlessRunResult(
      cartridge: cartridge,
      stepsExecuted: executedSteps,
      cpuState: cpuState,
      traces: traces
    )
  }

  public mutating func setSyntheticNMIContext(
    scanline: Int?,
    activeDLLZoneIndex: Int?,
    activeDLLZoneHeight: Int?,
    activeDLLZoneLine: Int?,
    activeDLLZoneGeneratesDLI: Bool?,
    previousDLLZoneIndex: Int?,
    previousDLLZoneGeneratesDLI: Bool?,
    atZoneStart: Bool?,
    expectedDLIBoundary: Bool?
  ) {
    syntheticNMIScanline = scanline
    syntheticNMIActiveDLLZoneIndex = activeDLLZoneIndex
    syntheticNMIActiveDLLZoneHeight = activeDLLZoneHeight
    syntheticNMIActiveDLLZoneLine = activeDLLZoneLine
    syntheticNMIActiveDLLZoneGeneratesDLI = activeDLLZoneGeneratesDLI
    syntheticNMIPreviousDLLZoneIndex = previousDLLZoneIndex
    syntheticNMIPreviousDLLZoneGeneratesDLI = previousDLLZoneGeneratesDLI
    syntheticNMIAtZoneStart = atZoneStart
    syntheticNMIExpectedDLIBoundary = expectedDLIBoundary
  }

  @discardableResult
  public mutating func step(stepNumber: Int = 1) throws -> StepTrace {
    servicePendingInterruptIfNeeded()
    updateSyntheticMachineState()

    let opcodeAddress = cpuState.registers.programCounter
    let opcode = bus.read(opcodeAddress)
    let startingCycleCount = cpuState.registers.cycleCount

    switch opcode {
    case 0x00:
      cpuState.registers.programCounter &+= 1
      cpuState.registers.cycleCount += 7
      cpuState.haltReason = .brk
    case 0x10:
      let offset = signedOffset(bus.read(opcodeAddress &+ 1))
      let shouldBranch = !statusContains(.negative)
      cpuState.registers.programCounter &+= 2
      if shouldBranch {
        cpuState.registers.programCounter = branch(
          from: cpuState.registers.programCounter,
          offset: offset
        )
      }
      cpuState.registers.cycleCount += 2
    case 0x18:
      setStatus(.carry, enabled: false)
      cpuState.registers.programCounter &+= 1
      cpuState.registers.cycleCount += 2
    case 0x19:
      let address = readAbsoluteAddress(at: opcodeAddress &+ 1) &+ UInt16(cpuState.registers.y)
      let value = bus.read(address)
      cpuState.registers.accumulator |= value
      cpuState.registers.programCounter &+= 3
      cpuState.registers.cycleCount += 4
      updateZeroAndNegativeFlags(using: cpuState.registers.accumulator)
    case 0x08:
      push(cpuState.registers.status | 0x30)
      cpuState.registers.programCounter &+= 1
      cpuState.registers.cycleCount += 3
    case 0x01:
      let base = UInt16(bus.read(opcodeAddress &+ 1) &+ cpuState.registers.x)
      let address = readZeroPagePointer(base: base)
      let value = bus.read(address)
      cpuState.registers.accumulator |= value
      cpuState.registers.programCounter &+= 2
      cpuState.registers.cycleCount += 6
      updateZeroAndNegativeFlags(using: cpuState.registers.accumulator)
    case 0x05:
      let value = bus.read(UInt16(bus.read(opcodeAddress &+ 1)))
      cpuState.registers.accumulator |= value
      cpuState.registers.programCounter &+= 2
      cpuState.registers.cycleCount += 3
      updateZeroAndNegativeFlags(using: cpuState.registers.accumulator)
    case 0x06:
      let zeroPage = UInt16(bus.read(opcodeAddress &+ 1))
      let value = bus.read(zeroPage)
      setStatus(.carry, enabled: (value & 0x80) != 0)
      let result = value &<< 1
      bus.write(result, to: zeroPage)
      updateZeroAndNegativeFlags(using: result)
      cpuState.registers.programCounter &+= 2
      cpuState.registers.cycleCount += 5
    case 0x09:
      let value = bus.read(opcodeAddress &+ 1)
      cpuState.registers.accumulator |= value
      cpuState.registers.programCounter &+= 2
      cpuState.registers.cycleCount += 2
      updateZeroAndNegativeFlags(using: cpuState.registers.accumulator)
    case 0x0B, 0x2B:
      let value = bus.read(opcodeAddress &+ 1)
      cpuState.registers.accumulator &= value
      setStatus(.carry, enabled: (cpuState.registers.accumulator & 0x80) != 0)
      cpuState.registers.programCounter &+= 2
      cpuState.registers.cycleCount += 2
      updateZeroAndNegativeFlags(using: cpuState.registers.accumulator)
    case 0x11:
      let base = UInt16(bus.read(opcodeAddress &+ 1))
      let address = readZeroPagePointer(base: base) &+ UInt16(cpuState.registers.y)
      let value = bus.read(address)
      cpuState.registers.accumulator |= value
      cpuState.registers.programCounter &+= 2
      cpuState.registers.cycleCount += 5
      updateZeroAndNegativeFlags(using: cpuState.registers.accumulator)
    case 0x15:
      let zeroPage = bus.read(opcodeAddress &+ 1)
      let address = UInt16(zeroPage &+ cpuState.registers.x)
      let value = bus.read(address)
      cpuState.registers.accumulator |= value
      cpuState.registers.programCounter &+= 2
      cpuState.registers.cycleCount += 4
      updateZeroAndNegativeFlags(using: cpuState.registers.accumulator)
    case 0x48:
      push(cpuState.registers.accumulator)
      cpuState.registers.programCounter &+= 1
      cpuState.registers.cycleCount += 3
    case 0x38:
      setStatus(.carry, enabled: true)
      cpuState.registers.programCounter &+= 1
      cpuState.registers.cycleCount += 2
    case 0x40:
      cpuState.registers.status = (pop() & 0xEF) | 0x20
      let low = UInt16(pop())
      let high = UInt16(pop())
      cpuState.registers.programCounter = low | (high << 8)
      cpuState.registers.cycleCount += 6
    case 0x0A:
      let carryOut = (cpuState.registers.accumulator & 0x80) != 0
      cpuState.registers.accumulator &<<= 1
      setStatus(.carry, enabled: carryOut)
      updateZeroAndNegativeFlags(using: cpuState.registers.accumulator)
      cpuState.registers.programCounter &+= 1
      cpuState.registers.cycleCount += 2
    case 0x1D:
      let address = readAbsoluteAddress(at: opcodeAddress &+ 1) &+ UInt16(cpuState.registers.x)
      let value = bus.read(address)
      cpuState.registers.accumulator |= value
      cpuState.registers.programCounter &+= 3
      cpuState.registers.cycleCount += 4
      updateZeroAndNegativeFlags(using: cpuState.registers.accumulator)
    case 0x1E:
      let address = readAbsoluteAddress(at: opcodeAddress &+ 1) &+ UInt16(cpuState.registers.x)
      let value = bus.read(address)
      setStatus(.carry, enabled: (value & 0x80) != 0)
      let result = value &<< 1
      bus.write(result, to: address)
      updateZeroAndNegativeFlags(using: result)
      cpuState.registers.programCounter &+= 3
      cpuState.registers.cycleCount += 7
    case 0x30:
      let offset = signedOffset(bus.read(opcodeAddress &+ 1))
      let shouldBranch = statusContains(.negative)
      cpuState.registers.programCounter &+= 2
      if shouldBranch {
        cpuState.registers.programCounter = branch(
          from: cpuState.registers.programCounter,
          offset: offset
        )
      }
      cpuState.registers.cycleCount += 2
    case 0x0C:
      cpuState.registers.programCounter &+= 3
      cpuState.registers.cycleCount += 4
    case 0x0D:
      let value = bus.read(readAbsoluteAddress(at: opcodeAddress &+ 1))
      cpuState.registers.accumulator |= value
      cpuState.registers.programCounter &+= 3
      cpuState.registers.cycleCount += 4
      updateZeroAndNegativeFlags(using: cpuState.registers.accumulator)
    case 0x0E:
      let address = readAbsoluteAddress(at: opcodeAddress &+ 1)
      let value = bus.read(address)
      setStatus(.carry, enabled: (value & 0x80) != 0)
      let result = value &<< 1
      bus.write(result, to: address)
      updateZeroAndNegativeFlags(using: result)
      cpuState.registers.programCounter &+= 3
      cpuState.registers.cycleCount += 6
    case 0xA9:
      let value = bus.read(opcodeAddress &+ 1)
      cpuState.registers.accumulator = value
      cpuState.registers.programCounter &+= 2
      cpuState.registers.cycleCount += 2
      updateZeroAndNegativeFlags(using: value)
    case 0xA2:
      let value = bus.read(opcodeAddress &+ 1)
      cpuState.registers.x = value
      cpuState.registers.programCounter &+= 2
      cpuState.registers.cycleCount += 2
      updateZeroAndNegativeFlags(using: value)
    case 0xA0:
      let value = bus.read(opcodeAddress &+ 1)
      cpuState.registers.y = value
      cpuState.registers.programCounter &+= 2
      cpuState.registers.cycleCount += 2
      updateZeroAndNegativeFlags(using: value)
    case 0xA5:
      let value = bus.read(UInt16(bus.read(opcodeAddress &+ 1)))
      cpuState.registers.accumulator = value
      cpuState.registers.programCounter &+= 2
      cpuState.registers.cycleCount += 3
      updateZeroAndNegativeFlags(using: value)
    case 0xAD:
      let value = bus.read(readAbsoluteAddress(at: opcodeAddress &+ 1))
      cpuState.registers.accumulator = value
      cpuState.registers.programCounter &+= 3
      cpuState.registers.cycleCount += 4
      updateZeroAndNegativeFlags(using: value)
    case 0xAC:
      let value = bus.read(readAbsoluteAddress(at: opcodeAddress &+ 1))
      cpuState.registers.y = value
      cpuState.registers.programCounter &+= 3
      cpuState.registers.cycleCount += 4
      updateZeroAndNegativeFlags(using: value)
    case 0xBD:
      let address = readAbsoluteAddress(at: opcodeAddress &+ 1) &+ UInt16(cpuState.registers.x)
      let value = bus.read(address)
      cpuState.registers.accumulator = value
      cpuState.registers.programCounter &+= 3
      cpuState.registers.cycleCount += 4
      updateZeroAndNegativeFlags(using: value)
    case 0xBC:
      let address = readAbsoluteAddress(at: opcodeAddress &+ 1) &+ UInt16(cpuState.registers.x)
      let value = bus.read(address)
      cpuState.registers.y = value
      cpuState.registers.programCounter &+= 3
      cpuState.registers.cycleCount += 4
      updateZeroAndNegativeFlags(using: value)
    case 0x20:
      let target = readAbsoluteAddress(at: opcodeAddress &+ 1)
      let returnAddress = opcodeAddress &+ 2
      push(UInt8((returnAddress >> 8) & 0xFF))
      push(UInt8(returnAddress & 0xFF))
      cpuState.registers.programCounter = target
      cpuState.registers.cycleCount += 6
    case 0x29:
      let value = bus.read(opcodeAddress &+ 1)
      cpuState.registers.accumulator &= value
      cpuState.registers.programCounter &+= 2
      cpuState.registers.cycleCount += 2
      updateZeroAndNegativeFlags(using: cpuState.registers.accumulator)
    case 0x2A:
      let carryIn: UInt8 = statusContains(.carry) ? 1 : 0
      let carryOut = (cpuState.registers.accumulator & 0x80) != 0
      cpuState.registers.accumulator = (cpuState.registers.accumulator &<< 1) | carryIn
      setStatus(.carry, enabled: carryOut)
      updateZeroAndNegativeFlags(using: cpuState.registers.accumulator)
      cpuState.registers.programCounter &+= 1
      cpuState.registers.cycleCount += 2
    case 0x26:
      let zeroPage = UInt16(bus.read(opcodeAddress &+ 1))
      let carryIn: UInt8 = statusContains(.carry) ? 1 : 0
      let value = bus.read(zeroPage)
      let carryOut = (value & 0x80) != 0
      let result = (value &<< 1) | carryIn
      bus.write(result, to: zeroPage)
      setStatus(.carry, enabled: carryOut)
      updateZeroAndNegativeFlags(using: result)
      cpuState.registers.programCounter &+= 2
      cpuState.registers.cycleCount += 5
    case 0x2E:
      let address = readAbsoluteAddress(at: opcodeAddress &+ 1)
      let carryIn: UInt8 = statusContains(.carry) ? 1 : 0
      let value = bus.read(address)
      let carryOut = (value & 0x80) != 0
      let result = (value &<< 1) | carryIn
      bus.write(result, to: address)
      setStatus(.carry, enabled: carryOut)
      updateZeroAndNegativeFlags(using: result)
      cpuState.registers.programCounter &+= 3
      cpuState.registers.cycleCount += 6
    case 0x3E:
      let address = readAbsoluteAddress(at: opcodeAddress &+ 1) &+ UInt16(cpuState.registers.x)
      let carryIn: UInt8 = statusContains(.carry) ? 1 : 0
      let value = bus.read(address)
      let carryOut = (value & 0x80) != 0
      let result = (value &<< 1) | carryIn
      bus.write(result, to: address)
      setStatus(.carry, enabled: carryOut)
      updateZeroAndNegativeFlags(using: result)
      cpuState.registers.programCounter &+= 3
      cpuState.registers.cycleCount += 7
    case 0x3C:
      _ = readAbsoluteAddress(at: opcodeAddress &+ 1) &+ UInt16(cpuState.registers.x)
      cpuState.registers.programCounter &+= 3
      cpuState.registers.cycleCount += 4
    case 0x60:
      let low = UInt16(pop())
      let high = UInt16(pop())
      cpuState.registers.programCounter = (high << 8 | low) &+ 1
      cpuState.registers.cycleCount += 6
    case 0x61:
      let zeroPage = bus.read(opcodeAddress &+ 1)
      let base = UInt16(zeroPage &+ cpuState.registers.x)
      let address = readZeroPagePointer(base: base)
      let value = bus.read(address)
      adc(value)
      cpuState.registers.programCounter &+= 2
      cpuState.registers.cycleCount += 6
    case 0x69:
      let value = bus.read(opcodeAddress &+ 1)
      adc(value)
      cpuState.registers.programCounter &+= 2
      cpuState.registers.cycleCount += 2
    case 0x6C:
      let pointer = readAbsoluteAddress(at: opcodeAddress &+ 1)
      let low = UInt16(bus.read(pointer))
      let highAddress = (pointer & 0xFF00) | UInt16(UInt8(truncatingIfNeeded: pointer &+ 1))
      let high = UInt16(bus.read(highAddress))
      cpuState.registers.programCounter = low | (high << 8)
      cpuState.registers.cycleCount += 5
    case 0x6D:
      let value = bus.read(readAbsoluteAddress(at: opcodeAddress &+ 1))
      adc(value)
      cpuState.registers.programCounter &+= 3
      cpuState.registers.cycleCount += 4
    case 0x71:
      let base = UInt16(bus.read(opcodeAddress &+ 1))
      let address = readZeroPagePointer(base: base) &+ UInt16(cpuState.registers.y)
      let value = bus.read(address)
      adc(value)
      cpuState.registers.programCounter &+= 2
      cpuState.registers.cycleCount += 5
    case 0x75:
      let zeroPage = bus.read(opcodeAddress &+ 1)
      let address = UInt16(zeroPage &+ cpuState.registers.x)
      let value = bus.read(address)
      adc(value)
      cpuState.registers.programCounter &+= 2
      cpuState.registers.cycleCount += 4
    case 0x7D:
      let address = readAbsoluteAddress(at: opcodeAddress &+ 1) &+ UInt16(cpuState.registers.x)
      let value = bus.read(address)
      adc(value)
      cpuState.registers.programCounter &+= 3
      cpuState.registers.cycleCount += 4
    case 0x66:
      let zeroPage = UInt16(bus.read(opcodeAddress &+ 1))
      rotateRightMemory(at: zeroPage)
      cpuState.registers.programCounter &+= 2
      cpuState.registers.cycleCount += 5
    case 0x6A:
      rotateRightAccumulator()
      cpuState.registers.programCounter &+= 1
      cpuState.registers.cycleCount += 2
    case 0x79:
      let address = readAbsoluteAddress(at: opcodeAddress &+ 1) &+ UInt16(cpuState.registers.y)
      let value = bus.read(address)
      adc(value)
      cpuState.registers.programCounter &+= 3
      cpuState.registers.cycleCount += 4
    case 0x76:
      let zeroPage = UInt16(bus.read(opcodeAddress &+ 1) &+ cpuState.registers.x)
      rotateRightMemory(at: zeroPage)
      cpuState.registers.programCounter &+= 2
      cpuState.registers.cycleCount += 6
    case 0x78:
      setStatus(.interruptDisable, enabled: true)
      cpuState.registers.programCounter &+= 1
      cpuState.registers.cycleCount += 2
    case 0x81:
      let zeroPage = bus.read(opcodeAddress &+ 1)
      let base = UInt16(zeroPage &+ cpuState.registers.x)
      let address = readZeroPagePointer(base: base)
      bus.write(cpuState.registers.accumulator, to: address)
      cpuState.registers.programCounter &+= 2
      cpuState.registers.cycleCount += 6
    case 0x88:
      cpuState.registers.y &-= 1
      cpuState.registers.programCounter &+= 1
      cpuState.registers.cycleCount += 2
      updateZeroAndNegativeFlags(using: cpuState.registers.y)
    case 0x58:
      setStatus(.interruptDisable, enabled: false)
      cpuState.registers.programCounter &+= 1
      cpuState.registers.cycleCount += 2
    case 0x90:
      let offset = signedOffset(bus.read(opcodeAddress &+ 1))
      let shouldBranch = !statusContains(.carry)
      cpuState.registers.programCounter &+= 2
      if shouldBranch {
        cpuState.registers.programCounter = branch(
          from: cpuState.registers.programCounter,
          offset: offset
        )
      }
      cpuState.registers.cycleCount += 2
    case 0x91:
      let base = UInt16(bus.read(opcodeAddress &+ 1))
      let address = readZeroPagePointer(base: base) &+ UInt16(cpuState.registers.y)
      bus.write(cpuState.registers.accumulator, to: address)
      cpuState.registers.programCounter &+= 2
      cpuState.registers.cycleCount += 6
    case 0x85:
      let address = UInt16(bus.read(opcodeAddress &+ 1))
      bus.write(cpuState.registers.accumulator, to: address)
      cpuState.registers.programCounter &+= 2
      cpuState.registers.cycleCount += 3
    case 0x84:
      let address = UInt16(bus.read(opcodeAddress &+ 1))
      bus.write(cpuState.registers.y, to: address)
      cpuState.registers.programCounter &+= 2
      cpuState.registers.cycleCount += 3
    case 0x86:
      let address = UInt16(bus.read(opcodeAddress &+ 1))
      bus.write(cpuState.registers.x, to: address)
      cpuState.registers.programCounter &+= 2
      cpuState.registers.cycleCount += 3
    case 0x87:
      let address = UInt16(bus.read(opcodeAddress &+ 1))
      bus.write(cpuState.registers.accumulator & cpuState.registers.x, to: address)
      cpuState.registers.programCounter &+= 2
      cpuState.registers.cycleCount += 3
    case 0x8D:
      let low = UInt16(bus.read(opcodeAddress &+ 1))
      let high = UInt16(bus.read(opcodeAddress &+ 2))
      let address = low | (high << 8)
      bus.write(cpuState.registers.accumulator, to: address)
      cpuState.registers.programCounter &+= 3
      cpuState.registers.cycleCount += 4
    case 0x8E:
      let address = readAbsoluteAddress(at: opcodeAddress &+ 1)
      bus.write(cpuState.registers.x, to: address)
      cpuState.registers.programCounter &+= 3
      cpuState.registers.cycleCount += 4
    case 0x8A:
      cpuState.registers.accumulator = cpuState.registers.x
      cpuState.registers.programCounter &+= 1
      cpuState.registers.cycleCount += 2
      updateZeroAndNegativeFlags(using: cpuState.registers.accumulator)
    case 0xBA:
      cpuState.registers.x = cpuState.registers.stackPointer
      cpuState.registers.programCounter &+= 1
      cpuState.registers.cycleCount += 2
      updateZeroAndNegativeFlags(using: cpuState.registers.x)
    case 0x9A:
      cpuState.registers.stackPointer = cpuState.registers.x
      cpuState.registers.programCounter &+= 1
      cpuState.registers.cycleCount += 2
    case 0x95:
      let zeroPage = bus.read(opcodeAddress &+ 1)
      let address = UInt16(zeroPage &+ cpuState.registers.x)
      bus.write(cpuState.registers.accumulator, to: address)
      cpuState.registers.programCounter &+= 2
      cpuState.registers.cycleCount += 4
    case 0x9D:
      let address = readAbsoluteAddress(at: opcodeAddress &+ 1) &+ UInt16(cpuState.registers.x)
      bus.write(cpuState.registers.accumulator, to: address)
      cpuState.registers.programCounter &+= 3
      cpuState.registers.cycleCount += 5
    case 0x99:
      let address = readAbsoluteAddress(at: opcodeAddress &+ 1) &+ UInt16(cpuState.registers.y)
      bus.write(cpuState.registers.accumulator, to: address)
      cpuState.registers.programCounter &+= 3
      cpuState.registers.cycleCount += 5
    case 0x98:
      cpuState.registers.accumulator = cpuState.registers.y
      cpuState.registers.programCounter &+= 1
      cpuState.registers.cycleCount += 2
      updateZeroAndNegativeFlags(using: cpuState.registers.accumulator)
    case 0xCA:
      cpuState.registers.x &-= 1
      cpuState.registers.programCounter &+= 1
      cpuState.registers.cycleCount += 2
      updateZeroAndNegativeFlags(using: cpuState.registers.x)
    case 0xC8:
      cpuState.registers.y &+= 1
      cpuState.registers.programCounter &+= 1
      cpuState.registers.cycleCount += 2
      updateZeroAndNegativeFlags(using: cpuState.registers.y)
    case 0xC9:
      let value = bus.read(opcodeAddress &+ 1)
      compare(cpuState.registers.accumulator, value: value)
      cpuState.registers.programCounter &+= 2
      cpuState.registers.cycleCount += 2
    case 0xC0:
      let value = bus.read(opcodeAddress &+ 1)
      compare(cpuState.registers.y, value: value)
      cpuState.registers.programCounter &+= 2
      cpuState.registers.cycleCount += 2
    case 0xC4:
      let value = bus.read(UInt16(bus.read(opcodeAddress &+ 1)))
      compare(cpuState.registers.y, value: value)
      cpuState.registers.programCounter &+= 2
      cpuState.registers.cycleCount += 3
    case 0xCC:
      let value = bus.read(readAbsoluteAddress(at: opcodeAddress &+ 1))
      compare(cpuState.registers.y, value: value)
      cpuState.registers.programCounter &+= 3
      cpuState.registers.cycleCount += 4
    case 0xC6:
      let zeroPage = UInt16(bus.read(opcodeAddress &+ 1))
      let result = bus.read(zeroPage) &- 1
      bus.write(result, to: zeroPage)
      updateZeroAndNegativeFlags(using: result)
      cpuState.registers.programCounter &+= 2
      cpuState.registers.cycleCount += 5
    case 0xCD:
      let value = bus.read(readAbsoluteAddress(at: opcodeAddress &+ 1))
      compare(cpuState.registers.accumulator, value: value)
      cpuState.registers.programCounter &+= 3
      cpuState.registers.cycleCount += 4
    case 0xCE:
      let address = readAbsoluteAddress(at: opcodeAddress &+ 1)
      let result = bus.read(address) &- 1
      bus.write(result, to: address)
      updateZeroAndNegativeFlags(using: result)
      cpuState.registers.programCounter &+= 3
      cpuState.registers.cycleCount += 6
    case 0xC5:
      let value = bus.read(UInt16(bus.read(opcodeAddress &+ 1)))
      compare(cpuState.registers.accumulator, value: value)
      cpuState.registers.programCounter &+= 2
      cpuState.registers.cycleCount += 3
    case 0xC1:
      let base = UInt16(bus.read(opcodeAddress &+ 1) &+ cpuState.registers.x)
      let value = bus.read(readZeroPagePointer(base: base))
      compare(cpuState.registers.accumulator, value: value)
      cpuState.registers.programCounter &+= 2
      cpuState.registers.cycleCount += 6
    case 0xD0:
      let offset = signedOffset(bus.read(opcodeAddress &+ 1))
      let shouldBranch = !statusContains(.zero)
      cpuState.registers.programCounter &+= 2
      if shouldBranch {
        cpuState.registers.programCounter = branch(
          from: cpuState.registers.programCounter,
          offset: offset
        )
      }
      cpuState.registers.cycleCount += 2
    case 0xD8:
      setStatus(.decimal, enabled: false)
      cpuState.registers.programCounter &+= 1
      cpuState.registers.cycleCount += 2
    case 0xD5:
      let zeroPage = bus.read(opcodeAddress &+ 1)
      let address = UInt16(zeroPage &+ cpuState.registers.x)
      let value = bus.read(address)
      compare(cpuState.registers.accumulator, value: value)
      cpuState.registers.programCounter &+= 2
      cpuState.registers.cycleCount += 4
    case 0xD1:
      let base = UInt16(bus.read(opcodeAddress &+ 1))
      let address = readZeroPagePointer(base: base) &+ UInt16(cpuState.registers.y)
      let value = bus.read(address)
      compare(cpuState.registers.accumulator, value: value)
      cpuState.registers.programCounter &+= 2
      cpuState.registers.cycleCount += 5
    case 0xD9:
      let address = readAbsoluteAddress(at: opcodeAddress &+ 1) &+ UInt16(cpuState.registers.y)
      let value = bus.read(address)
      compare(cpuState.registers.accumulator, value: value)
      cpuState.registers.programCounter &+= 3
      cpuState.registers.cycleCount += 4
    case 0xDD:
      let address = readAbsoluteAddress(at: opcodeAddress &+ 1) &+ UInt16(cpuState.registers.x)
      let value = bus.read(address)
      compare(cpuState.registers.accumulator, value: value)
      cpuState.registers.programCounter &+= 3
      cpuState.registers.cycleCount += 4
    case 0xD6:
      let zeroPage = UInt16(bus.read(opcodeAddress &+ 1) &+ cpuState.registers.x)
      let result = bus.read(zeroPage) &- 1
      bus.write(result, to: zeroPage)
      updateZeroAndNegativeFlags(using: result)
      cpuState.registers.programCounter &+= 2
      cpuState.registers.cycleCount += 6
    case 0xDE:
      let address = readAbsoluteAddress(at: opcodeAddress &+ 1) &+ UInt16(cpuState.registers.x)
      let result = bus.read(address) &- 1
      bus.write(result, to: address)
      updateZeroAndNegativeFlags(using: result)
      cpuState.registers.programCounter &+= 3
      cpuState.registers.cycleCount += 7
    case 0xE0:
      let value = bus.read(opcodeAddress &+ 1)
      compare(cpuState.registers.x, value: value)
      cpuState.registers.programCounter &+= 2
      cpuState.registers.cycleCount += 2
    case 0xE4:
      let value = bus.read(UInt16(bus.read(opcodeAddress &+ 1)))
      compare(cpuState.registers.x, value: value)
      cpuState.registers.programCounter &+= 2
      cpuState.registers.cycleCount += 3
    case 0xEC:
      let value = bus.read(readAbsoluteAddress(at: opcodeAddress &+ 1))
      compare(cpuState.registers.x, value: value)
      cpuState.registers.programCounter &+= 3
      cpuState.registers.cycleCount += 4
    case 0xE8:
      cpuState.registers.x &+= 1
      cpuState.registers.programCounter &+= 1
      cpuState.registers.cycleCount += 2
      updateZeroAndNegativeFlags(using: cpuState.registers.x)
    case 0xF5:
      let zeroPage = bus.read(opcodeAddress &+ 1)
      let address = UInt16(zeroPage &+ cpuState.registers.x)
      let value = bus.read(address)
      sbc(value)
      cpuState.registers.programCounter &+= 2
      cpuState.registers.cycleCount += 4
    case 0xF6:
      let zeroPage = UInt16(bus.read(opcodeAddress &+ 1) &+ cpuState.registers.x)
      let result = bus.read(zeroPage) &+ 1
      bus.write(result, to: zeroPage)
      updateZeroAndNegativeFlags(using: result)
      cpuState.registers.programCounter &+= 2
      cpuState.registers.cycleCount += 6
    case 0xF0:
      let offset = signedOffset(bus.read(opcodeAddress &+ 1))
      let shouldBranch = statusContains(.zero)
      cpuState.registers.programCounter &+= 2
      if shouldBranch {
        cpuState.registers.programCounter = branch(
          from: cpuState.registers.programCounter,
          offset: offset
        )
      }
      cpuState.registers.cycleCount += 2
    case 0xF8:
      setStatus(.decimal, enabled: true)
      cpuState.registers.programCounter &+= 1
      cpuState.registers.cycleCount += 2
    case 0xF1:
      let base = UInt16(bus.read(opcodeAddress &+ 1))
      let address = readZeroPagePointer(base: base) &+ UInt16(cpuState.registers.y)
      let value = bus.read(address)
      sbc(value)
      cpuState.registers.programCounter &+= 2
      cpuState.registers.cycleCount += 5
    case 0xFD:
      let address = readAbsoluteAddress(at: opcodeAddress &+ 1) &+ UInt16(cpuState.registers.x)
      let value = bus.read(address)
      sbc(value)
      cpuState.registers.programCounter &+= 3
      cpuState.registers.cycleCount += 4
    case 0xFE:
      let address = readAbsoluteAddress(at: opcodeAddress &+ 1) &+ UInt16(cpuState.registers.x)
      let result = bus.read(address) &+ 1
      bus.write(result, to: address)
      updateZeroAndNegativeFlags(using: result)
      cpuState.registers.programCounter &+= 3
      cpuState.registers.cycleCount += 7
    case 0x4C:
      let low = UInt16(bus.read(opcodeAddress &+ 1))
      let high = UInt16(bus.read(opcodeAddress &+ 2))
      cpuState.registers.programCounter = low | (high << 8)
      cpuState.registers.cycleCount += 3
    case 0xEA:
      cpuState.registers.programCounter &+= 1
      cpuState.registers.cycleCount += 2
    case 0x1A, 0x3A, 0xDA, 0xFA:
      cpuState.registers.programCounter &+= 1
      cpuState.registers.cycleCount += 2
    case 0x24:
      let value = bus.read(UInt16(bus.read(opcodeAddress &+ 1)))
      setStatus(.zero, enabled: (cpuState.registers.accumulator & value) == 0)
      setStatus(.negative, enabled: (value & CPUStatus.negative.rawValue) != 0)
      setStatus(.overflow, enabled: (value & CPUStatus.overflow.rawValue) != 0)
      cpuState.registers.programCounter &+= 2
      cpuState.registers.cycleCount += 3
    case 0x2C:
      let value = bus.read(readAbsoluteAddress(at: opcodeAddress &+ 1))
      setStatus(.zero, enabled: (cpuState.registers.accumulator & value) == 0)
      setStatus(.negative, enabled: (value & CPUStatus.negative.rawValue) != 0)
      setStatus(.overflow, enabled: (value & CPUStatus.overflow.rawValue) != 0)
      cpuState.registers.programCounter &+= 3
      cpuState.registers.cycleCount += 4
    case 0x21:
      let base = UInt16(bus.read(opcodeAddress &+ 1) &+ cpuState.registers.x)
      let address = readZeroPagePointer(base: base)
      let value = bus.read(address)
      cpuState.registers.accumulator &= value
      updateZeroAndNegativeFlags(using: cpuState.registers.accumulator)
      cpuState.registers.programCounter &+= 2
      cpuState.registers.cycleCount += 6
    case 0x25:
      let value = bus.read(UInt16(bus.read(opcodeAddress &+ 1)))
      cpuState.registers.accumulator &= value
      updateZeroAndNegativeFlags(using: cpuState.registers.accumulator)
      cpuState.registers.programCounter &+= 2
      cpuState.registers.cycleCount += 3
    case 0x2D:
      let value = bus.read(readAbsoluteAddress(at: opcodeAddress &+ 1))
      cpuState.registers.accumulator &= value
      updateZeroAndNegativeFlags(using: cpuState.registers.accumulator)
      cpuState.registers.programCounter &+= 3
      cpuState.registers.cycleCount += 4
    case 0x31:
      let base = UInt16(bus.read(opcodeAddress &+ 1))
      let address = readZeroPagePointer(base: base) &+ UInt16(cpuState.registers.y)
      let value = bus.read(address)
      cpuState.registers.accumulator &= value
      updateZeroAndNegativeFlags(using: cpuState.registers.accumulator)
      cpuState.registers.programCounter &+= 2
      cpuState.registers.cycleCount += 5
    case 0x35:
      let zeroPage = bus.read(opcodeAddress &+ 1)
      let address = UInt16(zeroPage &+ cpuState.registers.x)
      let value = bus.read(address)
      cpuState.registers.accumulator &= value
      updateZeroAndNegativeFlags(using: cpuState.registers.accumulator)
      cpuState.registers.programCounter &+= 2
      cpuState.registers.cycleCount += 4
    case 0x39:
      let address = readAbsoluteAddress(at: opcodeAddress &+ 1) &+ UInt16(cpuState.registers.y)
      let value = bus.read(address)
      cpuState.registers.accumulator &= value
      updateZeroAndNegativeFlags(using: cpuState.registers.accumulator)
      cpuState.registers.programCounter &+= 3
      cpuState.registers.cycleCount += 4
    case 0x3D:
      let address = readAbsoluteAddress(at: opcodeAddress &+ 1) &+ UInt16(cpuState.registers.x)
      let value = bus.read(address)
      cpuState.registers.accumulator &= value
      updateZeroAndNegativeFlags(using: cpuState.registers.accumulator)
      cpuState.registers.programCounter &+= 3
      cpuState.registers.cycleCount += 4
    case 0x28:
      cpuState.registers.status = pop() | 0x20
      cpuState.registers.programCounter &+= 1
      cpuState.registers.cycleCount += 4
    case 0x68:
      cpuState.registers.accumulator = pop()
      updateZeroAndNegativeFlags(using: cpuState.registers.accumulator)
      cpuState.registers.programCounter &+= 1
      cpuState.registers.cycleCount += 4
    case 0x45:
      let value = bus.read(UInt16(bus.read(opcodeAddress &+ 1)))
      cpuState.registers.accumulator ^= value
      updateZeroAndNegativeFlags(using: cpuState.registers.accumulator)
      cpuState.registers.programCounter &+= 2
      cpuState.registers.cycleCount += 3
    case 0x46:
      let zeroPage = UInt16(bus.read(opcodeAddress &+ 1))
      let value = bus.read(zeroPage)
      setStatus(.carry, enabled: (value & 0x01) != 0)
      let result = value >> 1
      bus.write(result, to: zeroPage)
      updateZeroAndNegativeFlags(using: result)
      cpuState.registers.programCounter &+= 2
      cpuState.registers.cycleCount += 5
    case 0x49:
      let value = bus.read(opcodeAddress &+ 1)
      cpuState.registers.accumulator ^= value
      updateZeroAndNegativeFlags(using: cpuState.registers.accumulator)
      cpuState.registers.programCounter &+= 2
      cpuState.registers.cycleCount += 2
    case 0x4D:
      let value = bus.read(readAbsoluteAddress(at: opcodeAddress &+ 1))
      cpuState.registers.accumulator ^= value
      updateZeroAndNegativeFlags(using: cpuState.registers.accumulator)
      cpuState.registers.programCounter &+= 3
      cpuState.registers.cycleCount += 4
    case 0x4E:
      let address = readAbsoluteAddress(at: opcodeAddress &+ 1)
      let value = bus.read(address)
      setStatus(.carry, enabled: (value & 0x01) != 0)
      let result = value >> 1
      bus.write(result, to: address)
      updateZeroAndNegativeFlags(using: result)
      cpuState.registers.programCounter &+= 3
      cpuState.registers.cycleCount += 6
    case 0x50:
      let offset = signedOffset(bus.read(opcodeAddress &+ 1))
      let shouldBranch = !statusContains(.overflow)
      cpuState.registers.programCounter &+= 2
      if shouldBranch {
        cpuState.registers.programCounter = branch(
          from: cpuState.registers.programCounter,
          offset: offset
        )
      }
      cpuState.registers.cycleCount += 2
    case 0x70:
      let offset = signedOffset(bus.read(opcodeAddress &+ 1))
      let shouldBranch = statusContains(.overflow)
      cpuState.registers.programCounter &+= 2
      if shouldBranch {
        cpuState.registers.programCounter = branch(
          from: cpuState.registers.programCounter,
          offset: offset
        )
      }
      cpuState.registers.cycleCount += 2
    case 0x55:
      let zeroPage = bus.read(opcodeAddress &+ 1)
      let address = UInt16(zeroPage &+ cpuState.registers.x)
      let value = bus.read(address)
      cpuState.registers.accumulator ^= value
      updateZeroAndNegativeFlags(using: cpuState.registers.accumulator)
      cpuState.registers.programCounter &+= 2
      cpuState.registers.cycleCount += 4
    case 0x59:
      let address = readAbsoluteAddress(at: opcodeAddress &+ 1) &+ UInt16(cpuState.registers.y)
      let value = bus.read(address)
      cpuState.registers.accumulator ^= value
      updateZeroAndNegativeFlags(using: cpuState.registers.accumulator)
      cpuState.registers.programCounter &+= 3
      cpuState.registers.cycleCount += 4
    case 0x5D:
      let address = readAbsoluteAddress(at: opcodeAddress &+ 1) &+ UInt16(cpuState.registers.x)
      let value = bus.read(address)
      cpuState.registers.accumulator ^= value
      updateZeroAndNegativeFlags(using: cpuState.registers.accumulator)
      cpuState.registers.programCounter &+= 3
      cpuState.registers.cycleCount += 4
    case 0x5E:
      let address = readAbsoluteAddress(at: opcodeAddress &+ 1) &+ UInt16(cpuState.registers.x)
      let value = bus.read(address)
      setStatus(.carry, enabled: (value & 0x01) != 0)
      let result = value >> 1
      bus.write(result, to: address)
      updateZeroAndNegativeFlags(using: result)
      cpuState.registers.programCounter &+= 3
      cpuState.registers.cycleCount += 7
    case 0x4A:
      let carryOut = (cpuState.registers.accumulator & 0x01) != 0
      cpuState.registers.accumulator >>= 1
      setStatus(.carry, enabled: carryOut)
      updateZeroAndNegativeFlags(using: cpuState.registers.accumulator)
      cpuState.registers.programCounter &+= 1
      cpuState.registers.cycleCount += 2
    case 0x65:
      let value = bus.read(UInt16(bus.read(opcodeAddress &+ 1)))
      adc(value)
      cpuState.registers.programCounter &+= 2
      cpuState.registers.cycleCount += 3
    case 0xE5:
      let value = bus.read(UInt16(bus.read(opcodeAddress &+ 1)))
      sbc(value)
      cpuState.registers.programCounter &+= 2
      cpuState.registers.cycleCount += 3
    case 0xE9:
      let value = bus.read(opcodeAddress &+ 1)
      sbc(value)
      cpuState.registers.programCounter &+= 2
      cpuState.registers.cycleCount += 2
    case 0xED:
      let value = bus.read(readAbsoluteAddress(at: opcodeAddress &+ 1))
      sbc(value)
      cpuState.registers.programCounter &+= 3
      cpuState.registers.cycleCount += 4
    case 0xA8:
      cpuState.registers.y = cpuState.registers.accumulator
      cpuState.registers.programCounter &+= 1
      cpuState.registers.cycleCount += 2
      updateZeroAndNegativeFlags(using: cpuState.registers.y)
    case 0xAA:
      cpuState.registers.x = cpuState.registers.accumulator
      cpuState.registers.programCounter &+= 1
      cpuState.registers.cycleCount += 2
      updateZeroAndNegativeFlags(using: cpuState.registers.x)
    case 0xA1:
      let zeroPage = bus.read(opcodeAddress &+ 1)
      let base = UInt16(zeroPage &+ cpuState.registers.x)
      let address = readZeroPagePointer(base: base)
      let value = bus.read(address)
      cpuState.registers.accumulator = value
      cpuState.registers.programCounter &+= 2
      cpuState.registers.cycleCount += 6
      updateZeroAndNegativeFlags(using: value)
    case 0xAE:
      let value = bus.read(readAbsoluteAddress(at: opcodeAddress &+ 1))
      cpuState.registers.x = value
      cpuState.registers.programCounter &+= 3
      cpuState.registers.cycleCount += 4
      updateZeroAndNegativeFlags(using: value)
    case 0xBE:
      let address = readAbsoluteAddress(at: opcodeAddress &+ 1) &+ UInt16(cpuState.registers.y)
      let value = bus.read(address)
      cpuState.registers.x = value
      cpuState.registers.programCounter &+= 3
      cpuState.registers.cycleCount += 4
      updateZeroAndNegativeFlags(using: value)
    case 0xBF:
      let address = readAbsoluteAddress(at: opcodeAddress &+ 1) &+ UInt16(cpuState.registers.y)
      let value = bus.read(address)
      cpuState.registers.accumulator = value
      cpuState.registers.x = value
      cpuState.registers.programCounter &+= 3
      cpuState.registers.cycleCount += 4
      updateZeroAndNegativeFlags(using: value)
    case 0xB5:
      let zeroPage = bus.read(opcodeAddress &+ 1)
      let address = UInt16(zeroPage &+ cpuState.registers.x)
      let value = bus.read(address)
      cpuState.registers.accumulator = value
      cpuState.registers.programCounter &+= 2
      cpuState.registers.cycleCount += 4
      updateZeroAndNegativeFlags(using: value)
    case 0xB9:
      let address = readAbsoluteAddress(at: opcodeAddress &+ 1) &+ UInt16(cpuState.registers.y)
      let value = bus.read(address)
      cpuState.registers.accumulator = value
      cpuState.registers.programCounter &+= 3
      cpuState.registers.cycleCount += 4
      updateZeroAndNegativeFlags(using: value)
    case 0xB1:
      let base = UInt16(bus.read(opcodeAddress &+ 1))
      let address = readZeroPagePointer(base: base) &+ UInt16(cpuState.registers.y)
      let value = bus.read(address)
      cpuState.registers.accumulator = value
      cpuState.registers.programCounter &+= 2
      cpuState.registers.cycleCount += 5
      updateZeroAndNegativeFlags(using: value)
    case 0xB4:
      let zeroPage = bus.read(opcodeAddress &+ 1)
      let address = UInt16(zeroPage &+ cpuState.registers.x)
      let value = bus.read(address)
      cpuState.registers.y = value
      cpuState.registers.programCounter &+= 2
      cpuState.registers.cycleCount += 4
      updateZeroAndNegativeFlags(using: value)
    case 0x8C:
      let address = readAbsoluteAddress(at: opcodeAddress &+ 1)
      bus.write(cpuState.registers.y, to: address)
      cpuState.registers.programCounter &+= 3
      cpuState.registers.cycleCount += 4
    case 0x94:
      let zeroPage = bus.read(opcodeAddress &+ 1)
      let address = UInt16(zeroPage &+ cpuState.registers.x)
      bus.write(cpuState.registers.y, to: address)
      cpuState.registers.programCounter &+= 2
      cpuState.registers.cycleCount += 4
    case 0xA4:
      let value = bus.read(UInt16(bus.read(opcodeAddress &+ 1)))
      cpuState.registers.y = value
      cpuState.registers.programCounter &+= 2
      cpuState.registers.cycleCount += 3
      updateZeroAndNegativeFlags(using: value)
    case 0xA6:
      let value = bus.read(UInt16(bus.read(opcodeAddress &+ 1)))
      cpuState.registers.x = value
      cpuState.registers.programCounter &+= 2
      cpuState.registers.cycleCount += 3
      updateZeroAndNegativeFlags(using: value)
    case 0xB6:
      let zeroPage = bus.read(opcodeAddress &+ 1)
      let address = UInt16(zeroPage &+ cpuState.registers.y)
      let value = bus.read(address)
      cpuState.registers.x = value
      cpuState.registers.programCounter &+= 2
      cpuState.registers.cycleCount += 4
      updateZeroAndNegativeFlags(using: value)
    case 0x96:
      let zeroPage = bus.read(opcodeAddress &+ 1)
      let address = UInt16(zeroPage &+ cpuState.registers.y)
      bus.write(cpuState.registers.x, to: address)
      cpuState.registers.programCounter &+= 2
      cpuState.registers.cycleCount += 4
    case 0xB0:
      let offset = signedOffset(bus.read(opcodeAddress &+ 1))
      let shouldBranch = statusContains(.carry)
      cpuState.registers.programCounter &+= 2
      if shouldBranch {
        cpuState.registers.programCounter = branch(
          from: cpuState.registers.programCounter,
          offset: offset
        )
      }
      cpuState.registers.cycleCount += 2
    case 0xE6:
      let zeroPage = UInt16(bus.read(opcodeAddress &+ 1))
      let result = bus.read(zeroPage) &+ 1
      bus.write(result, to: zeroPage)
      updateZeroAndNegativeFlags(using: result)
      cpuState.registers.programCounter &+= 2
      cpuState.registers.cycleCount += 5
    case 0xEE:
      let address = readAbsoluteAddress(at: opcodeAddress &+ 1)
      let result = bus.read(address) &+ 1
      bus.write(result, to: address)
      updateZeroAndNegativeFlags(using: result)
      cpuState.registers.programCounter &+= 3
      cpuState.registers.cycleCount += 6
    case 0xF9:
      let address = readAbsoluteAddress(at: opcodeAddress &+ 1) &+ UInt16(cpuState.registers.y)
      let value = bus.read(address)
      sbc(value)
      cpuState.registers.programCounter &+= 3
      cpuState.registers.cycleCount += 4
    default:
      cpuState.haltReason = .unknownOpcode(opcode)
      throw EmulatorError.unknownInstruction(opcode, opcodeAddress)
    }

    let elapsedCycles = Int(cpuState.registers.cycleCount - startingCycleCount)
    bus.advanceRiotTimer(by: elapsedCycles)

    return StepTrace(
      stepNumber: stepNumber,
      opcodeAddress: opcodeAddress,
      opcode: opcode,
      registers: cpuState.registers,
      haltReason: cpuState.haltReason
    )
  }

  public mutating func write(_ value: UInt8, to address: UInt16) {
    bus.write(value, to: address)
  }

  private mutating func updateZeroAndNegativeFlags(using value: UInt8) {
    setStatus(.zero, enabled: value == 0)
    setStatus(.negative, enabled: (value & CPUStatus.negative.rawValue) != 0)
  }

  private mutating func updateSyntheticMachineState() {
    if usesDLLDrivenSyntheticNMI() {
      let atExpectedBoundary = syntheticNMIExpectedDLIBoundary == true
      if atExpectedBoundary, syntheticNMIDLIBoundaryArmed == false, canTriggerSyntheticNMI() {
        pendingSyntheticNMI = true
        syntheticNMIDLIBoundaryArmed = true
        extendSyntheticStatusShadowHighWindow()
        recordSyntheticNMIEvent(kind: "schedule")
      } else if atExpectedBoundary == false {
        syntheticNMIDLIBoundaryArmed = false
      }

      if automaticSyntheticStatusShadowEnabled {
        let phase = cpuState.registers.cycleCount % 4096
        let statusByte: UInt8 =
          phase < 1024 || cpuState.registers.cycleCount < syntheticStatusShadowHighUntilCycle
          ? 0x80 : 0x00
        bus.write(statusByte, to: Atari7800MemoryMap.statusShadowAddress)
      }
      return
    }

    let phase = cpuState.registers.cycleCount % 4096
    let interruptTick = cpuState.registers.cycleCount / 4096
    if interruptTick > lastSyntheticNMITick, canTriggerSyntheticNMI() {
      pendingSyntheticNMI = true
      lastSyntheticNMITick = interruptTick
      extendSyntheticStatusShadowHighWindow()
      recordSyntheticNMIEvent(kind: "schedule")
    }
    if automaticSyntheticStatusShadowEnabled {
      let statusByte: UInt8 =
        phase < 1024 || cpuState.registers.cycleCount < syntheticStatusShadowHighUntilCycle
        ? 0x80 : 0x00
      bus.write(statusByte, to: Atari7800MemoryMap.statusShadowAddress)
    }
  }

  private func usesDLLDrivenSyntheticNMI() -> Bool {
    dllDrivenSyntheticNMIEnabled
  }

  private mutating func canTriggerSyntheticNMI() -> Bool {
    if usesDLLDrivenSyntheticNMI() == false, coarseSyntheticNMIEnabled == false {
      return false
    }

    if usesDLLDrivenSyntheticNMI() {
      guard syntheticNMIPreviousDLLZoneGeneratesDLI == true else {
        return false
      }
    } else {
      guard mariaDisplayListHasDLI() else {
        return false
      }
    }

    let nmiVector = readAbsoluteAddress(at: 0xFFFA)
    let firstOpcode = bus.read(nmiVector)
    guard firstOpcode == 0x6C else {
      return true
    }

    let low = UInt16(bus.read(nmiVector &+ 1))
    let high = UInt16(bus.read(nmiVector &+ 2))
    let indirectPointer = low | (high << 8)
    let targetLow = bus.read(indirectPointer)
    let targetHigh = bus.read(indirectPointer &+ 1)
    return targetLow != 0 || targetHigh != 0
  }

  private mutating func mariaDisplayListHasDLI(limit: Int = 64) -> Bool {
    let ctrl = bus.read(0x003C)
    guard (ctrl & 0x60) != 0 else {
      return false
    }

    let dllBase = Int(UInt16(bus.read(0x002C)) << 8 | UInt16(bus.read(0x0030)))
    guard dllBase > 0 else {
      return false
    }

    var cursor = dllBase
    for _ in 0..<limit {
      let flags = bus.read(UInt16(cursor & 0xFFFF))
      let high = bus.read(UInt16((cursor + 1) & 0xFFFF))
      let low = bus.read(UInt16((cursor + 2) & 0xFFFF))
      if flags == 0, high == 0, low == 0 {
        return false
      }
      if (flags & 0x80) != 0 {
        return true
      }
      cursor += 3
    }

    return false
  }

  private mutating func servicePendingInterruptIfNeeded() {
    guard pendingSyntheticNMI else {
      return
    }

    extendSyntheticStatusShadowHighWindow()
    recordSyntheticNMIEvent(kind: "service")
    let programCounter = cpuState.registers.programCounter
    push(UInt8((programCounter >> 8) & 0xFF))
    push(UInt8(programCounter & 0xFF))
    push((cpuState.registers.status & 0xEF) | 0x20)
    setStatus(.interruptDisable, enabled: true)
    cpuState.registers.programCounter = readAbsoluteAddress(at: 0xFFFA)
    cpuState.registers.cycleCount += 7
    pendingSyntheticNMI = false
  }

  private mutating func extendSyntheticStatusShadowHighWindow() {
    guard syntheticStatusShadowHoldCycles > 0 else {
      return
    }

    let holdUntil = cpuState.registers.cycleCount &+ syntheticStatusShadowHoldCycles
    if holdUntil > syntheticStatusShadowHighUntilCycle {
      syntheticStatusShadowHighUntilCycle = holdUntil
    }
  }

  private mutating func recordSyntheticNMIEvent(kind: String) {
    let (vectorAddress, targetAddress) = resolveSyntheticNMIVector()
    let targetBytes = [
      bus.read(targetAddress),
      bus.read(targetAddress &+ 1),
      bus.read(targetAddress &+ 2),
      bus.read(targetAddress &+ 3),
    ]
    let activeDLLZoneEntry = syntheticNMIEntryBytes(for: syntheticNMIActiveDLLZoneIndex)
    let previousDLLZoneEntry = syntheticNMIEntryBytes(for: syntheticNMIPreviousDLLZoneIndex)
    syntheticNMIEvents.append(
      SyntheticNMIEvent(
        cycleCount: cpuState.registers.cycleCount,
        programCounter: cpuState.registers.programCounter,
        kind: kind,
        vectorAddress: vectorAddress,
        targetAddress: targetAddress,
        targetBytes: targetBytes,
        scanline: syntheticNMIScanline,
        activeDLLZoneIndex: syntheticNMIActiveDLLZoneIndex,
        activeDLLZoneHeight: syntheticNMIActiveDLLZoneHeight,
        activeDLLZoneLine: syntheticNMIActiveDLLZoneLine,
        activeDLLZoneGeneratesDLI: syntheticNMIActiveDLLZoneGeneratesDLI,
        previousDLLZoneIndex: syntheticNMIPreviousDLLZoneIndex,
        previousDLLZoneGeneratesDLI: syntheticNMIPreviousDLLZoneGeneratesDLI,
        activeDLLZoneEntryAddress: activeDLLZoneEntry?.address,
        activeDLLZoneEntryBytes: activeDLLZoneEntry?.bytes ?? [],
        previousDLLZoneEntryAddress: previousDLLZoneEntry?.address,
        previousDLLZoneEntryBytes: previousDLLZoneEntry?.bytes ?? [],
        atZoneStart: syntheticNMIAtZoneStart,
        expectedDLIBoundary: syntheticNMIExpectedDLIBoundary
      )
    )
    if syntheticNMIEvents.count > Self.syntheticNMIEventLimit {
      syntheticNMIEvents.removeFirst(syntheticNMIEvents.count - Self.syntheticNMIEventLimit)
    }
  }

  private mutating func syntheticNMIEntryBytes(for zoneIndex: Int?) -> (
    address: UInt16, bytes: [UInt8]
  )? {
    guard let zoneIndex, zoneIndex >= 0 else {
      return nil
    }

    let dllBase = (UInt16(bus.read(0x002C)) << 8) | UInt16(bus.read(0x0030))
    guard dllBase != 0 else {
      return nil
    }

    let entryAddress = dllBase &+ UInt16(zoneIndex * 3)
    let bytes = [
      bus.read(entryAddress),
      bus.read(entryAddress &+ 1),
      bus.read(entryAddress &+ 2),
    ]
    return (entryAddress, bytes)
  }

  private mutating func resolveSyntheticNMIVector() -> (
    vectorAddress: UInt16, targetAddress: UInt16
  ) {
    let vectorAddress = readAbsoluteAddress(at: 0xFFFA)
    let firstOpcode = bus.read(vectorAddress)
    guard firstOpcode == 0x6C else {
      return (vectorAddress, vectorAddress)
    }

    let low = UInt16(bus.read(vectorAddress &+ 1))
    let high = UInt16(bus.read(vectorAddress &+ 2))
    let indirectPointer = low | (high << 8)
    let targetLow = UInt16(bus.read(indirectPointer))
    let targetHigh = UInt16(bus.read(indirectPointer &+ 1))
    return (vectorAddress, targetLow | (targetHigh << 8))
  }

  func isProgramCounterInNormalCartridgeCodeSpace(_ programCounter: UInt16) -> Bool {
    programCounter >= Atari7800MemoryMap.cartridgeStart
  }

  func stackSnapshot(limit: Int = 8) -> [UInt8] {
    guard limit > 0 else {
      return []
    }

    let stackPointer = Int(cpuState.registers.stackPointer)
    return (0..<limit).map { offset in
      let address = 0x0100 | UInt16((stackPointer &+ 1 &+ offset) & 0xFF)
      return bus.read(address)
    }
  }

  func decodedControlTransferProvenance(at programCounter: UInt16? = nil)
    -> ControlTransferProvenance?
  {
    let address = programCounter ?? cpuState.registers.programCounter
    let opcode = bus.read(address)

    switch opcode {
    case 0x20:
      let target = readAbsoluteAddress(at: address &+ 1)
      return ControlTransferProvenance(
        kind: "JSR",
        targetAddress: target,
        sourceAddress: address &+ 2,
        detail: "jsr \(hex16(address))->\(hex16(target))"
      )
    case 0x40:
      let stack = stackSnapshot(limit: 3)
      guard stack.count == 3 else {
        return nil
      }
      let target = UInt16(stack[1]) | (UInt16(stack[2]) << 8)
      return ControlTransferProvenance(
        kind: "RTI",
        targetAddress: target,
        sourceAddress: nil,
        detail:
          "rti ->\(hex16(target)) status=\(hex8(stack[0])) stack[\(stack.map(hex8).joined(separator: " "))]"
      )
    case 0x60:
      let stack = stackSnapshot(limit: 2)
      guard stack.count == 2 else {
        return nil
      }
      let returnAddress = UInt16(stack[0]) | (UInt16(stack[1]) << 8)
      let target = returnAddress &+ 1
      return ControlTransferProvenance(
        kind: "RTS",
        targetAddress: target,
        sourceAddress: returnAddress,
        detail:
          "rts \(hex16(returnAddress))->\(hex16(target)) stack[\(stack.map(hex8).joined(separator: " "))]"
      )
    case 0x4C:
      let target = readAbsoluteAddress(at: address &+ 1)
      return ControlTransferProvenance(
        kind: "JMP",
        targetAddress: target,
        sourceAddress: nil,
        detail: "jmp \(hex16(target))"
      )
    case 0x6C:
      let pointer = readAbsoluteAddress(at: address &+ 1)
      let low = UInt16(bus.read(pointer))
      let highAddress = (pointer & 0xFF00) | UInt16(UInt8(truncatingIfNeeded: pointer &+ 1))
      let high = UInt16(bus.read(highAddress))
      let target = low | (high << 8)
      return ControlTransferProvenance(
        kind: "JMPIND",
        targetAddress: target,
        sourceAddress: pointer,
        detail:
          "jmp (\(hex16(pointer))) ->\(hex16(target)) via [\(hex16(pointer))]=\(hex8(UInt8(low))) [\(hex16(highAddress))]=\(hex8(UInt8(high)))"
      )
    default:
      return nil
    }
  }

  private func hex8(_ value: UInt8) -> String {
    String(format: "%02X", value)
  }

  private func hex16(_ value: UInt16) -> String {
    String(format: "%04X", value)
  }

  private mutating func adc(_ value: UInt8) {
    let carryIn: UInt16 = statusContains(.carry) ? 1 : 0
    let lhs = UInt16(cpuState.registers.accumulator)
    let rhs = UInt16(value)
    let sum = lhs + rhs + carryIn
    let result = UInt8(sum & 0xFF)

    setStatus(.carry, enabled: sum > 0xFF)
    let overflow = (~(lhs ^ rhs) & (lhs ^ UInt16(result)) & 0x80) != 0
    setStatus(.overflow, enabled: overflow)

    cpuState.registers.accumulator = result
    updateZeroAndNegativeFlags(using: result)
  }

  private mutating func sbc(_ value: UInt8) {
    adc(value ^ 0xFF)
  }

  private mutating func rotateRightAccumulator() {
    let carryIn: UInt8 = statusContains(.carry) ? 0x80 : 0x00
    let carryOut = (cpuState.registers.accumulator & 0x01) != 0
    cpuState.registers.accumulator = (cpuState.registers.accumulator >> 1) | carryIn
    setStatus(.carry, enabled: carryOut)
    updateZeroAndNegativeFlags(using: cpuState.registers.accumulator)
  }

  private mutating func rotateRightMemory(at address: UInt16) {
    let value = bus.read(address)
    let carryIn: UInt8 = statusContains(.carry) ? 0x80 : 0x00
    let carryOut = (value & 0x01) != 0
    let result = (value >> 1) | carryIn
    bus.write(result, to: address)
    setStatus(.carry, enabled: carryOut)
    updateZeroAndNegativeFlags(using: result)
  }

  private func readAbsoluteAddress(at address: UInt16) -> UInt16 {
    let low = UInt16(bus.read(address))
    let high = UInt16(bus.read(address &+ 1))
    return low | (high << 8)
  }

  private func readZeroPagePointer(base: UInt16) -> UInt16 {
    let low = UInt16(bus.read(base & 0x00FF))
    let high = UInt16(bus.read((base &+ 1) & 0x00FF))
    return low | (high << 8)
  }

  private mutating func push(_ value: UInt8) {
    bus.write(value, to: 0x0100 | UInt16(cpuState.registers.stackPointer))
    cpuState.registers.stackPointer &-= 1
  }

  private mutating func pop() -> UInt8 {
    cpuState.registers.stackPointer &+= 1
    return bus.read(0x0100 | UInt16(cpuState.registers.stackPointer))
  }

  private func signedOffset(_ value: UInt8) -> Int16 {
    Int16(Int8(bitPattern: value))
  }

  private func branch(from programCounter: UInt16, offset: Int16) -> UInt16 {
    UInt16(bitPattern: Int16(bitPattern: programCounter) &+ offset)
  }

  private mutating func compare(_ lhs: UInt8, value rhs: UInt8) {
    let result = lhs &- rhs
    setStatus(.carry, enabled: lhs >= rhs)
    updateZeroAndNegativeFlags(using: result)
  }

  private mutating func setStatus(_ flag: CPUStatus, enabled: Bool) {
    if enabled {
      cpuState.registers.status |= flag.rawValue
    } else {
      cpuState.registers.status &= ~flag.rawValue
    }
  }

  private func statusContains(_ flag: CPUStatus) -> Bool {
    (cpuState.registers.status & flag.rawValue) != 0
  }
}

public enum CPUStatus: UInt8, Sendable {
  case carry = 0b0000_0001
  case zero = 0b0000_0010
  case interruptDisable = 0b0000_0100
  case decimal = 0b0000_1000
  case overflow = 0b0100_0000
  case negative = 0b1000_0000
}

public enum CLIArgumentsParser {
  public static func parseHeadless(_ arguments: [String]) throws -> HeadlessLaunchOptions? {
    guard arguments.contains("--headless") else {
      return nil
    }
    var romURL: URL?
    var steps = 32
    var visibleFrames = 0
    var trace = false
    var inspectRuntime = false
    var dumpFrameURL: URL?
    var dumpMariaURL: URL?

    var index = 0
    while index < arguments.count {
      let argument = arguments[index]
      switch argument {
      case "--headless":
        break
      case "--rom":
        let nextIndex = index + 1
        guard nextIndex < arguments.count else {
          throw EmulatorError.missingROMArgument
        }
        romURL = URL(fileURLWithPath: arguments[nextIndex])
        index = nextIndex
      case "--steps":
        let nextIndex = index + 1
        guard nextIndex < arguments.count else {
          throw EmulatorError.invalidStepCount("")
        }
        guard let parsedSteps = Int(arguments[nextIndex]) else {
          throw EmulatorError.invalidStepCount(arguments[nextIndex])
        }
        steps = parsedSteps
        index = nextIndex
      case "--visible-frames":
        let nextIndex = index + 1
        guard nextIndex < arguments.count else {
          throw EmulatorError.invalidStepCount("")
        }
        guard let parsedFrames = Int(arguments[nextIndex]) else {
          throw EmulatorError.invalidStepCount(arguments[nextIndex])
        }
        visibleFrames = parsedFrames
        index = nextIndex
      case "--trace":
        trace = true
      case "--inspect-runtime":
        inspectRuntime = true
      case "--dump-frame":
        let nextIndex = index + 1
        guard nextIndex < arguments.count else {
          throw EmulatorError.missingROMArgument
        }
        dumpFrameURL = URL(fileURLWithPath: arguments[nextIndex])
        index = nextIndex
      case "--dump-maria":
        let nextIndex = index + 1
        guard nextIndex < arguments.count else {
          throw EmulatorError.missingROMArgument
        }
        dumpMariaURL = URL(fileURLWithPath: arguments[nextIndex])
        index = nextIndex
      default:
        break
      }
      index += 1
    }

    guard let romURL else {
      throw EmulatorError.missingROMArgument
    }

    return HeadlessLaunchOptions(
      romURL: romURL,
      steps: steps,
      visibleFrames: visibleFrames,
      trace: trace,
      inspectRuntime: inspectRuntime,
      dumpFrameURL: dumpFrameURL,
      dumpMariaURL: dumpMariaURL
    )
  }

  public static func parseApp(_ arguments: [String]) throws -> AppLaunchOptions {
    var romURL: URL?
    var index = 0

    while index < arguments.count {
      let argument = arguments[index]
      if argument == "--rom" {
        let nextIndex = index + 1
        guard nextIndex < arguments.count else {
          throw EmulatorError.missingROMArgument
        }
        romURL = URL(fileURLWithPath: arguments[nextIndex])
        index = nextIndex
      }
      index += 1
    }

    return AppLaunchOptions(romURL: romURL)
  }
}

public struct SystemBus: Sendable {
  public private(set) var ram: [UInt8]
  public let cartridge: CartridgeImage
  private var cartridgeRAMAt4000: [UInt8]
  private var cartridgePokeyRegisters: [UInt8]
  private var riotTimerValue: UInt8
  private var riotTimerScale: Int
  private var riotTimerCyclesRemaining: Int
  private var riotTimerActive: Bool
  private var riotTimerUnderflowed: Bool
  private var selectedBank: Int
  private var selectedF18Bank: Int

  public init(cartridge: CartridgeImage) {
    self.ram = Array(repeating: 0, count: Atari7800MemoryMap.ramSize)
    self.cartridge = cartridge
    self.cartridgeRAMAt4000 = Array(repeating: 0, count: 0x4000)
    self.cartridgePokeyRegisters = Array(repeating: 0, count: 16)
    self.riotTimerValue = 0
    self.riotTimerScale = 1
    self.riotTimerCyclesRemaining = 1
    self.riotTimerActive = false
    self.riotTimerUnderflowed = false
    self.selectedBank = Self.initialSelectedBank(for: cartridge)
    self.selectedF18Bank = 0
  }

  private static func initialSelectedBank(for cartridge: CartridgeImage) -> Int {
    guard case .superGame(_, _, _) = cartridge.mapper else {
      return 0
    }

    let bankSize = 0x4000
    let bankCount = cartridge.data.count / bankSize
    let switchableBankCount = max(bankCount - 1, 1)
    let resetVector = Int(cartridge.resetVector)
    guard (0x8000...0xBFFF).contains(resetVector) else {
      return 0
    }

    let bankOffset = resetVector - 0x8000
    let preferredBanks = Array((0..<switchableBankCount).reversed())
    for bank in preferredBanks {
      let offset = bank * bankSize + bankOffset
      guard offset >= 0, offset < cartridge.data.count else {
        continue
      }
      let opcode = cartridge.data[offset]
      if opcode != 0x00 && opcode != 0xFF {
        return bank
      }
    }

    return 0
  }

  public func read(_ address: UInt16) -> UInt8 {
    if let tiaInput = tiaInputValue(for: address) {
      return tiaInput
    }

    if address == Atari7800MemoryMap.intim {
      return riotTimerValue
    }

    if address == Atari7800MemoryMap.instat {
      return riotTimerUnderflowed ? 0x80 : 0x00
    }

    if address >= Atari7800MemoryMap.deviceRegisterBase,
      address <= Atari7800MemoryMap.deviceRegisterEnd
    {
      return ram[Int(address)]
    }

    if Int(address) < Atari7800MemoryMap.ramSize {
      return ram[Int(address)]
    }

    if address >= 0x4000 {
      return readCartridge(at: address)
    }

    return 0
  }

  private func tiaInputValue(for address: UInt16) -> UInt8? {
    let buttonRegister = ram[Int(Atari7800MemoryMap.deviceRegisterBase &+ 1)]
    let primaryPressed = (buttonRegister & 0b1000_0000) == 0
    let secondaryPressed = (buttonRegister & 0b0100_0000) == 0
    let switchB = ram[Int(Atari7800MemoryMap.deviceRegisterBase &+ 2)]
    let controlB = ram[Int(Atari7800MemoryMap.deviceRegisterBase &+ 3)]
    let player0TwoButtonEnabled =
      (controlB & 0b0000_0100) != 0 && (switchB & 0b0000_0100) == 0
    let player1TwoButtonEnabled =
      (controlB & 0b0001_0000) != 0 && (switchB & 0b0001_0000) == 0
    let singleButtonPressed = primaryPressed || secondaryPressed

    switch address {
    case Atari7800MemoryMap.inpt0:
      return player0TwoButtonEnabled && secondaryPressed ? 0x00 : 0x80
    case Atari7800MemoryMap.inpt1:
      return player0TwoButtonEnabled && primaryPressed ? 0x00 : 0x80
    case Atari7800MemoryMap.inpt2:
      return player1TwoButtonEnabled && secondaryPressed ? 0x00 : 0x80
    case Atari7800MemoryMap.inpt3:
      return player1TwoButtonEnabled && primaryPressed ? 0x00 : 0x80
    case Atari7800MemoryMap.inpt4:
      if player0TwoButtonEnabled {
        return 0x80
      }
      return singleButtonPressed ? 0x00 : 0x80
    case Atari7800MemoryMap.inpt5:
      if player1TwoButtonEnabled {
        return 0x80
      }
      return singleButtonPressed ? 0x00 : 0x80
    default:
      return nil
    }
  }

  public mutating func write(_ value: UInt8, to address: UInt16) {
    if let scale = riotTimerScale(for: address) {
      loadRiotTimer(value: value, scale: scale)
      return
    }

    switch cartridge.mapper {
    case .superGame(_, let pokeyAt4000, let ramAt4000):
      if ramAt4000, (0x4000...0x7FFF).contains(address) {
        cartridgeRAMAt4000[Int(address - 0x4000)] = value
        return
      }
      if pokeyAt4000, (0x4000...0x7FFF).contains(address) {
        writeCartridgePokey(value, to: address)
        return
      }
      if (0x8000...0xBFFF).contains(address) {
        let bankCount = max(cartridge.data.count / 0x4000, 1)
        let switchableBankCount = max(bankCount - 1, 1)
        selectedBank = Int(value & 0x07) % switchableBankCount
      }
    case .f18Hornet:
      if address >= 0x8000 {
        switch value {
        case 0x01:
          selectedF18Bank = 0
        case 0x02:
          selectedF18Bank = 1
        default:
          break
        }
      }
    case .linear, .unsupported:
      break
    }

    if Int(address) < Atari7800MemoryMap.ramSize {
      ram[Int(address)] = value
    }
  }

  func mariaRenderSnapshot() -> MariaRenderBusSnapshot {
    MariaRenderBusSnapshot(
      ram: ram,
      cartridgeRAMAt4000: cartridgeRAMAt4000,
      selectedBank: selectedBank,
      selectedF18Bank: selectedF18Bank
    )
  }

  func readMariaRender(_ address: UInt16, using snapshot: MariaRenderBusSnapshot) -> UInt8 {
    if let tiaInput = tiaInputValue(for: address) {
      return tiaInput
    }

    if address == Atari7800MemoryMap.intim {
      return riotTimerValue
    }

    if address == Atari7800MemoryMap.instat {
      return riotTimerUnderflowed ? 0x80 : 0x00
    }

    if address >= Atari7800MemoryMap.deviceRegisterBase,
      address <= Atari7800MemoryMap.deviceRegisterEnd
    {
      return snapshot.ram[Int(address)]
    }

    if Int(address) < snapshot.ram.count {
      return snapshot.ram[Int(address)]
    }

    if address >= 0x4000 {
      return readCartridgeForMaria(at: address, snapshot: snapshot)
    }

    return 0
  }

  private func readCartridge(at address: UInt16) -> UInt8 {
    guard !cartridge.data.isEmpty else {
      return 0xFF
    }

    switch cartridge.mapper {
    case .linear:
      let start = max(0x10000 - cartridge.data.count, 0x4000)
      guard Int(address) >= start else {
        return 0
      }
      let offset = Int(address) - start
      guard offset >= 0, offset < cartridge.data.count else {
        return 0xFF
      }
      return cartridge.data[offset]

    case .superGame(let optionAt4000, let pokeyAt4000, let ramAt4000):
      let bankSize = 0x4000
      let bankCount = cartridge.data.count / bankSize
      guard bankCount >= 2 else {
        return 0xFF
      }

      if (0xC000...0xFFFF).contains(address) {
        let offset = (bankCount - 1) * bankSize + Int(address - 0xC000)
        return cartridge.data[offset]
      }

      if (0x8000...0xBFFF).contains(address) {
        let switchableBankCount = max(bankCount - 1, 1)
        let bank = min(selectedBank, switchableBankCount - 1)
        let offset = bank * bankSize + Int(address - 0x8000)
        return cartridge.data[offset]
      }

      if (0x4000...0x7FFF).contains(address) {
        if ramAt4000 {
          return cartridgeRAMAt4000[Int(address - 0x4000)]
        }
        if pokeyAt4000 {
          return readCartridgePokey(at: address)
        }
        switch optionAt4000 {
        case .none:
          return 0
        case .bank6:
          // EXFIX maps the second-to-last ROM bank into $4000-$7FFF while the
          // last bank remains fixed at $C000-$FFFF.
          guard bankCount >= 2 else {
            return 0
          }
          let offset = (bankCount - 2) * bankSize + Int(address - 0x4000)
          return cartridge.data[offset]
        case .rom:
          guard bankCount >= 9 else {
            return 0
          }
          let offset = Int(address - 0x4000)
          return cartridge.data[offset]
        }
      }

      return 0

    case .f18Hornet:
      if (0x8000...0xFFFF).contains(address) {
        let fixedBase = max(cartridge.data.count - 0x8000, 0)
        let offset = fixedBase + Int(address - 0x8000)
        guard offset < cartridge.data.count else {
          return 0xFF
        }
        return cartridge.data[offset]
      }

      if (0x4000...0x7FFF).contains(address) {
        let bankBase = selectedF18Bank * 0x4000
        let offset = bankBase + Int(address - 0x4000)
        guard offset < min(cartridge.data.count, 0x8000) else {
          return 0xFF
        }
        return cartridge.data[offset]
      }

      return 0

    case .unsupported:
      return 0xFF
    }
  }

  private func readCartridgeForMaria(at address: UInt16, snapshot: MariaRenderBusSnapshot) -> UInt8
  {
    guard !cartridge.data.isEmpty else {
      return 0xFF
    }

    switch cartridge.mapper {
    case .linear:
      let start = max(0x10000 - cartridge.data.count, 0x4000)
      guard Int(address) >= start else {
        return 0
      }
      let offset = Int(address) - start
      guard offset >= 0, offset < cartridge.data.count else {
        return 0xFF
      }
      return cartridge.data[offset]

    case .superGame(let optionAt4000, let pokeyAt4000, let ramAt4000):
      let bankSize = 0x4000
      let bankCount = cartridge.data.count / bankSize
      guard bankCount >= 2 else {
        return 0xFF
      }

      if (0xC000...0xFFFF).contains(address) {
        let offset = (bankCount - 1) * bankSize + Int(address - 0xC000)
        return cartridge.data[offset]
      }

      if (0x8000...0xBFFF).contains(address) {
        let switchableBankCount = max(bankCount - 1, 1)
        let bank = min(snapshot.selectedBank, switchableBankCount - 1)
        let offset = bank * bankSize + Int(address - 0x8000)
        return cartridge.data[offset]
      }

      if (0x4000...0x7FFF).contains(address) {
        if ramAt4000 {
          return snapshot.cartridgeRAMAt4000[Int(address - 0x4000)]
        }
        if pokeyAt4000 {
          return readCartridgePokey(at: address)
        }
        switch optionAt4000 {
        case .none:
          return 0
        case .bank6:
          // EXFIX maps the second-to-last ROM bank into $4000-$7FFF while the
          // last bank remains fixed at $C000-$FFFF.
          guard bankCount >= 2 else {
            return 0
          }
          let offset = (bankCount - 2) * bankSize + Int(address - 0x4000)
          return cartridge.data[offset]
        case .rom:
          guard bankCount >= 9 else {
            return 0
          }
          let offset = Int(address - 0x4000)
          return cartridge.data[offset]
        }
      }

      return 0

    case .f18Hornet:
      if (0x8000...0xFFFF).contains(address) {
        let fixedBase = max(cartridge.data.count - 0x8000, 0)
        let offset = fixedBase + Int(address - 0x8000)
        guard offset < cartridge.data.count else {
          return 0xFF
        }
        return cartridge.data[offset]
      }

      if (0x4000...0x7FFF).contains(address) {
        let bankBase = snapshot.selectedF18Bank * 0x4000
        let offset = bankBase + Int(address - 0x4000)
        guard offset < min(cartridge.data.count, 0x8000) else {
          return 0xFF
        }
        return cartridge.data[offset]
      }

      return 0

    case .unsupported:
      return 0xFF
    }
  }

  private func readCartridgePokey(at address: UInt16) -> UInt8 {
    let register = Int(address & 0x000F)

    switch register {
    case 0x00...0x07:
      return 0xFF
    case 0x08:
      return 0xFF
    case 0x0A:
      return cartridgePokeyRandomValue(for: address)
    case 0x0E, 0x0F:
      return 0xFF
    default:
      return cartridgePokeyRegisters[register]
    }
  }

  private mutating func writeCartridgePokey(_ value: UInt8, to address: UInt16) {
    let register = Int(address & 0x000F)
    cartridgePokeyRegisters[register] = value
  }

  private func cartridgePokeyRandomValue(for address: UInt16) -> UInt8 {
    var state = UInt32(0xA5)
    state = (state << 5) &+ UInt32(address & 0x00FF)
    state ^= UInt32(selectedBank & 0xFF) << 16
    state ^= UInt32(riotTimerValue) << 8
    for value in cartridgePokeyRegisters {
      state = (state &* 1_664_525) &+ UInt32(value) &+ 1_013_904_223
    }
    let mixed = UInt8(truncatingIfNeeded: (state >> 16) ^ state)
    return mixed == 0 ? 0xFF : mixed
  }

  mutating func advanceRiotTimer(by cycles: Int) {
    guard riotTimerActive, cycles > 0 else {
      return
    }

    var remainingCycles = cycles
    while remainingCycles > 0 {
      if riotTimerCyclesRemaining > remainingCycles {
        riotTimerCyclesRemaining -= remainingCycles
        break
      }

      remainingCycles -= riotTimerCyclesRemaining

      if riotTimerValue == 0 {
        riotTimerUnderflowed = true
        riotTimerValue = 0xFF
        riotTimerScale = 1
        riotTimerCyclesRemaining = 1
      } else {
        riotTimerValue &-= 1
        riotTimerCyclesRemaining = riotTimerScale
      }
    }
  }

  private mutating func loadRiotTimer(value: UInt8, scale: Int) {
    riotTimerValue = value
    riotTimerScale = scale
    riotTimerCyclesRemaining = max(scale, 1)
    riotTimerActive = true
    riotTimerUnderflowed = false
  }

  private func riotTimerScale(for address: UInt16) -> Int? {
    switch address {
    case Atari7800MemoryMap.tim1t:
      return 1
    case Atari7800MemoryMap.tim8t:
      return 8
    case Atari7800MemoryMap.tim64t:
      return 64
    case Atari7800MemoryMap.t1024t:
      return 1024
    default:
      return nil
    }
  }
}

public final class VisibleRuntime: @unchecked Sendable {
  public static let frameWidth = 320
  public static let frameHeight = 240
  private static let mariaVisibleTop = 0
  private static let defaultStepsPerFrame = 4_096

  public private(set) var runner: HeadlessRunner
  public private(set) var frameNumber: UInt64
  public var inputState: RuntimeInputState
  private let profile: RuntimeProfile
  private var previousInputState = RuntimeInputState()
  private var previousGenericTraceInputState = RuntimeInputState()
  private var start1PulseFramesRemaining = 0
  private var start2PulseFramesRemaining = 0
  private var xenophobeTitleInputCoarseNMIFramesRemaining = 0
  public var bypassHoleyMask: Bool = false
  private var lastRenderedMariaRegisters: MariaRegisters?
  private var lastRenderedMariaRegistersByLine: [MariaRegisters?] = []
  private var lastRenderedMariaBusSnapshotsByLine: [MariaRenderBusSnapshot?] = []
  private var lastStableMariaRegisters: MariaRegisters?
  private var lastStableMariaRegistersByLine: [MariaRegisters?] = []
  private var lastStableMariaBusSnapshotsByLine: [MariaRenderBusSnapshot?] = []
  private var previousRenderedPixelSample: [UInt8] = []
  private var lastRenderedFrameChecksum: UInt64 = 0
  private var lastRenderedFrameChangedSamples: Int = 0
  private var previousRenderedLineChecksums: [UInt64] = []
  private var lastRenderedChangedLineCount: Int = 0
  private var lastRenderedChangedLines: [Int] = []
  private var lastRenderedObjectLineCount: Int = 0
  private var lastRenderedObjectCount: Int = 0
  private var lastRenderedDataByteCount: Int = 0
  private var lastRenderedObjectLines: [Int] = []
  private var lastRenderedCommittedLineCount: Int = 0
  private var lastRenderedCommittedLines: [Int] = []
  private var lastRenderedSourceChecksum: UInt64 = 0xcbf2_9ce4_8422_2325
  private var currentRenderedObjectLineCount: Int = 0
  private var currentRenderedObjectCount: Int = 0
  private var currentRenderedDataByteCount: Int = 0
  private var currentRenderedObjectLines: [Int] = []
  private var currentRenderedCommittedLineCount: Int = 0
  private var currentRenderedCommittedLines: [Int] = []
  private var currentRenderedSourceChecksum: UInt64 = 0xcbf2_9ce4_8422_2325
  private var currentMariaRenderBusSnapshot: MariaRenderBusSnapshot? = nil
  private var mariaWriteModeState = false
  private var recentProgramCounters: [UInt16] = []
  private var watchedWrites: [WatchedWriteEvent] = []
  private var galagaTraceEvents: [GalagaTraceEvent] = []
  private var genericControlFlowEvents: [GenericControlFlowEvent] = []
  private var genericB1TraceStepsRemaining = 0
  private var genericSuspiciousProgramCounters: Set<UInt16> = []
  private var xenophobeSyntheticStatusShadowLatchedOff = false
  private var xenophobeDLLDrivenSyntheticNMILatched = false
  private var galagaStableMariaFrameCount = 0
  private var galagaEscapedLoaderLoopFrameCount = 0
  private var galagaDLLDrivenSyntheticNMILatched = false
  private var galagaLatchedRenderRegisters: MariaRegisters? = nil

  private static let recentProgramCounterLimit = 24
  private static let watchedWriteLimit = 32
  private static let galagaTraceLimit = 64
  private static let genericControlFlowTraceLimit = 64
  private static let genericB1TraceStepBudget = 48
  private static let galagaStartupStabilityFrames = 8
  private static let galagaLoaderEscapeFrames = 6
  private static let galagaSyntheticStatusShadowHoldCycles: UInt64 = 1536
  private static let xenophobeTitleInputCoarseNMIHoldFrames = 90
  private static let watchedWriteAddresses: [UInt16] = [
    0x0028, 0x002C, 0x0030, 0x0034, 0x003C,
    0x007C, 0x007D, 0x007E, 0x0085, 0x0086,
    0x2720, 0x2721, 0x2722, 0x2723, 0x272A,
  ]

  public init(cartridge: CartridgeImage) throws {
    self.runner = try HeadlessRunner(cartridge: cartridge)
    self.frameNumber = 0
    self.inputState = RuntimeInputState()
    self.profile = RuntimeProfile(title: cartridge.title)
  }

  public func advanceFrame() throws -> VideoFrame {
    updateGalagaStartupStability()
    updateSyntheticStatusShadowPolicy()
    let activeInputState = effectiveInputState()
    syncInputShadowState(using: activeInputState)
    updateGenericControlFlowArm(using: activeInputState)
    let totalScanlines = Self.frameHeight
    let baseStepsPerLine = max(1, profile.stepsPerFrame / totalScanlines)
    let extraSteps = profile.stepsPerFrame % totalScanlines
    var lineSnapshots = [MariaRegisters?](repeating: nil, count: totalScanlines)
    var lineBusSnapshots = [MariaRenderBusSnapshot?](repeating: nil, count: totalScanlines)
    var watchedSnapshot = watchedWriteSnapshot()

    for line in 0..<totalScanlines where !runner.cpuState.isHalted {
      lineSnapshots[line] = mariaRegisters()
      lineBusSnapshots[line] = runner.bus.mariaRenderSnapshot()
      let activeZone = galagaActiveMariaZone(for: line, registers: lineSnapshots[line])
      let previousZone = galagaPreviousMariaZone(for: activeZone, registers: lineSnapshots[line])
      let atZoneStart = (activeZone?.lineInZone == 0)
      runner.setSyntheticNMIContext(
        scanline: line,
        activeDLLZoneIndex: activeZone?.index,
        activeDLLZoneHeight: activeZone?.entry.zoneHeight,
        activeDLLZoneLine: activeZone?.lineInZone,
        activeDLLZoneGeneratesDLI: activeZone?.entry.generatesDLI,
        previousDLLZoneIndex: previousZone?.index,
        previousDLLZoneGeneratesDLI: previousZone?.entry.generatesDLI,
        atZoneStart: atZoneStart,
        // MARIA signals a DLI on the boundary after the flagged zone has
        // finished, i.e. at the start of the following zone.
        expectedDLIBoundary: atZoneStart && (previousZone?.entry.generatesDLI == true)
      )
      let stepsThisLine = baseStepsPerLine + (line < extraSteps ? 1 : 0)
      for _ in 0..<stepsThisLine where !runner.cpuState.isHalted {
        let stepProgramCounter = runner.cpuState.registers.programCounter
        appendRecentProgramCounter(stepProgramCounter)
        maybeRecordGenericControlFlow(
          frameNumber: frameNumber + 1,
          scanline: line,
          inputState: activeInputState,
          programCounter: stepProgramCounter
        )
        maybeRecordGalagaTrace(
          frameNumber: frameNumber + 1,
          scanline: line,
          registers: lineSnapshots[line],
          programCounter: stepProgramCounter
        )
        _ = try runner.step()
        let currentSnapshot = watchedWriteSnapshot()
        recordWatchedWriteChanges(
          from: watchedSnapshot,
          to: currentSnapshot,
          programCounter: stepProgramCounter,
          frameNumber: frameNumber + 1
        )
        watchedSnapshot = currentSnapshot
      }
    }

    lastRenderedMariaRegistersByLine = lineSnapshots
    lastRenderedMariaBusSnapshotsByLine = lineBusSnapshots
    lastRenderedMariaRegisters =
      lineSnapshots.first(where: { $0 != nil }) ?? mariaRegisters()
    frameNumber += 1
    return renderFrame()
  }

  public func renderCurrentFrame() -> VideoFrame {
    updateSyntheticStatusShadowPolicy()
    let activeInputState = effectiveInputState()
    syncInputShadowState(using: activeInputState)
    updateGenericControlFlowArm(using: activeInputState)
    if lastRenderedMariaRegisters == nil {
      lastRenderedMariaRegisters = mariaRegisters()
    }
    if lastRenderedMariaRegistersByLine.isEmpty {
      lastRenderedMariaRegistersByLine = Array(
        repeating: lastRenderedMariaRegisters,
        count: Self.frameHeight
      )
    }
    if lastRenderedMariaBusSnapshotsByLine.isEmpty {
      let busSnapshot = runner.bus.mariaRenderSnapshot()
      lastRenderedMariaBusSnapshotsByLine = Array(
        repeating: busSnapshot,
        count: Self.frameHeight
      )
    }
    return renderFrame()
  }

  public func currentAudioState() -> RuntimeAudioState {
    switch profile {
    case .asteroids:
      return RuntimeAudioState(
        tone: runner.bus.read(0x1F9F),
        modulation: runner.bus.read(0x0076),
        level: runner.bus.read(0x0077)
      )
    case .galaga:
      return RuntimeAudioState(
        tone: runner.bus.read(0x1DD3),
        modulation: runner.bus.read(0x0017),
        level: runner.bus.read(0x007C)
      )
    case .generic, .xenophobe:
      let registers = runner.cpuState.registers
      return RuntimeAudioState(
        tone: registers.accumulator,
        modulation: registers.x,
        level: registers.y
      )
    }
  }

  func writeMemory(_ value: UInt8, to address: UInt16) {
    runner.write(value, to: address)
  }

  func readMemory(_ address: UInt16) -> UInt8 {
    runner.bus.read(address)
  }

  public func inspection() -> RuntimeInspection {
    let frameSource = resolveFrameSource()
    let trackedAddresses: [UInt16] = [
      0x28,
      0x2C,
      0x30,
      0x34,
      0x3C,
      0x55,
      0x56,
      0x74,
      0x76,
      0x77,
      0x7B,
      0x7C,
      0x7D,
      0x7E,
      0x7F,
      0x83,
      0x85,
      0x86,
      0x90,
      0x92,
      0xE4,
      0xE5,
      0x1E59,
      0x1E5A,
      0x2720,
      0x2721,
      0x2722,
      0x2723,
      0x272A,
    ]
    var trackedZeroPage: [UInt16: UInt8] = [:]
    for address in trackedAddresses {
      trackedZeroPage[address] = runner.bus.read(address)
    }
    let sampleLength = min(frameSource.bytesPerRow * 4, 128)
    let sample = (0..<sampleLength).map { offset in
      runner.bus.ram[(frameSource.baseAddress + offset) % runner.bus.ram.count]
    }
    let pointers = stride(from: 0, to: min(frameSource.bytesPerRow, sample.count - 1), by: 2).map {
      index in
      UInt16(sample[index]) | (UInt16(sample[index + 1]) << 8)
    }
    let pointerBase = Int(pointers.first ?? 0)
    let pointerSample = (0..<16).map { offset in
      runner.bus.read(UInt16((pointerBase + offset) & 0xFFFF))
    }
    let mariaSummary = buildMariaSummary(
      frameSource: frameSource, registers: lastRenderedMariaRegisters)
    let mariaBytes = buildMariaBytesSummary(
      frameSource: frameSource, registers: lastRenderedMariaRegisters)
    let mariaDetails = buildMariaDetails(
      frameSource: frameSource, registers: lastRenderedMariaRegisters)
    let mariaDLLSummary = buildMariaDLLSummary(
      frameSource: frameSource,
      registers: lastRenderedMariaRegisters
    )

    return RuntimeInspection(
      frameSourceBase: UInt16(truncatingIfNeeded: frameSource.baseAddress),
      frameSourceRows: frameSource.rows,
      frameSourceBytesPerRow: frameSource.bytesPerRow,
      renderedFrameChecksum: lastRenderedFrameChecksum,
      renderedFrameChangedSamples: lastRenderedFrameChangedSamples,
      renderedChangedLineCount: lastRenderedChangedLineCount,
      renderedChangedLines: lastRenderedChangedLines,
      renderedObjectLineCount: lastRenderedObjectLineCount,
      renderedObjectCount: lastRenderedObjectCount,
      renderedDataByteCount: lastRenderedDataByteCount,
      renderedObjectLines: lastRenderedObjectLines,
      renderedCommittedLineCount: lastRenderedCommittedLineCount,
      renderedCommittedLines: lastRenderedCommittedLines,
      renderedSourceChecksum: lastRenderedSourceChecksum,
      programCounter: runner.cpuState.registers.programCounter,
      cycleCount: runner.cpuState.registers.cycleCount,
      yRegister: runner.cpuState.registers.y,
      audioState: currentAudioState(),
      trackedZeroPage: trackedZeroPage,
      frameSample: sample,
      framePointers: pointers,
      pointerSample: pointerSample,
      mariaSummary: mariaSummary,
      mariaBytes: mariaBytes,
      mariaDetails: mariaDetails,
      mariaDLLSummary: mariaDLLSummary,
      recentProgramCounters: recentProgramCounters,
      watchedWrites: watchedWrites,
      galagaTraceEvents: galagaTraceEvents,
      syntheticNMIEvents: runner.recentSyntheticNMIEvents,
      genericControlFlowEvents: genericControlFlowEvents
    )
  }

  private func updateSyntheticStatusShadowPolicy() {
    guard profile == .galaga else {
      if profile == .xenophobe, xenophobeShouldLatchSyntheticStatusShadowOff() {
        xenophobeSyntheticStatusShadowLatchedOff = true
      }
      if profile == .xenophobe, xenophobeShouldLatchDLLDrivenSyntheticNMIOn() {
        xenophobeDLLDrivenSyntheticNMILatched = true
      }

      // Generic carts still need the synthetic status-shadow handshake during
      // early startup, but once a title reaches a real MARIA scene the shim
      // becomes harmful because it keeps mutating zero-page RAM at $0028.
      // Some titles legitimately keep polling $0028 after startup, though, so
      // keep the shim alive while a live status-shadow wait loop is active.
      let keepSyntheticStatusShadow: Bool
      if profile == .xenophobe, xenophobeSyntheticStatusShadowLatchedOff {
        // Xenophobe still needs the $0028 shim if it later falls back into a
        // live BIT $28 polling loop, even after the broad startup latch-off.
        keepSyntheticStatusShadow = genericTitleActivelyPollsStatusShadow()
      } else if profile == .xenophobe {
        // Xenophobe only needs the synthetic $0028 shim in two specific
        // pre-latch loops: the true blank startup wait before MARIA has a
        // usable display list, the static title/menu scene, and the later
        // 9EE8/9EEA wait loop after a real scene is visible. Forcing the shim
        // across the broader A0/0E intro/movie scene skips through the
        // intermediate screens too quickly.
        keepSyntheticStatusShadow =
          xenophobeNeedsSyntheticStatusShadowDuringBlankStartup()
          || xenophobeNeedsSyntheticStatusShadowDuringTitleScene()
          || xenophobeNeedsSyntheticStatusShadowDuringLatePollingLoop()
      } else {
        keepSyntheticStatusShadow = genericTitleNeedsSyntheticStatusShadow()
      }
      let allowCoarseSyntheticNMI =
        profile != .xenophobe || xenophobeAllowsCoarseSyntheticNMI()
      let allowDLLDrivenSyntheticNMI =
        profile == .xenophobe && xenophobeAllowsDLLDrivenSyntheticNMI()

      runner.automaticSyntheticStatusShadowEnabled = keepSyntheticStatusShadow
      runner.syntheticStatusShadowHoldCycles = 0
      if keepSyntheticStatusShadow == false {
        runner.write(0x00, to: Atari7800MemoryMap.statusShadowAddress)
      }
      galagaDLLDrivenSyntheticNMILatched = false
      runner.coarseSyntheticNMIEnabled = allowCoarseSyntheticNMI
      // Xenophobe uses the coarse synthetic cadence during true blank startup,
      // but title input appears to need a DLI-aligned handoff instead of a
      // periodic NMI pulse. Promote the title-input assist onto the DLL path,
      // and keep the later gameplay latch on the same path too.
      runner.dllDrivenSyntheticNMIEnabled = allowDLLDrivenSyntheticNMI
      return
    }

    runner.automaticSyntheticStatusShadowEnabled = true
    runner.syntheticStatusShadowHoldCycles = Self.galagaSyntheticStatusShadowHoldCycles
    runner.coarseSyntheticNMIEnabled = true
    // Galaga remains on the coarse synthetic NMI path for now. The DLI handoff
    // experiments improved some phases but still introduced regressions during
    // enemy-entry gameplay, so preserve the more stable coarse mode checkpoint.
    galagaDLLDrivenSyntheticNMILatched = false
    runner.dllDrivenSyntheticNMIEnabled = false
  }

  private func xenophobeShouldLatchSyntheticStatusShadowOff() -> Bool {
    guard profile == .xenophobe else {
      return false
    }

    // Xenophobe uses the synthetic $0028 handshake to escape its earliest
    // startup loop. Latching it off at the earlier A0/0E phase skips ahead
    // through the intro path, so only disable it once the title reaches the
    // later A0/1A scene state.
    if runner.bus.read(0x0074) == 0xA0, runner.bus.read(0x0090) == 0x1A {
      return true
    }
    return false
  }

  private func xenophobeNeedsSyntheticStatusShadowDuringBlankStartup() -> Bool {
    guard profile == .xenophobe else {
      return false
    }

    guard let registers = mariaRegisters() else {
      return true
    }

    guard registers.dmaEnabled else {
      return true
    }

    if registers.ctrl == 0x7F {
      return true
    }

    let dllBase = Int(registers.displayListListPointer)
    guard dllBase > 0 else {
      return true
    }

    let dllEntries = parseMariaDisplayListList(from: dllBase, limit: 16, maxVisibleLines: 32)
    guard dllEntries.isEmpty else {
      return false
    }

    return genericTitleActivelyPollsStatusShadow()
  }

  private func xenophobeNeedsSyntheticStatusShadowDuringLatePollingLoop() -> Bool {
    guard profile == .xenophobe else {
      return false
    }

    let programCounter = runner.cpuState.registers.programCounter
    let inKnownLateLoop = programCounter == 0x9EE8 || programCounter == 0x9EEA
    guard inKnownLateLoop else {
      return false
    }

    // Only re-enable the shim once Xenophobe has promoted out of the blank
    // startup scene. This avoids reopening the broad early-loader skip path.
    guard xenophobeNeedsSyntheticStatusShadowDuringBlankStartup() == false else {
      return false
    }

    return genericTitleActivelyPollsStatusShadow()
  }

  private func xenophobeNeedsSyntheticStatusShadowDuringTitleScene() -> Bool {
    guard profile == .xenophobe else {
      return false
    }

    if xenophobeIsInTitleInputWindowScene() {
      return true
    }

    // The title/menu scene sits in the FD93-FD9F loop with a valid MARIA
    // picture, but it still expects the $0028 handshake to progress once the
    // player presses through. Keep the shim alive only for that all-zero title
    // phase and not for the later A0/0E intro/movie path.
    let control = runner.bus.read(0x003C)
    guard control == 0x40 else {
      return false
    }

    guard
      runner.bus.read(0x0074) == 0x00,
      runner.bus.read(0x0076) == 0x00,
      runner.bus.read(0x0077) == 0x00,
      runner.bus.read(0x007B) == 0x05,
      runner.bus.read(0x0090) == 0x00
    else {
      return false
    }

    return true
  }

  private func xenophobeIsInTitleInputWindowScene() -> Bool {
    guard profile == .xenophobe else {
      return false
    }

    guard runner.bus.read(0x003C) == 0x43 else {
      return false
    }

    guard
      runner.bus.read(0x0074) == 0x00,
      runner.bus.read(0x0076) == 0x00,
      runner.bus.read(0x0077) == 0x00,
      runner.bus.read(0x007B) == 0x00,
      runner.bus.read(0x007C) == 0x02,
      runner.bus.read(0x007D) == 0x02,
      runner.bus.read(0x0090) == 0x00
    else {
      return false
    }

    return true
  }

  private func xenophobeIsInDLLDrivenTitleInputScene() -> Bool {
    guard profile == .xenophobe else {
      return false
    }

    let control = runner.bus.read(0x003C)
    guard control == 0x40 || control == 0x43 else {
      return false
    }

    guard
      runner.bus.read(0x0074) == 0x00,
      runner.bus.read(0x0076) == 0x00,
      runner.bus.read(0x0077) == 0x00,
      runner.bus.read(0x0090) == 0x00
    else {
      return false
    }

    let scene = runner.bus.read(0x007B)
    guard scene == 0x05 || scene == 0x00 else {
      return false
    }

    // The 0x43/scene 0x00 combination is Xenophobe's later bad-loop state
    // around PC 9EE8/9EEA. Keep the assist for the real title/menu handoff,
    // but do not re-enable DLL-driven synthetic NMI once the game has fallen
    // into that loop.
    if control == 0x43 && scene == 0x00 {
      return false
    }

    return true
  }

  private func xenophobeIsInDLLDrivenIntroInputScene() -> Bool {
    guard profile == .xenophobe else {
      return false
    }

    let control = runner.bus.read(0x003C)
    guard control == 0x40 || control == 0x43 else {
      return false
    }

    guard
      runner.bus.read(0x0074) == 0xA0,
      runner.bus.read(0x0076) == 0x00,
      runner.bus.read(0x0077) == 0x00,
      runner.bus.read(0x007B) == 0x00
    else {
      return false
    }

    let introPhase = runner.bus.read(0x0090)
    switch control {
    case 0x40:
      return introPhase == 0x0E || introPhase == 0x1A
    case 0x43:
      return introPhase == 0x0E
    default:
      return false
    }
  }

  private func xenophobeShouldLatchDLLDrivenSyntheticNMIOn() -> Bool {
    guard profile == .xenophobe else {
      return false
    }

    // Xenophobe's early A0/0E intro path still depends on the coarse periodic
    // synthetic NMI cadence. Enabling the DLL-driven schedule there skips past
    // the title/start sequence and destabilizes the handoff into gameplay.
    // Only switch once the later gameplay-style scene state is active.
    return
      runner.bus.read(0x0074) == 0xE0
      && runner.bus.read(0x0076) == 0xA0
      && runner.bus.read(0x0077) == 0x37
      && runner.bus.read(0x0083) == 0x00
  }

  private func xenophobeAllowsCoarseSyntheticNMI() -> Bool {
    guard profile == .xenophobe else {
      return true
    }

    // Xenophobe's earliest visible intro/title path already has a valid MARIA
    // scene, but driving it with the generic coarse synthetic NMI cadence
    // skips rapidly through the title/movie flow. Keep the coarse path only
    // for the true blank-startup wait, then hand back to it once the runtime
    // has promoted into gameplay-style state.
    if xenophobeNeedsSyntheticStatusShadowDuringBlankStartup() {
      return true
    }

    if xenophobeIsInTitleInputWindowScene(), xenophobeTitleSceneNeedsCoarseSyntheticNMI() {
      return true
    }

    if runner.bus.read(0x0076) == 0xA0, runner.bus.read(0x0077) == 0x37 {
      return true
    }

    return false
  }

  private func xenophobeTitleSceneNeedsCoarseSyntheticNMI() -> Bool {
    xenophobeTitleSceneInputAssistActive()
  }

  @discardableResult
  private func xenophobeTitleSceneInputAssistActive() -> Bool {
    guard profile == .xenophobe else {
      return false
    }

    let hasActiveInput =
      inputState.up || inputState.down || inputState.left || inputState.right
      || inputState.button1 || inputState.button2
      || inputState.start1 || inputState.start2 || inputState.pause
      || start1PulseFramesRemaining > 0 || start2PulseFramesRemaining > 0

    if hasActiveInput {
      xenophobeTitleInputCoarseNMIFramesRemaining = max(
        xenophobeTitleInputCoarseNMIFramesRemaining,
        Self.xenophobeTitleInputCoarseNMIHoldFrames
      )
      return true
    }

    if xenophobeTitleInputCoarseNMIFramesRemaining > 0 {
      xenophobeTitleInputCoarseNMIFramesRemaining -= 1
      return true
    }

    return false
  }

  private func xenophobeAllowsDLLDrivenSyntheticNMI() -> Bool {
    guard profile == .xenophobe else {
      return false
    }

    if xenophobeDLLDrivenSyntheticNMILatched {
      return true
    }

    if xenophobeIsInDLLDrivenTitleInputScene(),
      xenophobeTitleSceneInputAssistActive()
    {
      return true
    }

    if xenophobeIsInDLLDrivenIntroInputScene(),
      xenophobeTitleSceneInputAssistActive()
    {
      return true
    }

    return false
  }

  private func genericTitleNeedsSyntheticStatusShadow() -> Bool {
    guard let registers = mariaRegisters() else {
      return true
    }

    guard registers.dmaEnabled else {
      return true
    }

    guard registers.ctrl != 0x7F else {
      return true
    }

    let dllBase = Int(registers.displayListListPointer)
    guard dllBase > 0 else {
      return true
    }

    let dllEntries = parseMariaDisplayListList(from: dllBase, limit: 16, maxVisibleLines: 32)
    if dllEntries.isEmpty {
      return true
    }

    return genericTitleActivelyPollsStatusShadow()
  }

  private func genericTitleActivelyPollsStatusShadow() -> Bool {
    let programCounter = runner.cpuState.registers.programCounter
    return isStatusShadowPollingLoop(at: programCounter)
      || (programCounter >= 2 && isStatusShadowPollingLoop(at: programCounter &- 2))
  }

  private func isStatusShadowPollingLoop(at bitProgramCounter: UInt16) -> Bool {
    guard
      runner.bus.read(bitProgramCounter) == 0x24,  // BIT zp
      runner.bus.read(bitProgramCounter &+ 1)
        == UInt8(Atari7800MemoryMap.statusShadowAddress & 0x00FF)
    else {
      return false
    }

    let branchProgramCounter = bitProgramCounter &+ 2
    let branchOpcode = runner.bus.read(branchProgramCounter)
    guard isRelativeBranchOpcode(branchOpcode) else {
      return false
    }

    let offset = Int(Int8(bitPattern: runner.bus.read(branchProgramCounter &+ 1)))
    let branchBase = Int(branchProgramCounter &+ 2)
    let branchTarget = UInt16((branchBase + offset) & 0xFFFF)
    return branchTarget == bitProgramCounter
  }

  private func isRelativeBranchOpcode(_ opcode: UInt8) -> Bool {
    switch opcode {
    case 0x10, 0x30, 0x50, 0x70, 0x90, 0xB0, 0xD0, 0xF0:
      return true
    default:
      return false
    }
  }

  private func updateGalagaStartupStability() {
    guard profile == .galaga else {
      galagaStableMariaFrameCount = 0
      galagaEscapedLoaderLoopFrameCount = 0
      galagaDLLDrivenSyntheticNMILatched = false
      return
    }

    if galagaHasStableMariaStartupState() {
      galagaStableMariaFrameCount += 1
    } else {
      galagaStableMariaFrameCount = 0
    }

    if galagaHasEscapedLoaderLoop() {
      galagaEscapedLoaderLoopFrameCount += 1
    } else {
      galagaEscapedLoaderLoopFrameCount = 0
    }
  }

  private func galagaHasStableMariaStartupState() -> Bool {
    let control = runner.bus.read(0x003C)
    let displayListListPointer =
      (UInt16(runner.bus.read(0x002C)) << 8) | UInt16(runner.bus.read(0x0030))
    return control == 0x40 && displayListListPointer != 0
  }

  private func galagaHasReachedPostStartupNMIState() -> Bool {
    let mariaPhase = runner.bus.read(0x0076)
    let mariaSubphase = runner.bus.read(0x0077)
    let galagaStateA = runner.bus.read(0x1E59)
    let galagaStateB = runner.bus.read(0x1E5A)

    guard mariaPhase == 0xAB else {
      return false
    }

    guard mariaSubphase == 0x08 || mariaSubphase == 0x00 else {
      return false
    }

    switch (galagaStateA, galagaStateB) {
    case (0xDE, 0x52), (0xC7, 0x3B):
      return true
    default:
      return false
    }
  }

  private func galagaHasEscapedLoaderLoop() -> Bool {
    let programCounter = runner.cpuState.registers.programCounter
    switch programCounter {
    case 0x8098, 0x809A, 0x82FE, 0x8300:
      return false
    default:
      return true
    }
  }

  private func galagaIsSafeToLatchDLLDrivenNMI() -> Bool {
    let programCounter = runner.cpuState.registers.programCounter
    if programCounter == 0x82FE || programCounter == 0x8300 {
      return false
    }

    let galagaStateA = runner.bus.read(0x1E59)
    let galagaStateB = runner.bus.read(0x1E5A)
    if galagaStateA == 0xFC && galagaStateB == 0x48 {
      return false
    }

    return true
  }

  private func watchedWriteSnapshot() -> [UInt16: UInt8] {
    var snapshot: [UInt16: UInt8] = [:]
    for address in Self.watchedWriteAddresses {
      snapshot[address] = runner.bus.read(address)
    }
    return snapshot
  }

  private func updateGenericControlFlowArm(using inputState: RuntimeInputState) {
    guard profile == .generic || profile == .xenophobe else {
      genericB1TraceStepsRemaining = 0
      previousGenericTraceInputState = inputState
      return
    }

    let armedInputBecameActive =
      (inputState.button1 && previousGenericTraceInputState.button1 == false)
      || (inputState.button2 && previousGenericTraceInputState.button2 == false)
      || (inputState.start1 && previousGenericTraceInputState.start1 == false)
      || (inputState.start2 && previousGenericTraceInputState.start2 == false)
      || (inputState.pause && previousGenericTraceInputState.pause == false)
      || (inputState.up && previousGenericTraceInputState.up == false)
      || (inputState.down && previousGenericTraceInputState.down == false)
      || (inputState.left && previousGenericTraceInputState.left == false)
      || (inputState.right && previousGenericTraceInputState.right == false)

    if armedInputBecameActive {
      genericB1TraceStepsRemaining = Self.genericB1TraceStepBudget
    }
    previousGenericTraceInputState = inputState
  }

  private func appendRecentProgramCounter(_ programCounter: UInt16) {
    recentProgramCounters.append(programCounter)
    if recentProgramCounters.count > Self.recentProgramCounterLimit {
      recentProgramCounters.removeFirst(
        recentProgramCounters.count - Self.recentProgramCounterLimit
      )
    }
  }

  private func recordWatchedWriteChanges(
    from previousSnapshot: [UInt16: UInt8],
    to currentSnapshot: [UInt16: UInt8],
    programCounter: UInt16,
    frameNumber: UInt64
  ) {
    for address in Self.watchedWriteAddresses {
      guard
        let oldValue = previousSnapshot[address],
        let newValue = currentSnapshot[address],
        oldValue != newValue
      else {
        continue
      }

      watchedWrites.append(
        WatchedWriteEvent(
          frameNumber: frameNumber,
          programCounter: programCounter,
          address: address,
          oldValue: oldValue,
          newValue: newValue
        )
      )
    }

    if watchedWrites.count > Self.watchedWriteLimit {
      watchedWrites.removeFirst(watchedWrites.count - Self.watchedWriteLimit)
    }
  }

  private func maybeRecordGenericControlFlow(
    frameNumber: UInt64,
    scanline: Int,
    inputState: RuntimeInputState,
    programCounter: UInt16
  ) {
    guard profile == .generic || profile == .xenophobe else {
      return
    }

    let enteredBadLoop = programCounter == 0x9EE8 || programCounter == 0x9EEA
    let inXenophobeTitleLoop = (0xFD93...0xFD9F).contains(programCounter)
    let shouldTraceWindow = genericB1TraceStepsRemaining > 0
    let inXenophobeTitleNMIHandler =
      profile == .xenophobe && shouldTraceWindow && (0xF6B8...0xF6E8).contains(programCounter)
    let transfer = runner.decodedControlTransferProvenance(at: programCounter)

    let titleInputActive =
      inputState.button1 || inputState.button2 || inputState.start1 || inputState.start2
    let shouldRecordTitleLoop =
      inXenophobeTitleLoop && (titleInputActive || transfer != nil || shouldTraceWindow)

    guard enteredBadLoop || inXenophobeTitleNMIHandler || shouldTraceWindow || shouldRecordTitleLoop
    else {
      return
    }

    let kind: String
    if enteredBadLoop {
      kind =
        genericSuspiciousProgramCounters.insert(programCounter).inserted
        ? "bad_loop" : "bad_loop_repeat"
    } else if inXenophobeTitleNMIHandler {
      kind =
        inputState.button1 || inputState.button2 ? "title_nmi_handler_live" : "title_nmi_handler"
    } else if inXenophobeTitleLoop {
      if transfer != nil {
        kind = "title_transfer"
      } else if titleInputActive {
        kind = "title_input_live"
      } else if shouldTraceWindow {
        kind = "title_input_window"
      } else {
        kind =
          genericSuspiciousProgramCounters.insert(programCounter).inserted
          ? "title_loop"
          : "title_loop_repeat"
      }
    } else if transfer != nil {
      kind = inputState.button1 ? "b1_transfer_live" : "b1_transfer_window"
    } else {
      kind = inputState.button1 ? "b1_window_live" : "b1_window"
    }

    let registers = runner.cpuState.registers
    let stackBytes = runner.stackSnapshot()
    let resetVector = UInt16(runner.bus.read(0xFFFC)) | (UInt16(runner.bus.read(0xFFFD)) << 8)
    let nmiVector = UInt16(runner.bus.read(0xFFFA)) | (UInt16(runner.bus.read(0xFFFB)) << 8)
    let irqVector = UInt16(runner.bus.read(0xFFFE)) | (UInt16(runner.bus.read(0xFFFF)) << 8)
    let trackedState = genericTrackedStateSummary()
    let syntheticContext = genericSyntheticNMIContextSummary()

    genericControlFlowEvents.append(
      GenericControlFlowEvent(
        frameNumber: frameNumber,
        scanline: scanline,
        programCounter: programCounter,
        opcode: runner.bus.read(programCounter),
        operand1: runner.bus.read(programCounter &+ 1),
        operand2: runner.bus.read(programCounter &+ 2),
        accumulator: registers.accumulator,
        xRegister: registers.x,
        yRegister: registers.y,
        status: registers.status,
        stackPointer: registers.stackPointer,
        cycleCount: registers.cycleCount,
        kind: kind,
        stackBytes: stackBytes,
        resetVector: resetVector,
        nmiVector: nmiVector,
        irqVector: irqVector,
        trackedState: trackedState,
        transferSummary: transfer?.detail ?? "",
        syntheticNMIContext: syntheticContext
      )
    )

    if genericControlFlowEvents.count > Self.genericControlFlowTraceLimit {
      genericControlFlowEvents.removeFirst(
        genericControlFlowEvents.count - Self.genericControlFlowTraceLimit
      )
    }

    if genericB1TraceStepsRemaining > 0 {
      genericB1TraceStepsRemaining -= 1
    }
  }

  private func genericSyntheticNMIContextSummary() -> String {
    let recentEvents = runner.recentSyntheticNMIEvents.suffix(3).map { event in
      "\(event.kind)@\(event.cycleCount):\(formatHex16(event.targetAddress))"
    }.joined(separator: ",")
    return recentEvents.isEmpty ? "none" : recentEvents
  }

  private func genericTrackedStateSummary() -> String {
    let addresses: [UInt16] = [
      0x0028, 0x007B, 0x007C, 0x007D, 0x007E, 0x007F, 0x0083, 0x0085, 0x0086, 0x0090,
    ]
    return addresses.map { address in
      "\(formatHex16(address))=\(formatHex8(runner.bus.read(address)))"
    }.joined(separator: ",")
  }

  private func maybeRecordGalagaTrace(
    frameNumber: UInt64,
    scanline: Int,
    registers mariaRegisters: MariaRegisters?,
    programCounter: UInt16
  ) {
    guard profile == .galaga, shouldTraceGalaga(programCounter: programCounter) else {
      return
    }

    let registers = runner.cpuState.registers
    let trackedAddresses: [UInt16] = [
      0x0028, 0x002C, 0x0030, 0x0034,
      0x00AE,
      0x0280, 0x0281, 0x0282, 0x0283,
      0x0074, 0x0076, 0x0077, 0x0083, 0x0090,
      0x00E5, 0x00E7,
      0x1E59, 0x1E5A,
      0x2720, 0x2721, 0x2722, 0x2723,
    ]
    var trackedZeroPage: [UInt16: UInt8] = [:]
    for address in trackedAddresses {
      trackedZeroPage[address] = runner.bus.read(address)
    }

    let activeZone = galagaActiveMariaZone(for: scanline, registers: mariaRegisters)
    let activeEntryAddress: UInt16?
    if let activeZone, let dllPointer = mariaRegisters?.displayListListPointer {
      activeEntryAddress = dllPointer &+ UInt16(activeZone.index * 3)
    } else {
      activeEntryAddress = nil
    }
    let activeObjectSummary = galagaActiveMariaObjectSummary(for: activeZone)

    galagaTraceEvents.append(
      GalagaTraceEvent(
        frameNumber: frameNumber,
        scanline: scanline,
        programCounter: programCounter,
        opcode: runner.bus.read(programCounter),
        operand1: runner.bus.read(programCounter &+ 1),
        operand2: runner.bus.read(programCounter &+ 2),
        accumulator: registers.accumulator,
        xRegister: registers.x,
        yRegister: registers.y,
        status: registers.status,
        cycleCount: registers.cycleCount,
        activeDLLZoneIndex: activeZone?.index,
        activeDLLEntryAddress: activeEntryAddress,
        activeDisplayListAddress: activeZone?.entry.displayListAddress,
        activeDLLZoneHeight: activeZone?.entry.zoneHeight,
        activeDLLZoneLine: activeZone?.lineInZone,
        activeDLLZoneGeneratesDLI: activeZone?.entry.generatesDLI,
        activeDLLObjectSummary: activeObjectSummary,
        trackedZeroPage: trackedZeroPage,
        detail: galagaTraceDetail(
          programCounter: programCounter,
          registers: registers
        )
      )
    )
    if galagaTraceEvents.count > Self.galagaTraceLimit {
      galagaTraceEvents.removeFirst(galagaTraceEvents.count - Self.galagaTraceLimit)
    }
  }

  private func shouldTraceGalaga(programCounter: UInt16) -> Bool {
    switch programCounter {
    case 0xB15D...0xB170, 0xB28E...0xB299, 0xB5D7...0xB610, 0xD0D8...0xD128:
      return true
    default:
      return false
    }
  }

  private func galagaActiveMariaZone(
    for screenLine: Int,
    registers: MariaRegisters?
  ) -> (index: Int, entry: MariaDisplayListListEntry, lineInZone: Int)? {
    guard let registers else {
      return nil
    }

    let entries = parseMariaDisplayListList(from: Int(registers.displayListListPointer), limit: 64)
    var accumulatedLines = 0
    for (index, entry) in entries.enumerated() {
      let zoneHeight = max(1, min(16, entry.zoneHeight))
      let nextAccumulatedLines = accumulatedLines + zoneHeight
      if screenLine < nextAccumulatedLines {
        return (index, entry, screenLine - accumulatedLines)
      }
      accumulatedLines = nextAccumulatedLines
    }

    return nil
  }

  private func galagaPreviousMariaZone(
    for activeZone: (index: Int, entry: MariaDisplayListListEntry, lineInZone: Int)?,
    registers: MariaRegisters?
  ) -> (index: Int, entry: MariaDisplayListListEntry)? {
    guard
      let registers,
      let activeZone,
      activeZone.index > 0
    else {
      return nil
    }

    let entries = parseMariaDisplayListList(from: Int(registers.displayListListPointer), limit: 64)
    guard activeZone.index - 1 < entries.count else {
      return nil
    }

    return (activeZone.index - 1, entries[activeZone.index - 1])
  }

  private func galagaActiveMariaObjectSummary(
    for activeZone: (index: Int, entry: MariaDisplayListListEntry, lineInZone: Int)?
  ) -> String {
    guard let activeZone else {
      return ""
    }

    let objects = parseMariaDisplayList(
      from: Int(activeZone.entry.displayListAddress),
      initialWriteMode: mariaWriteModeState
    ).objects
    guard objects.isEmpty == false else {
      return "objects[none]"
    }

    let summary = objects.prefix(4).enumerated().map { index, object in
      "#\(index):data=\(formatHex16(object.dataAddress)) x=\(formatHex8(object.horizontalPosition)) w=\(object.widthBytes) p=\(object.paletteIndex) i=\(object.indirect ? 1 : 0) wm=\(object.writeMode ? 1 : 0)"
    }.joined(separator: " ")
    return "objects[\(summary)]"
  }

  private func galagaTraceDetail(
    programCounter: UInt16,
    registers: CPURegisters
  ) -> String {
    let opcode = runner.bus.read(programCounter)
    let operand1 = runner.bus.read(programCounter &+ 1)
    let operand2 = runner.bus.read(programCounter &+ 2)

    switch opcode {
    case 0xA5:
      return "load zp[\(formatHex8(operand1))]=\(formatHex8(runner.bus.read(UInt16(operand1))))"
    case 0x85:
      return "store zp[\(formatHex8(operand1))]=\(formatHex8(registers.accumulator))"
    case 0xB9:
      let base = UInt16(operand1) | (UInt16(operand2) << 8)
      let address = base &+ UInt16(registers.y)
      return
        "read [\(formatHex16(address))]=\(formatHex8(runner.bus.read(address))) from \(formatHex16(base))+Y"
    case 0xC0:
      let result = Int(registers.y) - Int(operand1)
      let negative = result < 0
      let zero = (UInt8(truncatingIfNeeded: result) == 0)
      return
        "cmp Y=\(formatHex8(registers.y)) with #\(formatHex8(operand1)) -> N=\(negative ? 1 : 0) Z=\(zero ? 1 : 0)"
    case 0xE6:
      let address = UInt16(operand1)
      return "inc zp[\(formatHex8(operand1))] from \(formatHex8(runner.bus.read(address)))"
    case 0xF0:
      let offset = Int(Int8(bitPattern: operand1))
      let target = UInt16(truncatingIfNeeded: Int(programCounter) + 2 + offset)
      return "beq \(formatHex16(target)) if Z=1 (P=\(formatHex8(registers.status)))"
    case 0x30:
      let offset = Int(Int8(bitPattern: operand1))
      let target = UInt16(truncatingIfNeeded: Int(programCounter) + 2 + offset)
      return "bmi \(formatHex16(target)) if N=1 (P=\(formatHex8(registers.status)))"
    case 0x10:
      let offset = Int(Int8(bitPattern: operand1))
      let target = UInt16(truncatingIfNeeded: Int(programCounter) + 2 + offset)
      return "bpl \(formatHex16(target)) if N=0 (P=\(formatHex8(registers.status)))"
    case 0x50:
      let offset = Int(Int8(bitPattern: operand1))
      let target = UInt16(truncatingIfNeeded: Int(programCounter) + 2 + offset)
      return "bvc \(formatHex16(target)) if V=0 (P=\(formatHex8(registers.status)))"
    case 0x2C:
      let address = UInt16(operand1) | (UInt16(operand2) << 8)
      return "bit [\(formatHex16(address))]=\(formatHex8(runner.bus.read(address)))"
    case 0x49:
      return "eor #\(formatHex8(operand1))"
    case 0x4A:
      return "lsr A=\(formatHex8(registers.accumulator))"
    case 0xA0:
      return "ldy #\(formatHex8(operand1))"
    case 0xC8:
      return "iny from \(formatHex8(registers.y))"
    default:
      return ""
    }
  }

  @discardableResult
  public func warmUpForInteractiveUse() throws -> VideoFrame {
    let totalFrames = profile.interactiveWarmupFrames
    guard totalFrames > 0 else {
      return renderCurrentFrame()
    }

    var lastFrame = renderCurrentFrame()
    for _ in 0..<totalFrames where !runner.cpuState.isHalted {
      lastFrame = try advanceFrame()
    }

    return lastFrame
  }

  private func renderFrame() -> VideoFrame {
    let width = Self.frameWidth
    let height = Self.frameHeight
    var pixels = Array(repeating: UInt8(0), count: width * height * 4)
    let frameSource = resolveFrameSource()
    resetCurrentRenderedStats()

    if renderMariaFrame(
      into: &pixels,
      width: width,
      height: height,
      registersOverride: lastRenderedMariaRegisters,
      registersByLineOverride: lastRenderedMariaRegistersByLine,
      busSnapshotsByLineOverride: lastRenderedMariaBusSnapshotsByLine
    ) {
      lastStableMariaRegisters = lastRenderedMariaRegisters
      lastStableMariaRegistersByLine = lastRenderedMariaRegistersByLine
      lastStableMariaBusSnapshotsByLine = lastRenderedMariaBusSnapshotsByLine
      return finalizeRenderedFrame(width: width, height: height, pixels: pixels)
    }

    if lastStableMariaRegisters != nil || lastStableMariaRegistersByLine.isEmpty == false {
      pixels = Array(repeating: UInt8(0), count: width * height * 4)
      resetCurrentRenderedStats()
      if renderMariaFrame(
        into: &pixels,
        width: width,
        height: height,
        registersOverride: lastStableMariaRegisters,
        registersByLineOverride: lastStableMariaRegistersByLine,
        busSnapshotsByLineOverride: lastStableMariaBusSnapshotsByLine
      ) {
        return finalizeRenderedFrame(width: width, height: height, pixels: pixels)
      }
    }

    switch profile {
    case .asteroids:
      renderBitplaneFrame(
        into: &pixels,
        width: width,
        height: height,
        source: frameSource,
        foreground: (144, 255, 192, 255),
        background: (2, 6, 8, 255)
      )
    case .galaga:
      renderGalagaDisplayListFrame(
        into: &pixels,
        width: width,
        height: height,
        source: frameSource,
        accent: (255, 228, 128, 255),
        background: (8, 8, 18, 255)
      )
    case .generic, .xenophobe:
      renderBitplaneFrame(
        into: &pixels,
        width: width,
        height: height,
        source: frameSource,
        foreground: (180, 220, 255, 255),
        background: (6, 6, 10, 255)
      )
    }

    if profile.showsDebugOverlay {
      drawInputIndicators(into: &pixels, width: width, height: height)
    }

    return finalizeRenderedFrame(width: width, height: height, pixels: pixels)
  }

  private func finalizeRenderedFrame(width: Int, height: Int, pixels: [UInt8]) -> VideoFrame {
    let sample = sampledRenderedPixels(from: pixels, limit: 256)
    lastRenderedFrameChecksum = sampledRenderedPixelChecksum(sample)
    if previousRenderedPixelSample.count == sample.count {
      lastRenderedFrameChangedSamples = zip(previousRenderedPixelSample, sample).reduce(into: 0) {
        if $1.0 != $1.1 {
          $0 += 1
        }
      }
    } else {
      lastRenderedFrameChangedSamples = sample.count
    }
    previousRenderedPixelSample = sample
    let lineChecksums = renderedLineChecksums(from: pixels, width: width, height: height)
    if previousRenderedLineChecksums.count == lineChecksums.count {
      let changedLines = zip(previousRenderedLineChecksums, lineChecksums).enumerated().compactMap {
        index, pair in pair.0 != pair.1 ? index : nil
      }
      lastRenderedChangedLineCount = changedLines.count
      lastRenderedChangedLines = Array(changedLines.prefix(12))
    } else {
      lastRenderedChangedLineCount = lineChecksums.count
      lastRenderedChangedLines = Array(lineChecksums.indices.prefix(12))
    }
    previousRenderedLineChecksums = lineChecksums
    lastRenderedObjectLineCount = currentRenderedObjectLineCount
    lastRenderedObjectCount = currentRenderedObjectCount
    lastRenderedDataByteCount = currentRenderedDataByteCount
    lastRenderedObjectLines = Array(currentRenderedObjectLines.prefix(12))
    lastRenderedCommittedLineCount = currentRenderedCommittedLineCount
    lastRenderedCommittedLines = Array(currentRenderedCommittedLines.prefix(12))
    lastRenderedSourceChecksum = currentRenderedSourceChecksum
    return VideoFrame(width: width, height: height, pixels: pixels, frameNumber: frameNumber)
  }

  private func resetCurrentRenderedStats() {
    currentRenderedObjectLineCount = 0
    currentRenderedObjectCount = 0
    currentRenderedDataByteCount = 0
    currentRenderedObjectLines = []
    currentRenderedCommittedLineCount = 0
    currentRenderedCommittedLines = []
    currentRenderedSourceChecksum = 0xcbf2_9ce4_8422_2325
  }

  private func sampledRenderedPixels(from pixels: [UInt8], limit: Int) -> [UInt8] {
    guard pixels.isEmpty == false, limit > 0 else {
      return []
    }
    let step = max(1, pixels.count / limit)
    var sample: [UInt8] = []
    sample.reserveCapacity(limit)
    var index = 0
    while index < pixels.count, sample.count < limit {
      sample.append(pixels[index])
      index += step
    }
    return sample
  }

  private func sampledRenderedPixelChecksum(_ sample: [UInt8]) -> UInt64 {
    sample.reduce(UInt64(0xcbf2_9ce4_8422_2325)) { partial, byte in
      (partial ^ UInt64(byte)) &* 0x100_0000_01b3
    }
  }

  private func renderedLineChecksums(from pixels: [UInt8], width: Int, height: Int) -> [UInt64] {
    guard width > 0, height > 0 else {
      return []
    }
    let bytesPerLine = width * 4
    let step = max(4, bytesPerLine / 64)
    return (0..<height).map { y in
      let start = y * bytesPerLine
      let end = min(start + bytesPerLine, pixels.count)
      var checksum = UInt64(0xcbf2_9ce4_8422_2325)
      var index = start
      while index < end {
        checksum = (checksum ^ UInt64(pixels[index])) &* 0x100_0000_01b3
        index += step
      }
      return checksum
    }
  }

  private func renderedLineChecksum(
    from pixels: [UInt8],
    width: Int,
    height: Int,
    y: Int
  ) -> UInt64 {
    guard width > 0, height > 0, y >= 0, y < height else {
      return 0
    }
    let bytesPerLine = width * 4
    let start = y * bytesPerLine
    let end = min(start + bytesPerLine, pixels.count)
    let step = max(4, bytesPerLine / 64)
    var checksum = UInt64(0xcbf2_9ce4_8422_2325)
    var index = start
    while index < end {
      checksum = (checksum ^ UInt64(pixels[index])) &* 0x100_0000_01b3
      index += step
    }
    return checksum
  }

  private func mixRenderedSourceByte(_ byte: UInt8) {
    currentRenderedSourceChecksum =
      (currentRenderedSourceChecksum ^ UInt64(byte)) &* 0x100_0000_01b3
  }

  private func renderMariaFrame(
    into pixels: inout [UInt8],
    width: Int,
    height: Int,
    registersOverride: MariaRegisters? = nil,
    registersByLineOverride: [MariaRegisters?] = [],
    busSnapshotsByLineOverride: [MariaRenderBusSnapshot?]? = nil
  ) -> Bool {
    let lineSnapshots = registersByLineOverride
    if lineSnapshots.isEmpty == false {
      return renderMariaFrameUsingLineSnapshots(
        into: &pixels,
        width: width,
        height: height,
        fallbackRegisters: registersOverride ?? mariaRegisters(),
        lineSnapshots: lineSnapshots,
        lineBusSnapshots: busSnapshotsByLineOverride ?? lastRenderedMariaBusSnapshotsByLine
      )
    }

    guard let registers = registersOverride ?? mariaRegisters(), registers.dmaEnabled else {
      return false
    }

    let dllBase = Int(registers.displayListListPointer)
    guard dllBase > 0 else {
      return false
    }

    fillRect(
      into: &pixels,
      width: width,
      height: height,
      xStart: 0,
      xEnd: width,
      yStart: 0,
      yEnd: height,
      color: color(from: registers.backgroundColor)
    )

    let dllEntries = parseMariaDisplayListList(from: dllBase, limit: 64)
    guard !dllEntries.isEmpty else {
      return false
    }

    let visibleScanlines = height
    var screenLine = 0
    var currentWriteMode = mariaWriteModeState

    for entry in dllEntries where screenLine < visibleScanlines {
      let zoneHeight = max(1, min(16, entry.zoneHeight))
      for lineInZone in 0..<zoneHeight where screenLine < visibleScanlines {
        currentWriteMode = renderMariaZoneLine(
          entry: entry,
          lineInZone: lineInZone,
          screenLine: screenLine,
          registers: registers,
          initialWriteMode: currentWriteMode,
          into: &pixels,
          width: width,
          height: height
        )
        screenLine += 1
      }
    }

    mariaWriteModeState = currentWriteMode
    return screenLine > 0
  }

  private func renderMariaFrameUsingLineSnapshots(
    into pixels: inout [UInt8],
    width: Int,
    height: Int,
    fallbackRegisters: MariaRegisters?,
    lineSnapshots: [MariaRegisters?],
    lineBusSnapshots: [MariaRenderBusSnapshot?]
  ) -> Bool {
    let snapshotCount = min(height, lineSnapshots.count)
    guard snapshotCount > 0 else {
      return false
    }

    guard
      let frameRegisters = lineSnapshots.first(where: { $0?.dmaEnabled == true })
        ?? fallbackRegisters
    else {
      return false
    }

    let galagaFrameRegisters: MariaRegisters?
    if profile == .galaga {
      let candidateRegisters = dominantGalagaRegisters(
        from: Array(lineSnapshots.prefix(snapshotCount)),
        fallback: frameRegisters
      )
      let visiblePointers = Set(
        lineSnapshots
          .prefix(snapshotCount)
          .compactMap { snapshot -> UInt16? in
            guard let snapshot, snapshot.dmaEnabled else {
              return nil
            }
            return snapshot.displayListListPointer
          }
      )
      if visiblePointers.count > 1,
        let latchedRegisters = galagaLatchedRenderRegisters,
        visiblePointers.contains(latchedRegisters.displayListListPointer)
      {
        galagaFrameRegisters = latchedRegisters
      } else {
        galagaFrameRegisters = candidateRegisters
      }
    } else {
      galagaFrameRegisters = nil
    }

    let latchedDisplayListListPointer =
      lineSnapshots
      .prefix(snapshotCount)
      .compactMap { snapshot -> UInt16? in
        guard let snapshot, snapshot.dmaEnabled else {
          return nil
        }
        return snapshot.displayListListPointer
      }
      .first
      ?? fallbackRegisters?.displayListListPointer

    var renderedAnyLine = false
    var currentWriteMode = profile == .galaga ? false : mariaWriteModeState
    var dllEntryCache: [UInt16: [MariaDisplayListListEntry]] = [:]
    for screenLine in 0..<snapshotCount {
      let lineRegistersForBackground =
        lineSnapshots[screenLine]
        ?? fallbackRegisters
        ?? galagaFrameRegisters
        ?? frameRegisters
      fillRect(
        into: &pixels,
        width: width,
        height: height,
        xStart: 0,
        xEnd: width,
        yStart: Self.mariaVisibleTop + screenLine,
        yEnd: Self.mariaVisibleTop + screenLine + 1,
        color: color(from: lineRegistersForBackground.backgroundColor)
      )

      let registers: MariaRegisters
      let dllEntries: [MariaDisplayListListEntry]
      if profile == .galaga {
        if screenLine < lineBusSnapshots.count {
          currentMariaRenderBusSnapshot = lineBusSnapshots[screenLine]
        } else {
          currentMariaRenderBusSnapshot = nil
        }
        guard let lineRegisters = lineSnapshots[screenLine] ?? fallbackRegisters,
          lineRegisters.dmaEnabled
        else {
          continue
        }
        guard let stableRegisters = galagaFrameRegisters else {
          continue
        }
        // MARIA latches DPPH/DPPL at the beginning of the visible frame rather
        // than treating them as a live per-scanline DLL cursor. Importing the
        // scanline snapshot's DLL pointer builds hybrid Galaga scenes from the
        // wrong frame when the game prepares the next DLL mid-screen.
        registers = stableRegisters
        let dllBase = Int(registers.displayListListPointer)
        guard dllBase > 0 else {
          continue
        }
        dllEntries = parseMariaDisplayListList(from: dllBase, limit: 64)
        guard dllEntries.isEmpty == false else {
          continue
        }
      } else {
        if screenLine < lineBusSnapshots.count {
          currentMariaRenderBusSnapshot = lineBusSnapshots[screenLine]
        } else {
          currentMariaRenderBusSnapshot = nil
        }
        guard let lineRegisters = lineSnapshots[screenLine] ?? fallbackRegisters,
          lineRegisters.dmaEnabled
        else {
          continue
        }
        let dllPointer = latchedDisplayListListPointer ?? lineRegisters.displayListListPointer
        registers = lineRegisters.withDisplayListListPointer(dllPointer)
        guard dllPointer != 0 else {
          continue
        }
        if let cachedEntries = dllEntryCache[dllPointer] {
          dllEntries = cachedEntries
        } else {
          let parsedEntries = parseMariaDisplayListList(from: Int(dllPointer), limit: 64)
          guard parsedEntries.isEmpty == false else {
            continue
          }
          dllEntryCache[dllPointer] = parsedEntries
          dllEntries = parsedEntries
        }
      }

      guard let activeZone = mariaZone(for: screenLine, entries: dllEntries) else {
        continue
      }

      currentWriteMode = renderMariaZoneLine(
        entry: activeZone.entry,
        lineInZone: activeZone.lineInZone,
        screenLine: screenLine,
        registers: registers,
        initialWriteMode: currentWriteMode,
        into: &pixels,
        width: width,
        height: height
      )
      renderedAnyLine = true
    }

    currentMariaRenderBusSnapshot = nil
    if profile == .galaga, renderedAnyLine {
      galagaLatchedRenderRegisters = galagaFrameRegisters
    }
    mariaWriteModeState = currentWriteMode
    return renderedAnyLine
  }

  private func dominantGalagaRegisters(
    from snapshots: [MariaRegisters?],
    fallback: MariaRegisters
  ) -> MariaRegisters {
    // Galaga can start preparing the next frame's DLL mid-screen. MARIA uses
    // the DLL pointer latched at the beginning of the visible frame, so prefer
    // the first visible DMA-enabled snapshot instead of the most frequent one.
    for case let registers? in snapshots where registers.dmaEnabled {
      return registers
    }

    return fallback
  }

  private func mariaZone(
    for screenLine: Int,
    entries: [MariaDisplayListListEntry]
  ) -> (entry: MariaDisplayListListEntry, lineInZone: Int)? {
    var accumulatedLines = 0
    for entry in entries {
      let zoneHeight = max(1, min(16, entry.zoneHeight))
      let nextAccumulatedLines = accumulatedLines + zoneHeight
      if screenLine < nextAccumulatedLines {
        return (entry, screenLine - accumulatedLines)
      }
      accumulatedLines = nextAccumulatedLines
    }
    return nil
  }

  private func buildMariaSummary(frameSource: FrameSource, registers: MariaRegisters? = nil)
    -> String
  {
    guard let registers = registers ?? mariaRegisters() else {
      return "MARIA unavailable"
    }

    let dllBase = Int(registers.displayListListPointer)
    let dllEntries = parseMariaDisplayListList(from: dllBase, limit: 8)
    let dllSummary = dllEntries.prefix(4).enumerated().map { index, entry in
      "#\(index):dll=\(formatHex16(entry.displayListAddress)) h=\(entry.zoneHeight) off=\(formatHex8(entry.offset)) h16=\(entry.holey16 ? 1 : 0) h8=\(entry.holey8 ? 1 : 0)"
    }.joined(separator: " ")

    let objectSummary: String
    if let firstEntry = dllEntries.first {
      let objects = parseMariaDisplayList(
        from: Int(firstEntry.displayListAddress),
        initialWriteMode: mariaWriteModeState
      ).objects
      objectSummary = objects.prefix(4).enumerated().map { index, object in
        "#\(index):data=\(formatHex16(object.dataAddress)) x=\(formatHex8(object.horizontalPosition)) w=\(object.widthBytes) p=\(object.paletteIndex) i=\(object.indirect ? 1 : 0) wm=\(object.writeMode ? 1 : 0)"
      }.joined(separator: " ")
    } else {
      objectSummary = "no display list entries"
    }

    return [
      "ctrl=\(formatHex8(registers.ctrl))",
      "mode=\(registers.displayMode(for: false).description)",
      "dll=\(formatHex16(registers.displayListListPointer))",
      "charbase=\(formatHex8(registers.charbase))",
      "frame=\(formatHex16(UInt16(truncatingIfNeeded: frameSource.baseAddress)))",
      "entries[\(dllEntries.count)] \(dllSummary)",
      "objects \(objectSummary)",
    ].joined(separator: " | ")
  }

  private func buildMariaBytesSummary(frameSource: FrameSource, registers: MariaRegisters? = nil)
    -> String
  {
    guard let registers = registers ?? mariaRegisters() else {
      return "MARIA bytes unavailable"
    }

    let dllBase = Int(registers.displayListListPointer)
    let dllBytes = (0..<12).map { offset in
      formatHex8(runner.bus.read(UInt16((dllBase + offset) & 0xFFFF)))
    }.joined(separator: " ")

    let dllEntries = parseMariaDisplayListList(from: dllBase, limit: 1)
    let displayListBytes: String
    if let first = dllEntries.first {
      let base = Int(first.displayListAddress)
      _ = parseMariaDisplayList(from: base, initialWriteMode: mariaWriteModeState)
      displayListBytes = (0..<20).map { offset in
        formatHex8(runner.bus.read(UInt16((base + offset) & 0xFFFF)))
      }.joined(separator: " ")
    } else {
      displayListBytes = "no display list"
    }

    return
      "dll-bytes[\(formatHex16(registers.displayListListPointer))] \(dllBytes) | "
      + "dl-bytes \(displayListBytes)"
  }

  private func buildMariaDetails(frameSource: FrameSource, registers: MariaRegisters? = nil)
    -> String
  {
    guard let registers = registers ?? mariaRegisters() else {
      return "MARIA unavailable"
    }

    let dllBase = Int(registers.displayListListPointer)
    let dllEntries = parseMariaDisplayListList(from: dllBase, limit: 12)
    guard !dllEntries.isEmpty else {
      return "No DLL entries"
    }

    var details: [String] = [
      "ctrl=\(formatHex8(registers.ctrl)) mode=\(registers.displayMode(for: false).description) dll=\(formatHex16(registers.displayListListPointer)) charbase=\(formatHex8(registers.charbase)) frame=\(formatHex16(UInt16(truncatingIfNeeded: frameSource.baseAddress)))"
    ]

    for (index, entry) in dllEntries.prefix(6).enumerated() {
      let base = Int(entry.displayListAddress)
      let dllBytes = (0..<12).map { offset in
        formatHex8(runner.bus.read(UInt16((base + offset) & 0xFFFF)))
      }.joined(separator: " ")
      let objects = parseMariaDisplayList(
        from: base,
        initialWriteMode: mariaWriteModeState
      ).objects
      let objectSummary = objects.prefix(4).enumerated().map { objectIndex, object in
        let objectBytes = mariaDataBytes(
          for: object,
          registers: registers,
          entry: entry,
          lineInZone: 0,
          zoneHeight: entry.zoneHeight,
          applyHoleyMask: !bypassHoleyMask
        ).prefix(8).map(formatHex8).joined(separator: " ")
        return
          "#\(objectIndex) data=\(formatHex16(object.dataAddress)) x=\(formatHex8(object.horizontalPosition)) w=\(object.widthBytes) p=\(object.paletteIndex) i=\(object.indirect ? 1 : 0) wm=\(object.writeMode ? 1 : 0) bytes[\(objectBytes)]"
      }.joined(separator: " | ")
      details.append(
        "entry \(index): raw=\(formatHex8(entry.rawFlags)) dll=\(formatHex16(entry.displayListAddress)) h=\(entry.zoneHeight) off=\(formatHex8(entry.offset)) h16=\(entry.holey16 ? 1 : 0) h8=\(entry.holey8 ? 1 : 0) dli=\(entry.generatesDLI ? 1 : 0) dl[\(dllBytes)] objects[\(objectSummary)]"
      )
    }

    return details.joined(separator: "\n")
  }

  private func buildMariaDLLSummary(frameSource: FrameSource, registers: MariaRegisters? = nil)
    -> String
  {
    guard let registers = registers ?? mariaRegisters() else {
      return "MARIA unavailable"
    }

    let dllEntries = parseMariaDisplayListList(
      from: Int(registers.displayListListPointer), limit: 32)
    guard !dllEntries.isEmpty else {
      return "No DLL entries"
    }

    let details = dllEntries.enumerated().map { index, entry in
      let entryAddress = registers.displayListListPointer &+ UInt16(index * 3)
      return
        "#\(index)@\(formatHex16(entryAddress)) raw=\(formatHex8(entry.rawFlags)) "
        + "h=\(entry.zoneHeight) off=\(formatHex8(entry.offset)) "
        + "dli=\(entry.generatesDLI ? 1 : 0) dll=\(formatHex16(entry.displayListAddress))"
    }.joined(separator: " | ")

    return
      "base=\(formatHex16(registers.displayListListPointer)) entries[\(dllEntries.count)] \(details)"
  }

  private func formatHex8(_ value: UInt8) -> String {
    String(format: "%02X", value)
  }

  private func formatHex16(_ value: UInt16) -> String {
    String(format: "%04X", value)
  }

  private func syncInputShadowState(using inputState: RuntimeInputState) {
    var rawBits: UInt8 = 0
    if inputState.up { rawBits |= 0b0000_0001 }
    if inputState.down { rawBits |= 0b0000_0010 }
    if inputState.left { rawBits |= 0b0000_0100 }
    if inputState.right { rawBits |= 0b0000_1000 }
    if inputState.button1 { rawBits |= 0b0001_0000 }
    if inputState.button2 { rawBits |= 0b0010_0000 }

    var activeLowDirections: UInt8 = 0xFF
    if inputState.right { activeLowDirections &= 0b0111_1111 }
    if inputState.left { activeLowDirections &= 0b1011_1111 }
    if inputState.down { activeLowDirections &= 0b1101_1111 }
    if inputState.up { activeLowDirections &= 0b1110_1111 }

    var activeLowButtons: UInt8 = 0xFF
    if inputState.button1 { activeLowButtons &= 0b0111_1111 }
    if inputState.button2 { activeLowButtons &= 0b1011_1111 }

    var activeLowConsole: UInt8 = 0xFF
    if inputState.start1 { activeLowConsole &= 0b1111_1110 }
    if inputState.start2 { activeLowConsole &= 0b1111_1101 }
    if inputState.pause { activeLowConsole &= 0b1111_0111 }

    let controlB = runner.bus.read(Atari7800MemoryMap.deviceRegisterBase &+ 3)
    let currentSwitchB = runner.bus.read(Atari7800MemoryMap.deviceRegisterBase &+ 2)
    let mergedConsole =
      (currentSwitchB & controlB) | (activeLowConsole & ~controlB)

    runner.write(activeLowDirections, to: Atari7800MemoryMap.inputShadowBase)
    runner.write(activeLowButtons, to: Atari7800MemoryMap.inputShadowBase &+ 1)
    runner.write(activeLowDirections, to: Atari7800MemoryMap.deviceRegisterBase)
    runner.write(activeLowButtons, to: Atari7800MemoryMap.deviceRegisterBase &+ 1)
    runner.write(mergedConsole, to: Atari7800MemoryMap.deviceRegisterBase &+ 2)

    switch profile {
    case .asteroids:
      runner.write(rawBits, to: 0x007E)
      runner.write(rawBits ^ 0xFF, to: 0x007F)
    case .galaga, .generic, .xenophobe:
      break
    }
  }

  private func effectiveInputState() -> RuntimeInputState {
    if inputState.start1, previousInputState.start1 == false {
      start1PulseFramesRemaining = max(start1PulseFramesRemaining, 8)
    }
    if inputState.start2, previousInputState.start2 == false {
      start2PulseFramesRemaining = max(start2PulseFramesRemaining, 8)
    }
    previousInputState = inputState

    guard profile == .galaga else {
      return latchedStartInput(from: inputState)
    }

    return latchedStartInput(from: inputState)
  }

  private func latchedStartInput(from inputState: RuntimeInputState) -> RuntimeInputState {
    var boostedInput = inputState
    if start1PulseFramesRemaining > 0 {
      boostedInput.start1 = true
      start1PulseFramesRemaining -= 1
    }
    if start2PulseFramesRemaining > 0 {
      boostedInput.start2 = true
      start2PulseFramesRemaining -= 1
    }
    return boostedInput
  }

  private func mariaRegisters() -> MariaRegisters? {
    let ctrl = runner.bus.read(0x003C)
    let dpph = runner.bus.read(0x002C)
    let dppl = runner.bus.read(0x0030)
    let charbase = runner.bus.read(0x0034)
    let background = runner.bus.read(0x0020)

    let paletteAddresses: [[UInt16]] = [
      [0x0021, 0x0022, 0x0023],
      [0x0025, 0x0026, 0x0027],
      [0x0029, 0x002A, 0x002B],
      [0x002D, 0x002E, 0x002F],
      [0x0031, 0x0032, 0x0033],
      [0x0035, 0x0036, 0x0037],
      [0x0039, 0x003A, 0x003B],
      [0x003D, 0x003E, 0x003F],
    ]
    let palettes = paletteAddresses.map { addresses in
      addresses.map(runner.bus.read)
    }

    let pointer = UInt16(dpph) << 8 | UInt16(dppl)
    return MariaRegisters(
      ctrl: ctrl,
      displayListListPointer: pointer,
      charbase: charbase,
      backgroundColor: background,
      palettes: palettes
    )
  }

  private func parseMariaDisplayListList(
    from baseAddress: Int,
    limit: Int,
    maxVisibleLines: Int? = nil
  ) -> [MariaDisplayListListEntry] {
    var entries: [MariaDisplayListListEntry] = []
    var cursor = baseAddress
    var accumulatedLines = 0
    let visibleLineLimit = maxVisibleLines ?? Self.frameHeight

    while entries.count < limit {
      let flags = mariaRenderRead(UInt16(cursor & 0xFFFF))
      let high = mariaRenderRead(UInt16((cursor + 1) & 0xFFFF))
      let low = mariaRenderRead(UInt16((cursor + 2) & 0xFFFF))
      let pointer = UInt16(high) << 8 | UInt16(low)
      cursor += 3

      if flags == 0, high == 0, low == 0 {
        break
      }

      let entry = MariaDisplayListListEntry(
        rawFlags: flags,
        displayListAddress: pointer,
        zoneHeight: Int(flags & 0x0F) + 1,
        offset: flags & 0x0F,
        holey16: (flags & 0x40) != 0,
        holey8: (flags & 0x20) != 0,
        generatesDLI: (flags & 0x80) != 0
      )
      entries.append(entry)
      accumulatedLines += max(1, min(16, entry.zoneHeight))
      if accumulatedLines >= visibleLineLimit {
        break
      }
    }

    return entries
  }

  private func renderMariaZoneLine(
    entry: MariaDisplayListListEntry,
    lineInZone: Int,
    screenLine: Int,
    registers: MariaRegisters,
    initialWriteMode: Bool,
    into pixels: inout [UInt8],
    width: Int,
    height: Int
  ) -> Bool {
    let parseResult = parseMariaDisplayList(
      from: Int(entry.displayListAddress),
      initialWriteMode: initialWriteMode
    )
    let displayList = parseResult.objects
    guard !displayList.isEmpty else {
      return parseResult.finalWriteMode
    }
    currentRenderedObjectLineCount += 1
    if currentRenderedObjectLines.count < 64 {
      currentRenderedObjectLines.append(screenLine)
    }
    currentRenderedObjectCount += displayList.count
    mixRenderedSourceByte(UInt8(truncatingIfNeeded: screenLine))
    mixRenderedSourceByte(UInt8(truncatingIfNeeded: lineInZone))
    mixRenderedSourceByte(entry.rawFlags)
    mixRenderedSourceByte(UInt8(entry.displayListAddress & 0x00FF))
    mixRenderedSourceByte(UInt8(entry.displayListAddress >> 8))

    let targetY = Self.mariaVisibleTop + min(screenLine, height - 1)
    let lineChecksumBefore = renderedLineChecksum(
      from: pixels,
      width: width,
      height: height,
      y: targetY
    )
    if !registers.readMode.is320Mode {
      var lineWords = Array(repeating: UInt8(0), count: 160)
      for object in displayList {
        mixRenderedSourceByte(UInt8(object.paletteIndex & 0xFF))
        mixRenderedSourceByte(object.horizontalPosition)
        mixRenderedSourceByte(UInt8(object.dataAddress & 0x00FF))
        mixRenderedSourceByte(UInt8(object.dataAddress >> 8))
        mixRenderedSourceByte(UInt8(object.widthBytes & 0xFF))
        mixRenderedSourceByte(object.indirect ? 1 : 0)
        mixRenderedSourceByte(object.writeMode ? 1 : 0)
        let dataBytes = mariaDataBytes(
          for: object,
          registers: registers,
          entry: entry,
          lineInZone: lineInZone,
          zoneHeight: entry.zoneHeight,
          applyHoleyMask: !bypassHoleyMask
        )
        guard !dataBytes.isEmpty else {
          continue
        }
        currentRenderedDataByteCount += dataBytes.count
        for byte in dataBytes {
          mixRenderedSourceByte(byte)
        }
        mariaWriteLineWords(
          &lineWords,
          dataBytes: dataBytes,
          object: object
        )
      }
      mariaRenderLineWords(
        lineWords,
        registers: registers,
        y: targetY,
        into: &pixels,
        width: width,
        height: height
      )
      let lineChecksumAfter = renderedLineChecksum(
        from: pixels,
        width: width,
        height: height,
        y: targetY
      )
      if lineChecksumAfter != lineChecksumBefore {
        currentRenderedCommittedLineCount += 1
        if currentRenderedCommittedLines.count < 64 {
          currentRenderedCommittedLines.append(screenLine)
        }
      }
      return parseResult.finalWriteMode
    }

    let pixelWidth = registers.readMode.is320Mode ? 2 : 1

    for object in displayList {
      mixRenderedSourceByte(UInt8(object.paletteIndex & 0xFF))
      mixRenderedSourceByte(object.horizontalPosition)
      mixRenderedSourceByte(UInt8(object.dataAddress & 0x00FF))
      mixRenderedSourceByte(UInt8(object.dataAddress >> 8))
      mixRenderedSourceByte(UInt8(object.widthBytes & 0xFF))
      mixRenderedSourceByte(object.indirect ? 1 : 0)
      mixRenderedSourceByte(object.writeMode ? 1 : 0)
      let dataBytes = mariaDataBytes(
        for: object,
        registers: registers,
        entry: entry,
        lineInZone: lineInZone,
        zoneHeight: entry.zoneHeight,
        applyHoleyMask: !bypassHoleyMask
      )
      guard !dataBytes.isEmpty else {
        continue
      }
      currentRenderedDataByteCount += dataBytes.count
      for byte in dataBytes {
        mixRenderedSourceByte(byte)
      }

      var x = Int(object.horizontalPosition) * pixelWidth
      for byte in dataBytes {
        renderMariaDataByte(
          byte,
          paletteIndex: object.paletteIndex,
          registers: registers,
          writeMode: object.writeMode,
          x: &x,
          y: targetY,
          into: &pixels,
          width: width,
          height: height
        )
      }
    }

    let lineChecksumAfter = renderedLineChecksum(
      from: pixels,
      width: width,
      height: height,
      y: targetY
    )
    if lineChecksumAfter != lineChecksumBefore {
      currentRenderedCommittedLineCount += 1
      if currentRenderedCommittedLines.count < 64 {
        currentRenderedCommittedLines.append(screenLine)
      }
    }

    return parseResult.finalWriteMode
  }

  private func mariaWriteLineWords(
    _ lineWords: inout [UInt8],
    dataBytes: [UInt8],
    object: MariaDisplayObject
  ) {
    var wordIndex = Int(object.horizontalPosition)
    for byte in dataBytes {
      let words =
        object.writeMode
        ? mariaWriteModeOneWords(byte: byte, paletteIndex: object.paletteIndex)
        : mariaWriteModeZeroWords(byte: byte, paletteIndex: object.paletteIndex)
      for word in words where lineWords.indices.contains(wordIndex) {
        if (word & 0x03) != 0 {
          lineWords[wordIndex] = word
        }
        wordIndex += 1
      }
      if !lineWords.indices.contains(wordIndex) && wordIndex >= lineWords.count {
        break
      }
    }
  }

  private func mariaRenderLineWords(
    _ lineWords: [UInt8],
    registers: MariaRegisters,
    y: Int,
    into pixels: inout [UInt8],
    width: Int,
    height: Int
  ) {
    for (wordIndex, word) in lineWords.enumerated() {
      let x = wordIndex * 2
      guard (word & 0x03) != 0 else {
        continue
      }

      switch registers.readMode {
      case .mode160:
        if let mariaColor = registers.colorFor160Word(word) {
          fillRect(
            into: &pixels,
            width: width,
            height: height,
            xStart: x,
            xEnd: x + 2,
            yStart: y,
            yEnd: y + 1,
            color: color(from: mariaColor)
          )
        }
      case .mode320A, .mode320B:
        break
      }
    }
  }

  private func mariaWriteModeZeroWords(byte: UInt8, paletteIndex: Int) -> [UInt8] {
    let paletteBits = UInt8(paletteIndex & 0x07) << 2
    return stride(from: 6, through: 0, by: -2).map { shift in
      paletteBits | ((byte >> shift) & 0x03)
    }
  }

  private func mariaWriteModeOneWords(byte: UInt8, paletteIndex: Int) -> [UInt8] {
    let paletteBit = UInt8((paletteIndex >> 2) & 0x01) << 4
    let left = ((byte >> 2) & 0x03) << 2 | ((byte >> 6) & 0x03)
    let right = (byte & 0x03) << 2 | ((byte >> 4) & 0x03)
    return [paletteBit | left, paletteBit | right]
  }

  private func parseMariaDisplayList(
    from baseAddress: Int,
    initialWriteMode: Bool
  ) -> MariaDisplayListParseResult {
    var objects: [MariaDisplayObject] = []
    var cursor = baseAddress
    let maxCursor = baseAddress + 512
    var currentWriteMode = initialWriteMode

    while cursor + 3 < maxCursor {
      let byte0 = mariaRenderRead(UInt16(cursor & 0xFFFF))
      let byte1 = mariaRenderRead(UInt16((cursor + 1) & 0xFFFF))

      if byte1 == 0 {
        break
      }

      let isExtendedHeader = (byte1 & 0x40) != 0 && (byte1 & 0x1F) == 0

      if isExtendedHeader {
        let byte2 = mariaRenderRead(UInt16((cursor + 2) & 0xFFFF))
        let byte3 = mariaRenderRead(UInt16((cursor + 3) & 0xFFFF))
        let byte4 = mariaRenderRead(UInt16((cursor + 4) & 0xFFFF))
        let indirect = (byte1 & 0x20) != 0
        currentWriteMode = (byte1 & 0x80) != 0
        let width = mariaWidth(from: byte3 & 0x1F)
        let paletteIndex = Int((byte3 >> 5) & 0x07)
        objects.append(
          MariaDisplayObject(
            dataAddress: UInt16(byte2) << 8 | UInt16(byte0),
            horizontalPosition: byte4,
            widthBytes: width,
            paletteIndex: paletteIndex,
            indirect: indirect,
            writeMode: currentWriteMode
          )
        )
        cursor += 5
      } else {
        let byte2 = mariaRenderRead(UInt16((cursor + 2) & 0xFFFF))
        let width = mariaWidth(from: byte1 & 0x1F)
        let paletteIndex = Int((byte1 >> 5) & 0x07)
        let x = mariaRenderRead(UInt16((cursor + 3) & 0xFFFF))
        objects.append(
          MariaDisplayObject(
            dataAddress: UInt16(byte2) << 8 | UInt16(byte0),
            horizontalPosition: x,
            widthBytes: width,
            paletteIndex: paletteIndex,
            indirect: false,
            writeMode: currentWriteMode
          )
        )
        cursor += 4
      }
    }

    return MariaDisplayListParseResult(
      objects: objects,
      finalWriteMode: currentWriteMode
    )
  }

  private func mariaWidth(from encodedValue: UInt8) -> Int {
    Int((~encodedValue & 0x1F) &+ 1)
  }

  private func mariaDataBytes(
    for object: MariaDisplayObject,
    registers: MariaRegisters,
    entry: MariaDisplayListListEntry,
    lineInZone: Int,
    zoneHeight: Int,
    applyHoleyMask: Bool
  ) -> [UInt8] {
    let rasterPageOffset = mariaRasterPageOffset(for: entry, lineInZone: lineInZone)
    if object.indirect {
      let tileBaseHigh = UInt16(registers.charbase &+ rasterPageOffset) << 8
      let mapBase = Int(object.dataAddress)
      var bytes: [UInt8] = []
      let capacity = registers.characterWidthDouble ? object.widthBytes * 2 : object.widthBytes
      bytes.reserveCapacity(capacity)
      for index in 0..<object.widthBytes {
        let characterLow = mariaGraphicsRead(
          UInt16((mapBase + index) & 0xFFFF),
          entry: entry,
          applyMask: applyHoleyMask
        )
        let dataAddress = tileBaseHigh | UInt16(characterLow)
        // Holey DMA selects which direct data pages MARIA skips. Applying it to
        // indirect character glyph fetches blanks entire sprite/tile rows in
        // titles like Dig Dug and Dark Chambers.
        bytes.append(mariaGraphicsRead(dataAddress, entry: entry, applyMask: false))
        if registers.characterWidthDouble {
          bytes.append(mariaGraphicsRead(dataAddress &+ 1, entry: entry, applyMask: false))
        }
      }
      return bytes
    }

    let dataPage = UInt8(
      truncatingIfNeeded: Int(object.dataAddress >> 8) &+ Int(rasterPageOffset)
    )
    let base = Int((UInt16(dataPage) << 8) | UInt16(object.dataAddress & 0x00FF))
    return (0..<object.widthBytes).map { index in
      mariaGraphicsRead(UInt16((base + index) & 0xFFFF), entry: entry, applyMask: applyHoleyMask)
    }
  }

  private func mariaRasterPageOffset(
    for entry: MariaDisplayListListEntry,
    lineInZone: Int
  ) -> UInt8 {
    // The DLL low nibble is a per-zone raster countdown. MARIA starts each
    // zone at that page offset and decrements it as the raster advances.
    entry.offset &- UInt8(truncatingIfNeeded: lineInZone)
  }

  private func mariaGraphicsRead(
    _ address: UInt16,
    entry: MariaDisplayListListEntry,
    applyMask: Bool
  ) -> UInt8 {
    let raw = mariaRenderRead(address)
    guard applyMask else {
      return raw
    }
    if address >= 0x8000 {
      if entry.holey16, (address & 0x1000) != 0 {
        return 0
      }
      if entry.holey8, (address & 0x0800) != 0 {
        return 0
      }
    }
    return raw
  }

  private func mariaRenderRead(_ address: UInt16) -> UInt8 {
    guard
      let snapshot = currentMariaRenderBusSnapshot
    else {
      return runner.bus.read(address)
    }

    return runner.bus.readMariaRender(address, using: snapshot)
  }

  private func renderMariaDataByte(
    _ byte: UInt8,
    paletteIndex: Int,
    registers: MariaRegisters,
    writeMode: Bool,
    x: inout Int,
    y: Int,
    into pixels: inout [UInt8],
    width: Int,
    height: Int
  ) {
    switch registers.displayMode(for: writeMode) {
    case .mode160A:
      let colors = registers.paletteColors(for: paletteIndex)
      for shift in stride(from: 6, through: 0, by: -2) {
        let colorIndex = Int((byte >> shift) & 0x03)
        if colorIndex != 0 {
          let mariaColor = colors[colorIndex - 1]
          fillRect(
            into: &pixels,
            width: width,
            height: height,
            xStart: x,
            xEnd: x + 2,
            yStart: y,
            yEnd: y + 1,
            color: color(from: mariaColor)
          )
        }
        x += 2
      }
    case .mode160B:
      for nibble in maria160BColors(from: byte) {
        if let mariaColor = registers.colorFor160B(pixelValue: nibble, paletteIndex: paletteIndex) {
          fillRect(
            into: &pixels,
            width: width,
            height: height,
            xStart: x,
            xEnd: x + 2,
            yStart: y,
            yEnd: y + 1,
            color: color(from: mariaColor)
          )
        }
        x += 2
      }
    case .mode320A:
      let colors = registers.paletteColors(for: paletteIndex)
      let litColor = colors[min(1, colors.count - 1)]
      for bit in stride(from: 7, through: 0, by: -1) {
        if (byte & (1 << bit)) != 0 {
          fillRect(
            into: &pixels,
            width: width,
            height: height,
            xStart: x,
            xEnd: x + 1,
            yStart: y,
            yEnd: y + 1,
            color: color(from: litColor)
          )
        }
        x += 1
      }
    case .mode320B:
      let pairs = [(7, 3), (6, 2), (5, 1), (4, 0)]
      for (lhs, rhs) in pairs {
        let value = ((byte >> lhs) & 0x01) << 1 | ((byte >> rhs) & 0x01)
        if let mariaColor = registers.colorFor320B(
          pixelValue: UInt8(value),
          paletteIndex: paletteIndex
        ) {
          fillRect(
            into: &pixels,
            width: width,
            height: height,
            xStart: x,
            xEnd: x + 1,
            yStart: y,
            yEnd: y + 1,
            color: color(from: mariaColor)
          )
        }
        x += 1
      }
    case .mode320C:
      let pixels320C = maria320CDescriptors(from: byte, paletteIndex: paletteIndex)
      for (pixelOn, dynamicPalette) in pixels320C {
        if pixelOn {
          let colors = registers.paletteColors(for: dynamicPalette)
          let mariaColor = colors[min(1, colors.count - 1)]
          fillRect(
            into: &pixels,
            width: width,
            height: height,
            xStart: x,
            xEnd: x + 1,
            yStart: y,
            yEnd: y + 1,
            color: color(from: mariaColor)
          )
        }
        x += 1
      }
    case .mode320D:
      for (pixelValue, colorGroup) in maria320DDescriptors(from: byte, paletteIndex: paletteIndex) {
        if let mariaColor = registers.colorFor320D(pixelValue: pixelValue, colorGroup: colorGroup) {
          fillRect(
            into: &pixels,
            width: width,
            height: height,
            xStart: x,
            xEnd: x + 1,
            yStart: y,
            yEnd: y + 1,
            color: color(from: mariaColor)
          )
        }
        x += 1
      }
    }
  }

  private func maria160BColors(from byte: UInt8) -> [UInt8] {
    let left = ((byte >> 2) & 0x03) << 2 | ((byte >> 6) & 0x03)
    let right = (byte & 0x03) << 2 | ((byte >> 4) & 0x03)
    return [UInt8(left), UInt8(right)]
  }

  private func maria320CDescriptors(from byte: UInt8, paletteIndex: Int) -> [(Bool, Int)] {
    let p2 = (paletteIndex >> 2) & 0x01
    let leftPalette = (p2 << 2) | Int((byte >> 2) & 0x03)
    let rightPalette = (p2 << 2) | Int(byte & 0x03)
    return [
      ((byte & 0x80) != 0, leftPalette),
      ((byte & 0x40) != 0, leftPalette),
      ((byte & 0x20) != 0, rightPalette),
      ((byte & 0x10) != 0, rightPalette),
    ]
  }

  private func maria320DDescriptors(from byte: UInt8, paletteIndex: Int) -> [(UInt8, Int)] {
    let group = (paletteIndex & 0x04) != 0 ? 4 : 0
    let paletteLowBit = paletteIndex & 0x01
    return (0..<8).map { shift in
      let sourceBit = UInt8((byte >> (7 - shift)) & 0x01)
      let pixelValue = (sourceBit << 1) | UInt8(paletteLowBit)
      return (pixelValue, group)
    }
  }

  private func color(from mariaColor: UInt8) -> (UInt8, UInt8, UInt8, UInt8) {
    let hueNibble = Int((mariaColor >> 4) & 0x0F)
    let lumaNibble = Int(mariaColor & 0x0F)

    guard lumaNibble > 0 else {
      return (0, 0, 0, 255)
    }

    let intensity = Double(lumaNibble) / 15.0
    // Supported title screens such as Galaga use low-luma hue 8 entries
    // for neutral stars/text, so keep those on a grayscale ramp instead of
    // the more saturated generic hue wheel.
    if hueNibble == 0 || (hueNibble == 0x08 && lumaNibble <= 0x07) {
      let grayscale = UInt8((intensity * 255.0).rounded())
      return (grayscale, grayscale, grayscale, 255)
    }

    var hue = Double(hueNibble) / 16.0
    if hueNibble >= 0x0D {
      hue -= 0.015
    }
    let value = min(1.0, 0.24 + intensity * 0.88)
    let saturation = hueNibble >= 0x0D ? 0.88 : 0.84
    let rgb = hsvToRgb(hue: hue, saturation: saturation, value: value)
    return (rgb.0, rgb.1, rgb.2, 255)
  }

  private func hsvToRgb(hue: Double, saturation: Double, value: Double) -> (UInt8, UInt8, UInt8) {
    let scaled = (hue - floor(hue)) * 6.0
    let sector = Int(floor(scaled))
    let fraction = scaled - Double(sector)
    let p = value * (1.0 - saturation)
    let q = value * (1.0 - fraction * saturation)
    let t = value * (1.0 - (1.0 - fraction) * saturation)

    let tuple: (Double, Double, Double)
    switch sector % 6 {
    case 0:
      tuple = (value, t, p)
    case 1:
      tuple = (q, value, p)
    case 2:
      tuple = (p, value, t)
    case 3:
      tuple = (p, q, value)
    case 4:
      tuple = (t, p, value)
    default:
      tuple = (value, p, q)
    }

    return (
      UInt8(max(0.0, min(255.0, (tuple.0 * 255.0).rounded()))),
      UInt8(max(0.0, min(255.0, (tuple.1 * 255.0).rounded()))),
      UInt8(max(0.0, min(255.0, (tuple.2 * 255.0).rounded())))
    )
  }

  private func renderBitplaneFrame(
    into pixels: inout [UInt8],
    width: Int,
    height: Int,
    source: FrameSource,
    foreground: (UInt8, UInt8, UInt8, UInt8),
    background: (UInt8, UInt8, UInt8, UInt8)
  ) {
    let ram = runner.bus.ram

    for y in 0..<height {
      let sourceRow = min(source.rows - 1, y * source.rows / height)
      for x in 0..<width {
        let sourceColumn = min(255, x * 256 / width)
        let byteOffset = source.baseAddress + sourceRow * source.bytesPerRow + sourceColumn / 8
        let pixelIndex = (y * width + x) * 4

        let byte = ram[byteOffset % ram.count]
        let bitMask = UInt8(0x80 >> (sourceColumn & 0x07))
        let color = (byte & bitMask) != 0 ? foreground : background

        pixels[pixelIndex] = color.0
        pixels[pixelIndex + 1] = color.1
        pixels[pixelIndex + 2] = color.2
        pixels[pixelIndex + 3] = color.3
      }
    }
  }

  private func renderByteGridFrame(
    into pixels: inout [UInt8],
    width: Int,
    height: Int,
    source: FrameSource,
    accent: (UInt8, UInt8, UInt8, UInt8),
    background: (UInt8, UInt8, UInt8, UInt8)
  ) {
    let ram = runner.bus.ram
    let cellWidth = max(1, width / max(source.bytesPerRow, 1))
    let cellHeight = max(1, height / max(source.rows, 1))

    for y in 0..<height {
      let sourceRow = min(source.rows - 1, y / cellHeight)
      for x in 0..<width {
        let sourceColumn = min(source.bytesPerRow - 1, x / cellWidth)
        let byteOffset = source.baseAddress + sourceRow * source.bytesPerRow + sourceColumn
        let pixelIndex = (y * width + x) * 4
        let byte = ram[byteOffset % ram.count]
        let intensity = UInt8((Int(byte & 0x0F) * 14) + 24)
        let colorMix = Double((byte >> 4) & 0x0F) / 15.0

        pixels[pixelIndex] = blendChannel(
          background.0,
          accent.0 &+ intensity / 4,
          factor: colorMix
        )
        pixels[pixelIndex + 1] = blendChannel(
          background.1,
          accent.1 &+ intensity / 6,
          factor: colorMix
        )
        pixels[pixelIndex + 2] = blendChannel(
          background.2,
          accent.2 &+ intensity / 8,
          factor: colorMix
        )
        pixels[pixelIndex + 3] = 255
      }
    }
  }

  private func renderGalagaDisplayListFrame(
    into pixels: inout [UInt8],
    width: Int,
    height: Int,
    source: FrameSource,
    accent: (UInt8, UInt8, UInt8, UInt8),
    background: (UInt8, UInt8, UInt8, UInt8)
  ) {
    let descriptors = galagaDisplayDescriptors(from: source.baseAddress, limit: 80)
    guard !descriptors.isEmpty else {
      renderByteGridFrame(
        into: &pixels,
        width: width,
        height: height,
        source: source,
        accent: accent,
        background: background
      )
      return
    }

    let columns = 8
    let rows = max(1, Int(ceil(Double(descriptors.count) / Double(columns))))
    let cellWidth = max(8, width / columns)
    let cellHeight = max(8, height / rows)

    for (index, descriptor) in descriptors.enumerated() {
      let column = index % columns
      let row = index / columns
      let xOrigin = column * cellWidth
      let yOrigin = row * cellHeight
      let tileColor = galagaDescriptorColor(
        command: descriptor.command,
        accent: accent,
        background: background
      )
      renderGalagaDescriptor(
        descriptor,
        into: &pixels,
        width: width,
        height: height,
        xOrigin: xOrigin,
        yOrigin: yOrigin,
        cellWidth: cellWidth,
        cellHeight: cellHeight,
        foreground: tileColor,
        background: background
      )
    }
  }

  private func resolveFrameSource() -> FrameSource {
    switch profile {
    case .asteroids:
      let primary = readZeroPageAddress(lowAt: 0x30, highAt: 0x2C)
      let secondary = readZeroPageAddress(lowAt: 0x34, highAt: 0x3C)
      if isValidFrameBase(primary) {
        return FrameSource(baseAddress: Int(primary), bytesPerRow: 32, rows: 192)
      }
      if isValidFrameBase(secondary) {
        return FrameSource(baseAddress: Int(secondary), bytesPerRow: 32, rows: 192)
      }
      return FrameSource(baseAddress: 0x1800, bytesPerRow: 32, rows: 192)
    case .galaga:
      let primary = readZeroPageAddress(lowAt: 0x30, highAt: 0x2C)
      if isValidFrameBase(primary) {
        return FrameSource(baseAddress: Int(primary), bytesPerRow: 32, rows: 192)
      }
      return FrameSource(baseAddress: 0x2100, bytesPerRow: 32, rows: 192)
    case .generic, .xenophobe:
      return FrameSource(baseAddress: 0x1800, bytesPerRow: 32, rows: 192)
    }
  }

  private func readZeroPageAddress(lowAt low: UInt16, highAt high: UInt16) -> UInt16 {
    UInt16(runner.bus.read(low)) | (UInt16(runner.bus.read(high)) << 8)
  }

  private func isValidFrameBase(_ address: UInt16) -> Bool {
    Int(address) < Atari7800MemoryMap.ramSize && address >= 0x1800
  }

  private func blendChannel(_ background: UInt8, _ foreground: UInt8, factor: Double) -> UInt8 {
    let clamped = max(0.0, min(1.0, factor))
    let mixed = (Double(background) * (1.0 - clamped)) + (Double(foreground) * clamped)
    return UInt8(max(0.0, min(255.0, mixed.rounded())))
  }

  private func galagaDisplayDescriptors(
    from baseAddress: Int,
    limit: Int
  ) -> [GalagaDisplayDescriptor] {
    var descriptors: [GalagaDisplayDescriptor] = []
    var cursor = baseAddress

    while descriptors.count < limit {
      let command = runner.bus.ram[cursor % runner.bus.ram.count]
      let high = runner.bus.ram[(cursor + 1) % runner.bus.ram.count]
      let low = runner.bus.ram[(cursor + 2) % runner.bus.ram.count]
      cursor += 3

      if command == 0, high == 0, low == 0 {
        break
      }

      let address = (UInt16(high) << 8) | UInt16(low)
      let width = max(1, min(32, Int(command & 0x0F) + 1))
      descriptors.append(
        GalagaDisplayDescriptor(command: command, dataAddress: address, width: width)
      )
    }

    return descriptors
  }

  private func galagaDescriptorColor(
    command: UInt8,
    accent: (UInt8, UInt8, UInt8, UInt8),
    background: (UInt8, UInt8, UInt8, UInt8)
  ) -> (UInt8, UInt8, UInt8, UInt8) {
    let paletteBits = Double((command >> 4) & 0x07) / 7.0
    return (
      blendChannel(background.0, accent.0, factor: 0.25 + paletteBits * 0.75),
      blendChannel(background.1, accent.1, factor: 0.20 + paletteBits * 0.65),
      blendChannel(background.2, accent.2, factor: 0.15 + paletteBits * 0.55),
      255
    )
  }

  private func renderGalagaDescriptor(
    _ descriptor: GalagaDisplayDescriptor,
    into pixels: inout [UInt8],
    width: Int,
    height: Int,
    xOrigin: Int,
    yOrigin: Int,
    cellWidth: Int,
    cellHeight: Int,
    foreground: (UInt8, UInt8, UInt8, UInt8),
    background: (UInt8, UInt8, UInt8, UInt8)
  ) {
    let glyphColumns = max(1, min(4, descriptor.width))
    let glyphRows = 8
    let pixelWidth = max(1, cellWidth / (glyphColumns * 8))
    let pixelHeight = max(1, cellHeight / glyphRows)

    for row in 0..<glyphRows {
      for column in 0..<glyphColumns {
        let address = descriptor.dataAddress &+ UInt16(row * glyphColumns + column)
        let byte = runner.bus.read(address)
        for bit in 0..<8 {
          let isSet = (byte & (0x80 >> bit)) != 0
          let xStart = xOrigin + ((column * 8 + bit) * pixelWidth)
          let yStart = yOrigin + (row * pixelHeight)
          fillRect(
            into: &pixels,
            width: width,
            height: height,
            xStart: xStart,
            xEnd: xStart + pixelWidth,
            yStart: yStart,
            yEnd: yStart + pixelHeight,
            color: isSet ? foreground : background
          )
        }
      }
    }
  }

  private func fillRect(
    into pixels: inout [UInt8],
    width: Int,
    height: Int,
    xStart: Int,
    xEnd: Int,
    yStart: Int,
    yEnd: Int,
    color: (UInt8, UInt8, UInt8, UInt8)
  ) {
    let clampedXStart = max(0, xStart)
    let clampedXEnd = min(width, xEnd)
    let clampedYStart = max(0, yStart)
    let clampedYEnd = min(height, yEnd)

    guard clampedXStart < clampedXEnd, clampedYStart < clampedYEnd else {
      return
    }

    for y in clampedYStart..<clampedYEnd {
      for x in clampedXStart..<clampedXEnd {
        let pixelIndex = (y * width + x) * 4
        pixels[pixelIndex] = color.0
        pixels[pixelIndex + 1] = color.1
        pixels[pixelIndex + 2] = color.2
        pixels[pixelIndex + 3] = color.3
      }
    }
  }

  private func drawInputIndicators(into pixels: inout [UInt8], width: Int, height: Int) {
    let playerX = 40 + (inputState.right ? 24 : 0) - (inputState.left ? 24 : 0)
    let playerY = 40 + (inputState.down ? 24 : 0) - (inputState.up ? 24 : 0)
    drawOverlay(
      into: &pixels,
      width: width,
      height: height,
      originX: playerX,
      originY: playerY,
      color: inputState.button1 ? (255, 255, 255, 255) : (255, 180, 32, 255)
    )

    if inputState.button2 {
      drawOverlay(
        into: &pixels,
        width: width,
        height: height,
        originX: width - 84,
        originY: 24,
        color: (32, 220, 255, 255)
      )
    }
  }

  private func drawOverlay(
    into pixels: inout [UInt8],
    width: Int,
    height: Int,
    originX: Int,
    originY: Int,
    color: (UInt8, UInt8, UInt8, UInt8)
  ) {
    let size = 48
    for y in max(0, originY)..<min(height, originY + size) {
      for x in max(0, originX)..<min(width, originX + size) {
        let pixelIndex = (y * width + x) * 4
        pixels[pixelIndex] = color.0
        pixels[pixelIndex + 1] = color.1
        pixels[pixelIndex + 2] = color.2
        pixels[pixelIndex + 3] = color.3
      }
    }
  }
}

private struct FrameSource {
  let baseAddress: Int
  let bytesPerRow: Int
  let rows: Int
}

private struct GalagaDisplayDescriptor {
  let command: UInt8
  let dataAddress: UInt16
  let width: Int
}

private struct MariaRegisters {
  let ctrl: UInt8
  let displayListListPointer: UInt16
  let charbase: UInt8
  let backgroundColor: UInt8
  let palettes: [[UInt8]]

  var dmaEnabled: Bool {
    (ctrl & 0x60) != 0
  }

  var characterWidthDouble: Bool {
    (ctrl & 0x10) == 0
  }

  var readMode: MariaReadMode {
    switch ctrl & 0x03 {
    case 0x02:
      return .mode320B
    case 0x03:
      return .mode320A
    default:
      return .mode160
    }
  }

  func paletteColors(for index: Int) -> [UInt8] {
    guard palettes.indices.contains(index) else {
      return [backgroundColor, backgroundColor, backgroundColor]
    }
    return palettes[index]
  }

  func displayMode(for writeMode: Bool) -> MariaDisplayMode {
    switch readMode {
    case .mode160:
      return writeMode ? .mode160B : .mode160A
    case .mode320A:
      return writeMode ? .mode320C : .mode320A
    case .mode320B:
      return writeMode ? .mode320B : .mode320D
    }
  }

  func colorFor160B(pixelValue: UInt8, paletteIndex: Int) -> UInt8? {
    guard pixelValue != 0 else {
      return nil
    }
    let groupBase = (paletteIndex & 0x04) != 0 ? 4 : 0
    let palette = groupBase | Int((pixelValue >> 2) & 0x03)
    let colors = paletteColors(for: palette)
    let colorIndex = Int(pixelValue & 0x03)
    guard colorIndex > 0, colors.indices.contains(colorIndex - 1) else {
      return nil
    }
    return colors[colorIndex - 1]
  }

  func colorFor320B(pixelValue: UInt8, paletteIndex: Int) -> UInt8? {
    guard pixelValue != 0 else {
      return nil
    }
    let group = (paletteIndex & 0x04) != 0 ? 4 : 0
    let colors = paletteColors(for: group)
    let colorIndex = Int(pixelValue)
    guard colorIndex > 0, colors.indices.contains(colorIndex - 1) else {
      return nil
    }
    return colors[colorIndex - 1]
  }

  func colorFor320D(pixelValue: UInt8, colorGroup: Int) -> UInt8? {
    guard pixelValue != 0 else {
      return nil
    }
    let colors = paletteColors(for: colorGroup)
    let colorIndex = Int(pixelValue)
    guard colorIndex > 0, colors.indices.contains(colorIndex - 1) else {
      return nil
    }
    return colors[colorIndex - 1]
  }

  func colorFor160Word(_ word: UInt8) -> UInt8? {
    let palette = Int((word >> 2) & 0x07)
    let colorIndex = Int(word & 0x03)
    guard colorIndex > 0 else {
      return nil
    }
    let colors = paletteColors(for: palette)
    guard colors.indices.contains(colorIndex - 1) else {
      return nil
    }
    return colors[colorIndex - 1]
  }

  func withDisplayListListPointer(_ pointer: UInt16) -> MariaRegisters {
    MariaRegisters(
      ctrl: ctrl,
      displayListListPointer: pointer,
      charbase: charbase,
      backgroundColor: backgroundColor,
      palettes: palettes
    )
  }
}

private struct MariaDisplayListListEntry {
  let rawFlags: UInt8
  let displayListAddress: UInt16
  let zoneHeight: Int
  let offset: UInt8
  let holey16: Bool
  let holey8: Bool
  let generatesDLI: Bool
}

private struct MariaDisplayObject {
  let dataAddress: UInt16
  let horizontalPosition: UInt8
  let widthBytes: Int
  let paletteIndex: Int
  let indirect: Bool
  let writeMode: Bool
}

private struct MariaDisplayListParseResult {
  let objects: [MariaDisplayObject]
  let finalWriteMode: Bool
}

private enum MariaReadMode {
  case mode160
  case mode320A
  case mode320B

  var is320Mode: Bool {
    switch self {
    case .mode160:
      return false
    case .mode320A, .mode320B:
      return true
    }
  }
}

private enum MariaDisplayMode {
  case mode160A
  case mode160B
  case mode320A
  case mode320B
  case mode320C
  case mode320D

  var description: String {
    switch self {
    case .mode160A:
      return "160A"
    case .mode160B:
      return "160B"
    case .mode320A:
      return "320A"
    case .mode320B:
      return "320B"
    case .mode320C:
      return "320C"
    case .mode320D:
      return "320D"
    }
  }
}

private let runtimeDefaultStepsPerFrame = 4_096

private enum RuntimeProfile {
  case asteroids
  case galaga
  case xenophobe
  case generic

  init(title: String) {
    let normalized = title.lowercased()
    if normalized.contains("asteroids") {
      self = .asteroids
    } else if normalized.contains("galaga") {
      self = .galaga
    } else if normalized.contains("xenophobe") {
      self = .xenophobe
    } else {
      self = .generic
    }
  }

  var stepsPerFrame: Int {
    switch self {
    case .asteroids:
      return runtimeDefaultStepsPerFrame
    case .galaga:
      return runtimeDefaultStepsPerFrame * 2
    case .generic, .xenophobe:
      return runtimeDefaultStepsPerFrame
    }
  }

  var interactiveWarmupFrames: Int {
    switch self {
    case .asteroids:
      return 48
    case .galaga:
      return 36
    case .xenophobe:
      // Xenophobe's startup path is sensitive to pre-display frame advancement;
      // warming it like a generic title can skip straight into the later scene.
      return 0
    case .generic:
      return 8
    }
  }

  var showsDebugOverlay: Bool {
    switch self {
    case .generic, .xenophobe:
      return true
    case .asteroids, .galaga:
      return false
    }
  }

}

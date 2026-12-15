import AppKit
import EmulatorCore
import Foundation

do {
  let arguments = Array(CommandLine.arguments.dropFirst())
  if arguments == ["--check-window"] {
    // Exercise AppKit layout without reopening a game or touching the user's library.
    UserDefaults.standard.setVolatileDomain(
      ["romDirectoryPath": "/dev/null", "selectedROMPath": ""],
      forName: UserDefaults.argumentDomain)
    NSApplication.shared.setActivationPolicy(.accessory)
    let controller = WindowController(romURL: nil)
    guard let window = controller.window,
      let game = window.contentViewController as? Retro7800ViewController
    else { throw CocoaError(.coderInvalidValue) }
    for size in [window.minSize, NSSize(width: 980, height: 720)] {
      window.setContentSize(size)
      game.view.layoutSubtreeIfNeeded()
      guard game.view.bounds.width > 0, !game.isPlaying else {
        throw CocoaError(.coderInvalidValue)
      }
    }
    print("Library window layout passed")
  } else if arguments.first == "--check-rom" {
    guard arguments.count == 2 || arguments.count == 3 else { throw Playback.Failure.invalidImage }
    try Playback.open(URL(fileURLWithPath: arguments[1]))
    defer { Playback.close() }
    var changes = 0
    var sound = 0
    var last = try Playback.advance()
    for i in 1..<360 {
      let frame = try Playback.advance(
        RuntimeInputState(
          right: i > 200,
          button1: i > 165 && i % 12 < 6, start1: (120..<128).contains(i)))
      if last.video.pixels != frame.video.pixels { changes += 1 }
      if frame.stereo.contains(where: { $0 != 0 }) { sound += 1 }
      last = frame
    }
    if arguments.count == 3 {
      try writeFrameDump(last.video, to: URL(fileURLWithPath: arguments[2]))
    }
    let status = changes > 0 ? "moving" : Playback.notice?.rawValue ?? "static"
    print(
      "status=\(status) fps=\(last.fps) changes=\(changes) audioFrames=\(sound) rate=\(last.sampleRate)"
    )
  } else if let options = try CLIArgumentsParser.parseHeadless(arguments) {
    try runHeadless(options: options)
  } else {
    let options = try CLIArgumentsParser.parseApp(arguments)
    Retro7800Application.launch(romURL: options.romURL)
  }
} catch {
  fputs("error: \(error)\n", stderr)
  Foundation.exit(1)
}

private func runHeadless(options: HeadlessLaunchOptions) throws {
  let session = EmulatorSession(configuration: .default)
  let cartridge = try CartridgeLoader.load(from: options.romURL)
  let result = try session.runHeadless(
    cartridge: cartridge,
    steps: options.steps,
    trace: options.trace
  )

  print("Retro7800 headless run")
  print("ROM: \(cartridge.title)")
  print("Format: \(formatDescription(cartridge.format))")
  print("ROM bytes: \(cartridge.data.count)")
  print("Reset vector: \(hex16(result.cpuState.registers.programCounter))")
  print("Steps executed: \(result.stepsExecuted)")
  print("Cycles: \(result.cpuState.registers.cycleCount)")
  print(
    "A: \(hex8(result.cpuState.registers.accumulator)) X: \(hex8(result.cpuState.registers.x)) Y: \(hex8(result.cpuState.registers.y))"
  )
  print(
    "SP: \(hex8(result.cpuState.registers.stackPointer)) STATUS: \(hex8(result.cpuState.registers.status))"
  )
  print("PC: \(hex16(result.cpuState.registers.programCounter))")
  if let haltReason = result.cpuState.haltReason {
    print("Halt reason: \(haltReason)")
  } else {
    print("Halt reason: running")
  }

  if options.trace {
    for trace in result.traces {
      print(
        "[\(trace.stepNumber)] PC=\(hex16(trace.opcodeAddress)) OPCODE=\(hex8(trace.opcode)) "
          + "A=\(hex8(trace.registers.accumulator)) X=\(hex8(trace.registers.x)) "
          + "Y=\(hex8(trace.registers.y)) CYCLES=\(trace.registers.cycleCount)"
      )
    }
  }

  if options.inspectRuntime {
    let runtime = try session.makeVisibleRuntime(cartridge: cartridge)
    runtime.bypassHoleyMask = shouldBypassHoleyMask(for: cartridge.title)
    _ = try runtime.warmUpForInteractiveUse()
    for _ in 0..<max(options.visibleFrames, 0) where !runtime.runner.cpuState.isHalted {
      _ = try runtime.advanceFrame()
    }
    let inspection = runtime.inspection()
    let frame = runtime.renderCurrentFrame()
    print("Runtime inspection")
    print(
      "Runtime CPU: PC \(hex16(inspection.programCounter)) cycles \(inspection.cycleCount) Y \(hex8(inspection.yRegister))"
    )
    print(
      "Frame source: \(hex16(inspection.frameSourceBase)) rows \(inspection.frameSourceRows) bytes/row \(inspection.frameSourceBytesPerRow)"
    )
    print(
      "Audio state: tone \(hex8(inspection.audioState.tone)) modulation \(hex8(inspection.audioState.modulation)) level \(hex8(inspection.audioState.level))"
    )
    let zeroPageSummary = inspection.trackedZeroPage.keys.sorted().map { address in
      "\(hex16(address))=\(hex8(inspection.trackedZeroPage[address] ?? 0))"
    }.joined(separator: " ")
    print("Tracked ZP: \(zeroPageSummary)")
    let frameSample = inspection.frameSample.enumerated().map { index, byte in
      let isRowBreak = index > 0 && index.isMultiple(of: inspection.frameSourceBytesPerRow)
      let separator = isRowBreak ? "|" : ""
      return "\(separator)\(hex8(byte))"
    }.joined(separator: " ")
    print("Frame sample: \(frameSample)")
    let pointerSummary = inspection.framePointers.map(hex16).joined(separator: " ")
    print("Frame pointers: \(pointerSummary)")
    let pointerSample = inspection.pointerSample.map(hex8).joined(separator: " ")
    print("Pointer bytes: \(pointerSample)")
    print("MARIA summary: \(inspection.mariaSummary)")
    print("MARIA bytes: \(inspection.mariaBytes)")
    print("MARIA details:\n\(inspection.mariaDetails)")
    print("MARIA DLL: \(inspection.mariaDLLSummary)")
    if inspection.watchedWrites.isEmpty == false {
      let watchedWriteSummary = inspection.watchedWrites.map { event in
        "f\(event.frameNumber) pc=\(hex16(event.programCounter)) "
          + "\(hex16(event.address)):\(hex8(event.oldValue))->\(hex8(event.newValue))"
      }.joined(separator: " | ")
      print("WATCHED WRITES: \(watchedWriteSummary)")
    }
    if inspection.recentProgramCounters.isEmpty == false {
      let recentPCSummary = inspection.recentProgramCounters.map(hex16).joined(separator: " ")
      print("RECENT PC: \(recentPCSummary)")
    }
    if inspection.syntheticNMIEvents.isEmpty == false {
      let syntheticNMISummary = inspection.syntheticNMIEvents.map { event in
        let bytes = event.targetBytes.map { String(format: "%02X", $0) }.joined(separator: " ")
        let activeEntrySummary: String
        if let address = event.activeDLLZoneEntryAddress,
          event.activeDLLZoneEntryBytes.isEmpty == false
        {
          let entryBytes = event.activeDLLZoneEntryBytes.map { String(format: "%02X", $0) }.joined(
            separator: " ")
          activeEntrySummary = " dll@\(hex16(address))[\(entryBytes)]"
        } else {
          activeEntrySummary = ""
        }
        let previousEntrySummary: String
        if let address = event.previousDLLZoneEntryAddress,
          event.previousDLLZoneEntryBytes.isEmpty == false
        {
          let entryBytes = event.previousDLLZoneEntryBytes.map { String(format: "%02X", $0) }
            .joined(separator: " ")
          previousEntrySummary = " prevdll@\(hex16(address))[\(entryBytes)]"
        } else {
          previousEntrySummary = ""
        }
        let zoneSummary: String
        if let zoneIndex = event.activeDLLZoneIndex {
          let previousSummary: String
          if let previousZoneIndex = event.previousDLLZoneIndex {
            previousSummary =
              " prev=\(previousZoneIndex):\((event.previousDLLZoneGeneratesDLI ?? false) ? 1 : 0)"
          } else {
            previousSummary = " prev=none"
          }
          zoneSummary =
            " line=\(event.scanline ?? -1) zone=\(zoneIndex) zline=\(event.activeDLLZoneLine ?? 0)/\(event.activeDLLZoneHeight ?? 0) dli=\((event.activeDLLZoneGeneratesDLI ?? false) ? 1 : 0)\(previousSummary) start=\((event.atZoneStart ?? false) ? 1 : 0) edge=\((event.expectedDLIBoundary ?? false) ? 1 : 0)"
        } else if let scanline = event.scanline {
          zoneSummary = " line=\(scanline) zone=none"
        } else {
          zoneSummary = ""
        }
        return
          "\(event.kind)\(zoneSummary)\(activeEntrySummary)\(previousEntrySummary) pc=\(hex16(event.programCounter)) c=\(event.cycleCount) vector=\(hex16(event.vectorAddress)) target=\(hex16(event.targetAddress)) bytes[\(bytes)]"
      }.joined(separator: " | ")
      print("SYNTH NMI: \(syntheticNMISummary)")
    }
    if inspection.genericControlFlowEvents.isEmpty == false {
      let controlFlowSummary = inspection.genericControlFlowEvents.map { event in
        let operands = "\(hex8(event.operand1)) \(hex8(event.operand2))"
        let stack = event.stackBytes.map(hex8).joined(separator: " ")
        let scanline = event.scanline.map(String.init) ?? "none"
        let transfer = event.transferSummary.isEmpty ? "" : " \(event.transferSummary)"
        let tracked = event.trackedState.isEmpty ? "" : " state[\(event.trackedState)]"
        let synthetic =
          event.syntheticNMIContext == "none" ? "" : " nmi[\(event.syntheticNMIContext)]"
        return
          "f\(event.frameNumber) line=\(scanline) kind=\(event.kind) pc=\(hex16(event.programCounter)) "
          + "op=\(hex8(event.opcode)) [\(operands)] a=\(hex8(event.accumulator)) x=\(hex8(event.xRegister)) "
          + "y=\(hex8(event.yRegister)) p=\(hex8(event.status)) sp=\(hex8(event.stackPointer)) "
          + "c=\(event.cycleCount) stack[\(stack)] vec[nmi=\(hex16(event.nmiVector)) rst=\(hex16(event.resetVector)) irq=\(hex16(event.irqVector))]\(tracked)\(transfer)\(synthetic)"
      }.joined(separator: " | ")
      print("GENERIC FLOW: \(controlFlowSummary)")
    }

    if let dumpFrameURL = options.dumpFrameURL {
      try writeFrameDump(frame, to: dumpFrameURL)
      print("Frame dump: \(dumpFrameURL.path)")
    }

    if let dumpMariaURL = options.dumpMariaURL {
      let mariaDump = [inspection.mariaSummary, inspection.mariaBytes, inspection.mariaDetails]
        .joined(separator: "\n")
      try mariaDump.write(to: dumpMariaURL, atomically: true, encoding: .utf8)
      print("MARIA dump: \(dumpMariaURL.path)")
    }
  }
}

private func shouldBypassHoleyMask(for title: String) -> Bool {
  title.localizedCaseInsensitiveContains("asteroids")
}

private func formatDescription(_ format: CartridgeFormat) -> String {
  switch format {
  case .raw:
    return "raw"
  case .a78(let header):
    return "a78 (\(header.title), declared \(header.declaredROMSize) bytes)"
  }
}

private func hex8(_ value: UInt8) -> String {
  String(format: "%02X", value)
}

private func hex16(_ value: UInt16) -> String {
  String(format: "%04X", value)
}

private func writeFrameDump(_ frame: VideoFrame, to url: URL) throws {
  var data = Data("P6\n\(frame.width) \(frame.height)\n255\n".utf8)
  for offset in stride(from: 0, to: frame.pixels.count, by: 4) {
    data.append(frame.pixels[offset])
    data.append(frame.pixels[offset + 1])
    data.append(frame.pixels[offset + 2])
  }
  try data.write(to: url)
}

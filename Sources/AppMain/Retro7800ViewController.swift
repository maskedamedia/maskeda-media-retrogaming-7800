import AppKit
import EmulatorCore
import GameController
import UniformTypeIdentifiers

@MainActor
final class Retro7800ViewController: NSViewController, RuntimeInputResponder {
  private var initialURL: URL?
  private var showsLibrary = true
  private var paused = false
  private(set) var fastForward = false
  private var sawPicture = false
  private let warningLabel = NSTextField(
    labelWithString:
      "No picture yet. Press Esc to choose another cartridge or dump.")
  private var nextFrame = 0.0
  private var interval = 1.0 / 60
  private let renderer: MetalFrameRenderer
  private let audioOutput: AudioOutput
  private let library = NSView()
  private let statusLabel = NSTextField(labelWithString: "")
  private let search = NSSearchField()
  private let table = NSTableView()
  private let play = NSButton(title: "Play", target: nil, action: nil)
  private let displayView: NSView
  private var allROMs: [Retro7800Paths.ROMItem] = []
  private var timer: Timer?
  private var held = Set<Int>()
  private var resetFrames = 0
  private var nativeFPS = 60.0
  private var region = -1
  private var currentURL: URL?
  private var lastStats = 0.0
  private var lastLog = 0.0
  private var counted = 0
  private let stats = NSTextField(labelWithString: "")
  private let toast = NSTextField(labelWithString: "")
  private var toastUntil = 0.0
  private var options: Options { Preferences.shared.options }
  var isPlaying: Bool { !showsLibrary }
  var isPaused: Bool { isPlaying && paused }
  private var availableROMs: [Retro7800Paths.ROMItem] = []
  init(romURL: URL?) {
    initialURL = romURL
    renderer = MetalFrameRenderer()
    displayView = renderer.makeView()
    audioOutput = AudioOutput()
    super.init(nibName: nil, bundle: nil)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func loadView() {
    view = NSView()
    view.wantsLayer = true
    view.layer?.backgroundColor = NSColor.black.cgColor

    view.appearance = NSAppearance(named: .darkAqua)
    for child in [displayView, library] {
      child.translatesAutoresizingMaskIntoConstraints = false
      view.addSubview(child)
      NSLayoutConstraint.activate([
        child.topAnchor.constraint(equalTo: view.topAnchor),
        child.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        child.leadingAnchor.constraint(equalTo: view.leadingAnchor),
        child.trailingAnchor.constraint(equalTo: view.trailingAnchor),
      ])
    }
    warningLabel.translatesAutoresizingMaskIntoConstraints = false
    warningLabel.textColor = .white
    warningLabel.maximumNumberOfLines = 0
    warningLabel.lineBreakMode = .byWordWrapping
    warningLabel.alignment = .center
    warningLabel.isHidden = true
    view.addSubview(warningLabel)
    NSLayoutConstraint.activate([
      warningLabel.widthAnchor.constraint(lessThanOrEqualTo: view.widthAnchor, constant: -40),
      warningLabel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
      warningLabel.centerYAnchor.constraint(equalTo: view.centerYAnchor),
    ])
    for label in [stats, toast] {
      label.font = .monospacedSystemFont(ofSize: 13, weight: .medium)
      label.textColor = .white
      label.backgroundColor = .black.withAlphaComponent(0.78)
      label.drawsBackground = true
      label.isHidden = true
      label.translatesAutoresizingMaskIntoConstraints = false
      view.addSubview(label)
    }
    NSLayoutConstraint.activate([
      stats.topAnchor.constraint(equalTo: view.topAnchor, constant: 12),
      stats.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 12),
      toast.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -20),
      toast.centerXAnchor.constraint(equalTo: view.centerXAnchor),
    ])
    library.wantsLayer = true
    library.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
    let title = NSTextField(labelWithString: "Retro7800")
    title.font = .systemFont(ofSize: 26, weight: .bold)
    let icon = NSImageView(image: NSApp.applicationIconImage)
    icon.widthAnchor.constraint(equalToConstant: 48).isActive = true
    icon.heightAnchor.constraint(equalToConstant: 48).isActive = true
    let header = NSStackView(views: [
      icon, title, NSView(),
      NSButton(title: "Settings...", target: self, action: #selector(openSettings)),
      NSButton(title: "Choose Folder...", target: self, action: #selector(chooseROMDirectory(_:))),
      NSButton(title: "Open ROM...", target: self, action: #selector(openDocument(_:))),
    ])
    search.placeholderString = "Search games, regions or folders"
    search.delegate = self
    search.sendsSearchStringImmediately = false
    search.sendsWholeSearchString = true
    search.target = self
    search.action = #selector(submitSearch(_:))
    let scroll = NSScrollView()
    scroll.hasVerticalScroller = true
    scroll.borderType = .bezelBorder
    scroll.documentView = table
    table.usesAlternatingRowBackgroundColors = true
    table.rowHeight = 26
    table.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
    for (name, width) in [("Cartridge", 420.0), ("Folder", 150.0)] {
      let column = NSTableColumn(identifier: .init(name))
      column.title = name
      column.width = width
      table.addTableColumn(column)
    }
    table.dataSource = self
    table.delegate = self
    table.target = self
    table.doubleAction = #selector(loadSelectedROM(_:))
    play.target = self
    play.action = #selector(loadSelectedROM(_:))
    play.keyEquivalent = "\r"
    play.widthAnchor.constraint(equalToConstant: 90).isActive = true
    statusLabel.lineBreakMode = .byTruncatingMiddle
    statusLabel.textColor = .secondaryLabelColor
    statusLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    let footer = NSStackView(views: [
      statusLabel, NSView(),
      NSButton(title: "Refresh", target: self, action: #selector(refreshROMDirectorySelection(_:))),
      play,
    ])
    let hint = NSTextField(
      wrappingLabelWithString:
        "Double-click to play. Esc returns to the library. Change keys in Settings > Controllers."
    )
    hint.font = .systemFont(ofSize: 12)
    hint.textColor = .secondaryLabelColor
    let stack = NSStackView(views: [header, search, scroll, footer, hint])
    stack.orientation = .vertical
    stack.alignment = .width
    stack.spacing = 12
    stack.translatesAutoresizingMaskIntoConstraints = false
    library.addSubview(stack)
    NSLayoutConstraint.activate([
      stack.topAnchor.constraint(equalTo: library.topAnchor, constant: 18),
      stack.leadingAnchor.constraint(equalTo: library.leadingAnchor, constant: 22),
      stack.trailingAnchor.constraint(equalTo: library.trailingAnchor, constant: -22),
      stack.bottomAnchor.constraint(equalTo: library.bottomAnchor, constant: -20),
    ])
    refreshLibraryStatus()
    updatePresentation()
  }

  override func viewDidAppear() {
    super.viewDidAppear()
    view.window?.makeFirstResponder(table)
    if let url = initialURL {
      initialURL = nil
      loadROM(at: url)
    }
  }

  @objc private func openSettings() {
    (NSApp.delegate as? ApplicationDelegate)?.showSettings()
  }

  @objc
  func openDocument(_ sender: Any?) {
    let panel = NSOpenPanel()
    panel.allowedContentTypes = [
      UTType(filenameExtension: "a78"),
      UTType(filenameExtension: "bin"),
      UTType(filenameExtension: "rom"),
      .data,
    ].compactMap { $0 }
    panel.allowsMultipleSelection = false
    panel.canChooseDirectories = false
    panel.directoryURL = Retro7800Paths.defaultOpenDirectoryURL()

    guard panel.runModal() == .OK, let url = panel.url else {
      Retro7800Log.info("Open ROM canceled")
      return
    }

    loadROM(at: url)
  }

  @objc private func submitSearch(_ sender: NSSearchField) {
    if sender.stringValue.isEmpty {
      filterLibrary()
    } else if let event = NSApp.currentEvent, event.type == .keyDown,
      event.keyCode == 36 || event.keyCode == 76
    {
      loadSelectedROM(sender)
    }
  }

  @objc
  func loadSelectedROM(_ sender: Any?) {
    guard let rom = selectedROMItem() else {
      statusLabel.stringValue = "No ROM selected"
      return
    }

    loadROM(at: URL(fileURLWithPath: rom.path))
  }

  @objc
  func refreshROMDirectorySelection(_ sender: Any?) {
    refreshLibraryStatus()
  }

  func loadROM(at url: URL) {
    finishSession()
    do {
      region = options.region
      try Playback.open(url, region: region, bios: options.bios)
      currentURL = url
      resetFrames = 0
      timer?.invalidate()
      held.removeAll()
      paused = false
      sawPicture = false
      warningLabel.stringValue =
        Playback.notice?.message
        ?? "No picture yet. Press Esc to choose another cartridge or dump."
      var resumeError: String?
      if options.resume && hasSave(automatic: true) {
        do { try restore(automatic: true) } catch { resumeError = error.localizedDescription }
      }
      let first = try Playback.advance(leftB: options.leftB, rightB: options.rightB)
      nativeFPS = first.fps
      Preferences.shared.remember(url)
      showsLibrary = false
      Retro7800Paths.rememberLoadedROM(at: url)
      updatePresentation()
      view.window?.title = "Retro7800 - \(url.deletingPathExtension().lastPathComponent)"
      renderer.display(frame: first.video)
      audioOutput.start(rate: first.sampleRate)
      applySettings()
      audioOutput.enqueue(first)
      if let resumeError { notify(resumeError) }
      nextFrame = ProcessInfo.processInfo.systemUptime + interval
      let timer = Timer(
        timeInterval: 1.0 / 120, target: self,
        selector: #selector(tick), userInfo: nil, repeats: true)
      self.timer = timer
      RunLoop.main.add(timer, forMode: .common)
      Retro7800Log.info("Loaded \(url.lastPathComponent) at \(first.fps) fps")
      focusGameplayWindow()
    } catch {
      unloadDocument(nil)
      statusLabel.stringValue = error.localizedDescription
      Retro7800Log.error(error.localizedDescription)
    }
  }

  private func readControls(_ port: Int, pads: [GCExtendedGamepad]) -> RuntimeInputState {
    var controls = options.keyboard.input(held: held, port: port, reset: resetFrames > 0)
    let index = options.swapPads ? 1 - port : port
    if pads.indices.contains(index) {
      let pad = pads[index]
      let zone = Float(options.deadZone)
      controls.left =
        controls.left || pad.dpad.left.isPressed || pad.leftThumbstick.xAxis.value < -zone
      controls.right =
        controls.right || pad.dpad.right.isPressed || pad.leftThumbstick.xAxis.value > zone
      controls.up = controls.up || pad.dpad.up.isPressed || pad.leftThumbstick.yAxis.value > zone
      controls.down =
        controls.down || pad.dpad.down.isPressed || pad.leftThumbstick.yAxis.value < -zone
      controls.button1 = controls.button1 || pad.buttonA.isPressed
      controls.button2 = controls.button2 || pad.buttonB.isPressed
      controls.start1 = controls.start1 || pad.buttonMenu.isPressed
      controls.start2 = controls.start2 || pad.buttonOptions?.isPressed == true
    }
    return controls
  }

  @objc private func tick() {
    let now = ProcessInfo.processInfo.systemUptime
    if now > toastUntil { toast.isHidden = true }
    guard !paused, view.window?.isKeyWindow == true else {
      held.removeAll()
      nextFrame = now
      lastStats = now
      counted = 0
      return
    }
    // Bound catch-up work after a resize, sleep or long event.
    nextFrame = max(nextFrame, now - 2 * interval)
    do {
      while now >= nextFrame {
        let pads = GCController.controllers().compactMap { $0.extendedGamepad }
        let frame = try Playback.advance(
          readControls(0, pads: pads), second: readControls(1, pads: pads),
          leftB: options.leftB, rightB: options.rightB)
        resetFrames = max(0, resetFrames - 1)
        counted += 1
        if now - lastStats >= 1 {
          let rate = Double(counted) / (now - lastStats)
          let text = String(format: " %.1f fps  |  Frame %llu ", rate, frame.video.frameNumber)
          stats.stringValue = text
          stats.isHidden = !options.counter
          if options.debug && now - lastLog >= 5 {
            Retro7800Log.info(text)
            lastLog = now
          }
          lastStats = now
          counted = 0
        }
        if !sawPicture {
          let pixels = frame.video.pixels
          sawPicture = pixels.withUnsafeBytes { bytes in
            bytes.bindMemory(to: UInt32.self).contains { $0 != 0xff00_0000 }
          }
          warningLabel.isHidden = sawPicture || frame.video.frameNumber < 360
        }
        if !fastForward { audioOutput.enqueue(frame) }
        nextFrame += interval
        if nextFrame > now { renderer.display(frame: frame.video) }
      }
    } catch {
      unloadDocument(nil)
      statusLabel.stringValue = error.localizedDescription
    }
  }

  func finishSession() {
    guard currentURL != nil else { return }
    if options.autoSave { save(automatic: true) }
    fastForward = false
    currentURL = nil
    timer?.invalidate()
    timer = nil
    audioOutput.stop()
    Playback.close()
    stats.isHidden = true
    toast.isHidden = true
    showsLibrary = true
  }

  @objc func unloadDocument(_ sender: Any?) {
    finishSession()
    view.window?.title = "Retro7800"
    held.removeAll()
    statusLabel.stringValue = ""
    refreshLibraryStatus()
    updatePresentation()
  }

  @objc
  func chooseROMDirectory(_ sender: Any?) {
    let panel = NSOpenPanel()
    panel.canChooseFiles = false
    panel.canChooseDirectories = true
    panel.allowsMultipleSelection = false
    panel.directoryURL = Retro7800Paths.savedDirectories().roms

    guard panel.runModal() == .OK, let url = panel.url else {
      Retro7800Log.info("Choose ROM Folder canceled")
      return
    }

    Retro7800Paths.rememberROMDirectory(at: url)
    Retro7800Log.info("ROM folder set: \(url.path)")
    refreshLibraryStatus()
    focusGameplayWindow()
  }

  @objc
  func revealROMDirectory(_ sender: Any?) {
    Retro7800Log.info("Reveal ROM folder: \(Retro7800Paths.savedDirectories().roms.path)")
    NSWorkspace.shared.open(Retro7800Paths.savedDirectories().roms)
  }

  func handleKeyDown(_ event: NSEvent) -> Bool {
    if event.keyCode == 53, !showsLibrary {
      Retro7800Log.info("KeyDown Escape -> return to loader")
      unloadDocument(event)
      return true
    }
    return updateInput(for: event, isPressed: true)
  }

  func handleKeyUp(_ event: NSEvent) -> Bool {
    if event.keyCode == 53 {
      return true
    }
    return updateInput(for: event, isPressed: false)
  }

  private func updateInput(for event: NSEvent, isPressed: Bool) -> Bool {
    guard !showsLibrary else { return false }
    let code = Int(event.keyCode)
    guard let action = options.keyboard.action(code) else { return false }
    if action == 14 {
      if isPressed && !event.isARepeat { togglePause() }
    } else if isPressed {
      held.insert(code)
    } else {
      held.remove(code)
    }
    return true
  }

  func applySettings() {
    held.removeAll()
    var effective = options
    if fastForward { effective.speed = 2 }
    interval = 1 / (nativeFPS * effective.speed)
    lastStats = ProcessInfo.processInfo.systemUptime
    counted = 0
    if !options.counter { stats.isHidden = true }
    renderer.configure(options)
    audioOutput.configure(effective)
  }

  func togglePause() {
    guard let currentURL else { return }
    paused.toggle()
    view.window?.title =
      "Retro7800 - \(currentURL.deletingPathExtension().lastPathComponent)"
      + (paused ? " [Paused]" : "")
    notify(paused ? "Paused" : "Resumed")
  }

  func toggleFastForward() {
    guard isPlaying else { return }
    fastForward.toggle()
    applySettings()
    notify(fastForward ? "Fast forward (2×)" : "Restored playback speed")
  }

  func saveScreenshot() {
    guard let url = currentURL, let frame = renderer.displayedFrame else { return }
    let panel = NSSavePanel()
    panel.allowedContentTypes = [.png]
    panel.nameFieldStringValue =
      "\(url.deletingPathExtension().lastPathComponent)-\(frame.frameNumber).png"
    guard panel.runModal() == .OK, let destination = panel.url else { return }
    do {
      try frame.png().write(to: destination, options: .atomic)
      notify("Screenshot saved")
    } catch {
      notify(error.localizedDescription)
    }
  }

  func resetConsole() {
    if paused { togglePause() }
    resetFrames = 5
    notify("Reset")
  }

  private func notify(_ message: String) {
    toast.stringValue = "  \(message)  "
    toastUntil = ProcessInfo.processInfo.systemUptime + 2.5
    toast.isHidden = false
  }

  private func stateURL(automatic: Bool) -> URL {
    let slot = automatic ? "auto" : "slot-\(options.slot)"
    return Retro7800Paths.savedDirectories().save
      .appendingPathComponent("\(Playback.gameID)-\(region)-\(slot).r78")
  }

  func hasSave(automatic: Bool) -> Bool {
    currentURL != nil && FileManager.default.fileExists(atPath: stateURL(automatic: automatic).path)
  }

  func save(automatic: Bool = false) {
    guard currentURL != nil else { return }
    do {
      let url = stateURL(automatic: automatic)
      try FileManager.default.createDirectory(
        at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
      try Playback.snapshot().write(to: url, options: .atomic)
      let message = automatic ? "Saved automatically" : "Saved slot \(options.slot)"
      Retro7800Log.info(message)
      notify(message)
    } catch {
      Retro7800Log.error(error.localizedDescription)
      NSAlert(error: error).runModal()
    }
  }

  private func restore(automatic: Bool) throws {
    let handle = try FileHandle(forReadingFrom: stateURL(automatic: automatic))
    defer { try? handle.close() }
    try Playback.restore(handle.read(upToCount: 65536) ?? Data())
  }

  func loadState(automatic: Bool = false) {
    do {
      try restore(automatic: automatic)
      held.removeAll()
      resetFrames = 0
      if paused { togglePause() }
      let message = automatic ? "Loaded automatic save" : "Loaded slot \(options.slot)"
      Retro7800Log.info(message)
      notify(message)
    } catch { NSAlert(error: error).runModal() }
  }

  private func focusGameplayWindow() {
    view.window?.makeFirstResponder(view.window)
  }

  private func refreshLibraryStatus() {
    allROMs = Retro7800Paths.availableROMs().sorted {
      $0.name.localizedStandardCompare($1.name) == .orderedAscending
    }
    filterLibrary()
  }

  private func filterLibrary() {
    let term = search.stringValue.trimmingCharacters(in: .whitespaces)
    availableROMs =
      term.isEmpty
      ? allROMs : allROMs.filter { $0.relativePath.localizedCaseInsensitiveContains(term) }
    table.reloadData()
    let path = Retro7800Paths.selectedROMURL()?.path
    let row = availableROMs.firstIndex { $0.path == path } ?? 0
    if !availableROMs.isEmpty {
      table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
      table.scrollRowToVisible(row)
    }
    play.isEnabled = selectedROMItem() != nil
    let folder = (Retro7800Paths.savedDirectories().roms.path as NSString)
      .abbreviatingWithTildeInPath
    statusLabel.stringValue = "\(availableROMs.count) cartridges in \(folder)"
  }

  private func selectedROMItem() -> Retro7800Paths.ROMItem? {
    availableROMs.indices.contains(table.selectedRow) ? availableROMs[table.selectedRow] : nil
  }

  private func updatePresentation() {
    warningLabel.isHidden = true
    library.isHidden = !showsLibrary
    displayView.isHidden = showsLibrary
    if showsLibrary { view.window?.makeFirstResponder(table) }
  }
}

extension Retro7800ViewController: NSTableViewDelegate, NSTableViewDataSource, NSSearchFieldDelegate
{
  func numberOfRows(in tableView: NSTableView) -> Int { availableROMs.count }

  func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView?
  {
    let rom = availableROMs[row]
    let url = URL(fileURLWithPath: rom.path)
    let name =
      tableColumn?.title == "Folder"
      ? url.deletingLastPathComponent().lastPathComponent
      : url.deletingPathExtension().lastPathComponent
    let label = NSTextField(labelWithString: name)
    label.lineBreakMode = .byTruncatingMiddle
    label.toolTip = rom.relativePath
    return label
  }

  func tableViewSelectionDidChange(_ notification: Notification) {
    play.isEnabled = selectedROMItem() != nil
  }

  func searchFieldDidEndSearching(_ sender: NSSearchField) { filterLibrary() }
  func controlTextDidChange(_ obj: Notification) { filterLibrary() }
}

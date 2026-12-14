import AppKit
import Foundation

final class RuntimeLogTextView: NSTextView {
  override func performKeyEquivalent(with event: NSEvent) -> Bool {
    guard event.type == .keyDown else { return super.performKeyEquivalent(with: event) }
    guard event.modifierFlags.intersection(.deviceIndependentFlagsMask) == [.command],
      let characters = event.charactersIgnoringModifiers?.lowercased()
    else {
      return super.performKeyEquivalent(with: event)
    }

    switch characters {
    case "a":
      selectAll(nil)
      return true
    case "c":
      copy(nil)
      return true
    case "f":
      performTextFinderAction(nil)
      return true
    default:
      return super.performKeyEquivalent(with: event)
    }
  }
}

@MainActor
enum Retro7800Log {
  static let shared = RuntimeLogController()

  static func info(_ message: String) {
    shared.append(level: "INFO", message: message)
  }

  static func error(_ message: String) {
    shared.append(level: "ERROR", message: message)
  }

  static func showWindow() {
    shared.showWindow()
  }

  static func currentLogURL() -> URL {
    shared.logURL
  }
}

@MainActor
final class RuntimeLogController {
  private let maxLines = 2_000
  private var lines: [String] = []
  private var isPaused = false
  private lazy var pauseButton: NSButton = {
    let button = NSButton(title: "Pause", target: self, action: #selector(togglePause(_:)))
    button.bezelStyle = .rounded
    return button
  }()
  private lazy var copyAllButton: NSButton = {
    let button = NSButton(title: "Copy All", target: self, action: #selector(copyAll(_:)))
    button.bezelStyle = .rounded
    return button
  }()
  private lazy var revealButton: NSButton = {
    let button = NSButton(
      title: "Reveal Log File", target: self, action: #selector(revealLogFile(_:)))
    button.bezelStyle = .rounded
    return button
  }()
  private lazy var textView: RuntimeLogTextView = {
    let view = RuntimeLogTextView()
    view.isEditable = false
    view.isSelectable = true
    view.isRichText = false
    view.usesFindBar = true
    view.isAutomaticQuoteSubstitutionEnabled = false
    view.isAutomaticDashSubstitutionEnabled = false
    view.isAutomaticDataDetectionEnabled = false
    view.allowsUndo = false
    view.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
    view.backgroundColor = NSColor.textBackgroundColor
    view.textColor = NSColor.textColor
    view.insertionPointColor = NSColor.textColor
    view.textContainerInset = NSSize(width: 10, height: 10)
    view.isVerticallyResizable = true
    view.isHorizontallyResizable = true
    view.autoresizingMask = [.width]
    view.textContainer?.containerSize = NSSize(
      width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
    view.textContainer?.widthTracksTextView = false
    return view
  }()
  private lazy var windowController: NSWindowController = {
    let scrollView = NSScrollView()
    scrollView.hasVerticalScroller = true
    scrollView.hasHorizontalScroller = true
    scrollView.autohidesScrollers = true
    scrollView.borderType = .bezelBorder
    scrollView.documentView = textView
    scrollView.translatesAutoresizingMaskIntoConstraints = false

    let controls = NSStackView(views: [pauseButton, copyAllButton, revealButton])
    controls.orientation = .horizontal
    controls.alignment = .centerY
    controls.spacing = 8
    controls.edgeInsets = NSEdgeInsets(top: 10, left: 10, bottom: 0, right: 10)
    controls.translatesAutoresizingMaskIntoConstraints = false

    let contentView = NSView(frame: NSRect(x: 0, y: 0, width: 760, height: 420))
    contentView.addSubview(controls)
    contentView.addSubview(scrollView)
    NSLayoutConstraint.activate([
      controls.topAnchor.constraint(equalTo: contentView.topAnchor),
      controls.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
      controls.trailingAnchor.constraint(lessThanOrEqualTo: contentView.trailingAnchor),
      scrollView.topAnchor.constraint(equalTo: controls.bottomAnchor, constant: 10),
      scrollView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
      scrollView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
      scrollView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
    ])

    let window = NSWindow(
      contentRect: NSRect(x: 120, y: 120, width: 760, height: 420),
      styleMask: [.titled, .closable, .miniaturizable, .resizable],
      backing: .buffered,
      defer: false
    )
    window.title = "Retro7800 Logs"
    window.setFrameAutosaveName("Retro7800Logs")
    window.initialFirstResponder = textView
    window.contentView = contentView
    return NSWindowController(window: window)
  }()

  let logURL: URL

  init() {
    let directory = Retro7800Paths.savedDirectories().logs
    let formatter = DateFormatter()
    formatter.dateFormat = "yyyyMMdd-HHmmss"
    let timestamp = formatter.string(from: Date())
    self.logURL = directory.appendingPathComponent("session-\(timestamp).log")
    try? "".write(to: logURL, atomically: true, encoding: .utf8)
    append(level: "INFO", message: "Logging started: \(logURL.path)")
  }

  func showWindow() {
    windowController.showWindow(nil)
    windowController.window?.makeKeyAndOrderFront(nil)
    windowController.window?.makeFirstResponder(textView)
    NSApp.activate(ignoringOtherApps: true)
  }

  func append(level: String, message: String) {
    let line = "\(timestamp()) [\(level)] \(message)"
    lines.append(line)
    if lines.count > maxLines {
      lines.removeFirst(lines.count - maxLines)
    }

    if isPaused {
      updatePauseButtonTitle()
    } else if lines.count == maxLines {
      reloadTextView()
    } else {
      appendToTextView(line)
    }

    if let data = (line + "\n").data(using: .utf8),
      let handle = try? FileHandle(forWritingTo: logURL)
    {
      defer { try? handle.close() }
      _ = try? handle.seekToEnd()
      try? handle.write(contentsOf: data)
    }
  }

  private func timestamp() -> String {
    let formatter = DateFormatter()
    formatter.dateFormat = "HH:mm:ss.SSS"
    return formatter.string(from: Date())
  }

  @objc
  private func togglePause(_ sender: Any?) {
    isPaused.toggle()
    updatePauseButtonTitle()
    if isPaused == false {
      reloadTextView()
      textView.scrollToEndOfDocument(nil)
    }
  }

  @objc
  private func copyAll(_ sender: Any?) {
    let pasteboard = NSPasteboard.general
    pasteboard.clearContents()
    pasteboard.setString(lines.joined(separator: "\n"), forType: .string)
  }

  @objc
  private func revealLogFile(_ sender: Any?) {
    NSWorkspace.shared.activateFileViewerSelecting([logURL])
  }

  private func updatePauseButtonTitle() {
    pauseButton.title = isPaused ? "Resume" : "Pause"
  }

  private func reloadTextView() {
    textView.string = lines.joined(separator: "\n")
  }

  private func appendToTextView(_ line: String) {
    let previousSelection = textView.selectedRange()
    let previousLength = (textView.string as NSString).length
    let wasViewingTail =
      previousSelection.length == 0
      && previousSelection.location >= max(0, previousLength - 1)

    let appendedLine = previousLength == 0 ? line : "\n" + line
    let attributes: [NSAttributedString.Key: Any] = [
      .font: textView.font ?? NSFont.monospacedSystemFont(ofSize: 11, weight: .regular),
      .foregroundColor: textView.textColor ?? NSColor.textColor,
    ]
    textView.textStorage?.append(NSAttributedString(string: appendedLine, attributes: attributes))

    if wasViewingTail {
      textView.scrollToEndOfDocument(nil)
    } else {
      textView.setSelectedRange(previousSelection)
    }
  }
}

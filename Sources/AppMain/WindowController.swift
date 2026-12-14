import AppKit
import EmulatorCore

@MainActor
final class WindowController: NSWindowController {
  private weak var runtimeViewController: Retro7800ViewController?

  convenience init(romURL: URL?) {
    let contentRect = NSRect(x: 0, y: 0, width: 980, height: 720)
    let window = InputWindow(
      contentRect: contentRect,
      styleMask: [.titled, .closable, .miniaturizable, .resizable],
      backing: .buffered,
      defer: false
    )
    window.title = "Retro7800"
    window.minSize = NSSize(width: 640, height: 480)

    let viewController = Retro7800ViewController(romURL: romURL)
    window.contentViewController = viewController
    window.inputResponder = viewController

    self.init(window: window)
    window.setContentSize(contentRect.size)
    window.center()
    runtimeViewController = viewController
  }

  @objc
  func openDocument(_ sender: Any?) {
    runtimeViewController?.openDocument(sender)
  }

  @objc
  func unloadDocument(_ sender: Any?) {
    runtimeViewController?.unloadDocument(sender)
  }

  @objc
  func chooseROMDirectory(_ sender: Any?) {
    runtimeViewController?.chooseROMDirectory(sender)
  }

  @objc
  func revealROMDirectory(_ sender: Any?) {
    runtimeViewController?.revealROMDirectory(sender)
  }
}

@MainActor
protocol RuntimeInputResponder: AnyObject {
  @discardableResult
  func handleKeyDown(_ event: NSEvent) -> Bool
  @discardableResult
  func handleKeyUp(_ event: NSEvent) -> Bool
}

@MainActor
final class InputWindow: NSWindow {
  weak var inputResponder: RuntimeInputResponder?

  override func sendEvent(_ event: NSEvent) {
    switch event.type {
    case .keyDown:
      if shouldLetAppKitHandle(event) == false, inputResponder?.handleKeyDown(event) == true {
        return
      }
    case .keyUp:
      if shouldLetAppKitHandle(event) == false, inputResponder?.handleKeyUp(event) == true {
        return
      }
    default:
      break
    }

    super.sendEvent(event)
  }

  override func keyDown(with event: NSEvent) {
    if shouldLetAppKitHandle(event) {
      super.keyDown(with: event)
      return
    }
    if inputResponder?.handleKeyDown(event) != true {
      super.keyDown(with: event)
    }
  }

  override func keyUp(with event: NSEvent) {
    if shouldLetAppKitHandle(event) {
      super.keyUp(with: event)
      return
    }
    if inputResponder?.handleKeyUp(event) != true {
      super.keyUp(with: event)
    }
  }

  private func shouldLetAppKitHandle(_ event: NSEvent) -> Bool {
    let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
    return flags.contains(.command)
  }
}

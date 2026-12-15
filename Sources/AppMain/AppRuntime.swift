import AppKit
import EmulatorCore
import Foundation
import SwiftUI

@MainActor
enum Retro7800Application {
  static func launch(romURL: URL?) {
    let app = NSApplication.shared
    let delegate = ApplicationDelegate(romURL: romURL)
    app.setActivationPolicy(.regular)
    app.delegate = delegate
    withExtendedLifetime(delegate) { app.run() }
  }
}

@MainActor
final class ApplicationDelegate: NSObject, NSApplicationDelegate {
  private let romURL: URL?
  private var settingsWindow: NSWindow?
  private let recentMenu = NSMenu(title: "Open Recent")
  private let slotMenu = NSMenu(title: "Save Slot")
  private let gameMenu = NSMenu(title: "Game")
  private var game: Retro7800ViewController? {
    windowController?.window?.contentViewController as? Retro7800ViewController
  }
  private var windowController: WindowController?

  init(romURL: URL?) {
    self.romURL = romURL
  }

  func applicationDidFinishLaunching(_ notification: Notification) {
    Retro7800Paths.ensureDefaultDirectoriesExist()
    Retro7800Log.info("Application launched")
    installMainMenu()
    let prefs = Preferences.shared
    let last = prefs.options.reopen ? prefs.recent.first.map { URL(fileURLWithPath: $0) } : nil
    let controller = WindowController(romURL: romURL ?? last)
    windowController = controller
    prefs.changed = { [weak self] in self?.game?.applySettings() }
    prefs.foldersChanged = { [weak self] in self?.game?.refreshROMDirectorySelection(nil) }
    controller.showWindow(nil)
    if prefs.options.fullscreen { controller.window?.toggleFullScreen(nil) }
    NSApp.activate(ignoringOtherApps: true)
  }

  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    true
  }

  @objc
  private func openDocument(_ sender: Any?) {
    windowController?.openDocument(sender)
  }

  @objc
  private func unloadDocument(_ sender: Any?) {
    windowController?.unloadDocument(sender)
  }

  @objc
  private func chooseROMDirectory(_ sender: Any?) {
    windowController?.chooseROMDirectory(sender)
  }

  @objc
  private func revealROMDirectory(_ sender: Any?) {
    windowController?.revealROMDirectory(sender)
  }

  @objc
  private func showLogWindow(_ sender: Any?) {
    Retro7800Log.showWindow()
  }

  @objc private func showLicenses() {
    let files = ["LICENSE", "LGPL-2.0", "ThirdPartyNotices"].compactMap {
      Bundle.main.url(forResource: $0, withExtension: "txt")
    }
    NSWorkspace.shared.activateFileViewerSelecting(files)
  }

  private func installMainMenu() {
    let mainMenu = NSMenu(title: "MainMenu")

    let appMenuItem = NSMenuItem()
    mainMenu.addItem(appMenuItem)

    let appMenu = NSMenu(title: "Retro7800")
    appMenu.addItem(
      withTitle: "About Retro7800",
      action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
    if Bundle.main.url(forResource: "ThirdPartyNotices", withExtension: "txt") != nil {
      appMenu.addItem(withTitle: "Licenses…", action: #selector(showLicenses), keyEquivalent: "")
        .target = self
    }
    appMenu.addItem(.separator())
    appMenu.addItem(withTitle: "Settings...", action: #selector(showSettings), keyEquivalent: ",")
      .target = self
    appMenu.addItem(.separator())
    let quitItem = NSMenuItem(
      title: "Quit Retro7800",
      action: #selector(NSApplication.terminate(_:)),
      keyEquivalent: "q"
    )
    quitItem.keyEquivalentModifierMask = [.command]
    appMenu.addItem(quitItem)
    mainMenu.setSubmenu(appMenu, for: appMenuItem)

    let fileMenuItem = NSMenuItem()
    mainMenu.addItem(fileMenuItem)

    let fileMenu = NSMenu(title: "File")
    let openItem = NSMenuItem(
      title: "Open…",
      action: #selector(openDocument(_:)),
      keyEquivalent: "o"
    )
    openItem.keyEquivalentModifierMask = [.command]
    openItem.target = self
    fileMenu.addItem(openItem)
    recentMenu.delegate = self
    fileMenu.addItem(withTitle: "Open Recent", action: nil, keyEquivalent: "").submenu = recentMenu
    let chooseROMFolderItem = NSMenuItem(
      title: "Choose ROM Folder…",
      action: #selector(chooseROMDirectory(_:)),
      keyEquivalent: "o"
    )
    chooseROMFolderItem.keyEquivalentModifierMask = [.command, .option]
    chooseROMFolderItem.target = self
    fileMenu.addItem(chooseROMFolderItem)
    let revealROMFolderItem = NSMenuItem(
      title: "Show ROM Folder in Finder",
      action: #selector(revealROMDirectory(_:)),
      keyEquivalent: "r"
    )
    revealROMFolderItem.keyEquivalentModifierMask = [.command, .option]
    revealROMFolderItem.target = self
    fileMenu.addItem(revealROMFolderItem)
    fileMenu.addItem(.separator())
    let unloadItem = NSMenuItem(
      title: "Return to Library",
      action: #selector(unloadDocument(_:)),
      keyEquivalent: "l"
    )
    unloadItem.keyEquivalentModifierMask = [.command, .shift]
    unloadItem.target = self
    fileMenu.addItem(unloadItem)
    mainMenu.setSubmenu(fileMenu, for: fileMenuItem)

    let editMenuItem = NSMenuItem()
    mainMenu.addItem(editMenuItem)

    let editMenu = NSMenu(title: "Edit")
    let undoItem = NSMenuItem(
      title: "Undo",
      action: Selector(("undo:")),
      keyEquivalent: "z"
    )
    undoItem.keyEquivalentModifierMask = [.command]
    editMenu.addItem(undoItem)
    let redoItem = NSMenuItem(
      title: "Redo",
      action: Selector(("redo:")),
      keyEquivalent: "Z"
    )
    redoItem.keyEquivalentModifierMask = [.command, .shift]
    editMenu.addItem(redoItem)
    editMenu.addItem(.separator())
    let cutItem = NSMenuItem(
      title: "Cut",
      action: #selector(NSText.cut(_:)),
      keyEquivalent: "x"
    )
    cutItem.keyEquivalentModifierMask = [.command]
    editMenu.addItem(cutItem)
    let copyItem = NSMenuItem(
      title: "Copy",
      action: #selector(NSText.copy(_:)),
      keyEquivalent: "c"
    )
    copyItem.keyEquivalentModifierMask = [.command]
    editMenu.addItem(copyItem)
    let pasteItem = NSMenuItem(
      title: "Paste",
      action: #selector(NSText.paste(_:)),
      keyEquivalent: "v"
    )
    pasteItem.keyEquivalentModifierMask = [.command]
    editMenu.addItem(pasteItem)
    editMenu.addItem(.separator())
    let selectAllItem = NSMenuItem(
      title: "Select All",
      action: #selector(NSResponder.selectAll(_:)),
      keyEquivalent: "a"
    )
    selectAllItem.keyEquivalentModifierMask = [.command]
    editMenu.addItem(selectAllItem)
    mainMenu.setSubmenu(editMenu, for: editMenuItem)

    let gameRoot = NSMenuItem()
    mainMenu.addItem(gameRoot)
    gameRoot.submenu = gameMenu
    gameMenu.delegate = self
    func command(_ title: String, _ key: String, _ tag: Int) {
      let item = gameMenu.addItem(
        withTitle: title, action: #selector(runCommand(_:)), keyEquivalent: key)
      item.tag = tag
      item.target = self
    }
    command("Pause", "p", 1)
    command("Reset", "r", 2)
    command("Save Screenshot…", "k", 8)
    command("Fast Forward", "d", 9)
    gameMenu.addItem(.separator())
    command("Quick Save", "s", 3)
    command("Quick Load", "l", 4)
    command("Load Automatic Save", "", 5)
    gameMenu.addItem(withTitle: "Save Slot", action: nil, keyEquivalent: "").submenu = slotMenu
    slotMenu.delegate = self
    gameMenu.addItem(.separator())
    command("Mute", "u", 6)
    command("Enter Full Screen", "f", 7)
    gameMenu.items.last?.keyEquivalentModifierMask = [.control, .command]
    let windowMenuItem = NSMenuItem()
    mainMenu.addItem(windowMenuItem)

    let windowMenu = NSMenu(title: "Window")
    windowMenu.addItem(
      withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
    windowMenu.addItem(
      withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
    windowMenu.addItem(.separator())
    let logItem = NSMenuItem(
      title: "Show Logs",
      action: #selector(showLogWindow(_:)),
      keyEquivalent: "y"
    )
    logItem.keyEquivalentModifierMask = [.command, .shift]
    logItem.target = self
    windowMenu.addItem(logItem)
    mainMenu.setSubmenu(windowMenu, for: windowMenuItem)

    NSApp.mainMenu = mainMenu
  }
}

extension ApplicationDelegate: NSMenuDelegate, NSMenuItemValidation, NSWindowDelegate {
  func windowWillClose(_ notification: Notification) {
    if let window = notification.object as? NSWindow, window === settingsWindow,
      let main = windowController?.window, main.isVisible
    {
      main.makeKeyAndOrderFront(nil)
    }
  }

  func applicationWillTerminate(_ notification: Notification) { game?.finishSession() }

  @objc func showSettings() {
    if settingsWindow == nil {
      let window = SettingsWindow(
        contentViewController: NSHostingController(
          rootView:
            PreferencesView { [weak self] in self?.settingsWindow?.performClose(nil) }))
      window.delegate = self
      window.styleMask = [.titled, .closable]
      window.title = "Retro7800 Settings"
      window.isReleasedWhenClosed = false
      window.collectionBehavior.insert(.fullScreenAuxiliary)
      window.center()
      settingsWindow = window
    }
    settingsWindow?.makeKeyAndOrderFront(nil)
  }

  @objc private func runCommand(_ item: NSMenuItem) {
    switch item.tag {
    case 1: game?.togglePause()
    case 2: game?.resetConsole()
    case 3: game?.save()
    case 4: game?.loadState()
    case 5: game?.loadState(automatic: true)
    case 6: Preferences.shared.options.mute.toggle()
    case 8: game?.saveScreenshot()
    case 9: game?.toggleFastForward()
    case 7: windowController?.window?.toggleFullScreen(nil)
    default: break
    }
  }

  func validateMenuItem(_ item: NSMenuItem) -> Bool {
    if item.action == #selector(runCommand(_:)), ![6, 7].contains(item.tag) {
      guard let game, game.isPlaying else { return false }
      if item.tag == 4 || item.tag == 5 { return game.hasSave(automatic: item.tag == 5) }
    }
    return true
  }

  func menuNeedsUpdate(_ menu: NSMenu) {
    let prefs = Preferences.shared
    if menu === recentMenu {
      menu.removeAllItems()
      for path in prefs.recent {
        let url = URL(fileURLWithPath: path)
        let item = menu.addItem(
          withTitle: url.deletingPathExtension().lastPathComponent,
          action: #selector(openRecent(_:)), keyEquivalent: "")
        item.target = self
        item.representedObject = url
        item.toolTip = path
      }
      if menu.items.isEmpty {
        menu.addItem(withTitle: "No Recent Games", action: nil, keyEquivalent: "")
      }
    } else if menu === slotMenu {
      menu.removeAllItems()
      for slot in 1...9 {
        let item = menu.addItem(
          withTitle: "Slot \(slot)", action: #selector(selectSlot(_:)), keyEquivalent: String(slot))
        item.tag = slot
        item.target = self
        item.state = slot == prefs.options.slot ? .on : .off
      }
    } else if menu === gameMenu {
      menu.item(withTag: 1)?.title = game?.isPaused == true ? "Resume" : "Pause"
      menu.item(withTag: 9)?.state = game?.fastForward == true ? .on : .off
      menu.item(withTag: 6)?.state = prefs.options.mute ? .on : .off
      menu.item(withTag: 7)?.title =
        windowController?.window?.styleMask.contains(.fullScreen) == true
        ? "Exit Full Screen" : "Enter Full Screen"
      slotMenu.title = "Save Slot \(prefs.options.slot)"
      menu.items.first { $0.submenu === slotMenu }?.title = slotMenu.title
    }
  }

  @objc private func selectSlot(_ item: NSMenuItem) { Preferences.shared.options.slot = item.tag }
  @objc private func openRecent(_ item: NSMenuItem) {
    if let url = item.representedObject as? URL { game?.loadROM(at: url) }
  }
}

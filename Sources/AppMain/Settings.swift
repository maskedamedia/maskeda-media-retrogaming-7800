import EmulatorCore
import GameController
import SwiftUI

struct Options: Codable, Equatable {
  var reopen = false, fullscreen = false, integer = false, smooth = false, crt = false
  var aspect = 0, lines = 0.0
  var volume = 0.75, mute = false, filter = false, latency = 2
  var region = -1, speed = 1.0, leftB = false, rightB = false, bios = ""
  var autoSave = false, resume = false, slot = 1
  var counter = false, debug = false, deadZone = 0.35, swapPads = false
  var keys = KeyboardMapping.defaults
  var keyboard: KeyboardMapping { KeyboardMapping(keys: keys) }
  static let actions = [
    "Up", "Down", "Left", "Right", "Fire 1", "Fire 2", "Reset", "Select", "Pause",
  ]
  static let choices: [(Int, String)] = [
    (126, "↑"), (125, "↓"), (123, "←"), (124, "→"), (36, "Return"), (49, "Space"), (48, "Tab"),
    (0, "A"), (11, "B"), (8, "C"), (2, "D"), (14, "E"), (3, "F"), (5, "G"), (4, "H"), (34, "I"),
    (38, "J"),
    (40, "K"), (37, "L"), (46, "M"), (45, "N"), (31, "O"), (35, "P"), (12, "Q"), (15, "R"),
    (1, "S"),
    (17, "T"), (32, "U"), (9, "V"), (13, "W"), (7, "X"), (16, "Y"), (6, "Z"),
    (18, "1"), (19, "2"), (20, "3"), (21, "4"), (23, "5"), (22, "6"), (26, "7"), (28, "8"),
    (25, "9"), (29, "0"),
  ]

}

@MainActor
final class Preferences: ObservableObject {
  static let shared = Preferences()
  private static let key = "playbackSettings.v1"
  @Published var options: Options {
    didSet {
      if let data = try? JSONEncoder().encode(options) {
        UserDefaults.standard.set(data, forKey: Self.key)
      }
      changed?()
    }
  }
  var changed: (() -> Void)?
  var foldersChanged: (() -> Void)?
  @Published var recent = UserDefaults.standard.stringArray(forKey: "recentGames") ?? [] {
    didSet { UserDefaults.standard.set(recent, forKey: "recentGames") }
  }
  init() {
    let data = UserDefaults.standard.data(forKey: Self.key) ?? Data()
    let saved = try? JSONDecoder().decode(Options.self, from: data)
    if let saved, saved.keys.count == Options().keys.count {
      options = saved
    } else {
      options = Options()
    }
  }
  func remember(_ url: URL) {
    recent = [url.path] + recent.filter { $0 != url.path }.prefix(9)
  }
  func folder(_ key: String, path: String?) {
    UserDefaults.standard.set(path, forKey: key)
    Retro7800Paths.ensureDefaultDirectoriesExist()
    objectWillChange.send()
    foldersChanged?()
  }
  func reset() {
    options = Options()
    folder("romDirectoryPath", path: nil)
    folder("saveDirectoryPath", path: nil)
  }
}

@MainActor
final class SettingsWindow: NSWindow {
  override func cancelOperation(_ sender: Any?) { performClose(sender) }
  override func sendEvent(_ event: NSEvent) {
    if event.type == .keyDown && event.keyCode == 53 && attachedSheet == nil {
      performClose(nil)
      return
    }
    super.sendEvent(event)
  }
}

struct PreferencesView: View {
  let done: () -> Void
  @ObservedObject var preferences = Preferences.shared
  @State private var section = 0
  @State private var player = 0
  @State private var confirming = false
  private let sections = [
    "General", "Video", "Audio", "Controllers", "Emulation", "Save States", "Advanced",
  ]
  private let symbols = [
    "gearshape", "display", "speaker.wave.2", "gamecontroller", "cpu", "square.and.arrow.down",
    "wrench.and.screwdriver",
  ]
  private var o: Options { preferences.options }

  var body: some View {
    HStack(spacing: 0) {
      VStack(alignment: .leading, spacing: 6) {
        HStack {
          Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 34, height: 34)
          Text("Retro7800").font(.headline)
        }.padding(.bottom, 14)
        ForEach(sections.indices, id: \.self) { i in
          Button {
            section = i
          } label: {
            HStack {
              Image(systemName: symbols[i]).frame(width: 21).foregroundStyle(
                section == i ? Color.white : Color.accentColor)
              Text(sections[i])
              Spacer()
            }.padding(8).background(
              section == i ? Color.accentColor : Color.clear, in: RoundedRectangle(cornerRadius: 7)
            )
            .foregroundStyle(section == i ? Color.white : Color.primary).contentShape(Rectangle())
          }.buttonStyle(.plain)
        }
        Spacer()
        Button("Restore Defaults...") { confirming = true }
          .alert("Restore all settings?", isPresented: $confirming) {
            Button("Cancel", role: .cancel) {}
            Button("Restore Defaults") { preferences.reset() }
          } message: {
            Text(
              "This resets controls and folder choices. Your games, saves and history stay on disk."
            )
          }
      }.padding(16).frame(width: 178).background(.bar)
      Divider()
      VStack(alignment: .leading, spacing: 0) {
        Text(sections[section]).font(.title2.bold()).padding(.leading, 22).padding(.top, 18)
        Form { controls }.formStyle(.grouped).id(section)
        Divider()
        HStack {
          Text("Changes save automatically.").font(.caption).foregroundStyle(.secondary)
          Spacer()
          Button("Done", action: done).keyboardShortcut(.defaultAction)
            .buttonStyle(.borderedProminent).controlSize(.large)
        }.padding(.horizontal, 20).padding(.vertical, 12)
      }
    }.frame(width: 680, height: 540)
  }

  private func folder(_ title: String, _ key: String, _ url: URL) -> some View {
    Section(title) {
      Text(url.path).lineLimit(2).truncationMode(.middle).textSelection(.enabled)
      HStack {
        Button("Choose Folder...") {
          let panel = NSOpenPanel()
          panel.canChooseFiles = false
          panel.canChooseDirectories = true
          panel.canCreateDirectories = true
          panel.directoryURL = url
          if panel.runModal() == .OK, let path = panel.url?.path {
            preferences.folder(key, path: path)
          }
        }
        Button("Show in Finder") { NSWorkspace.shared.open(url) }
      }
    }
  }

  private func slider(_ title: String, value: Binding<Double>, max: Double = 1) -> some View {
    LabeledContent(title) {
      Slider(value: value, in: 0...max, step: 0.01).frame(width: 170)
      Text(value.wrappedValue, format: .percent.precision(.fractionLength(0))).monospacedDigit()
        .frame(width: 48)
    }
  }

  @ViewBuilder private var controls: some View {
    let settings = $preferences.options
    let folders = Retro7800Paths.savedDirectories()
    switch section {
    case 0:
      Section("Startup") {
        Toggle("Reopen the last cartridge", isOn: settings.reopen)
        Toggle("Enter full screen on launch", isOn: settings.fullscreen)
      }
      folder("ROM Library", "romDirectoryPath", folders.roms)
      Section("Recent Games") {
        Text("\(preferences.recent.count) of 10 games in File > Open Recent")
        Button("Clear History") { preferences.recent = [] }.disabled(preferences.recent.isEmpty)
      }
    case 1:
      Section("Picture") {
        Picker("Aspect ratio", selection: settings.aspect) {
          Text("Classic 4:3").tag(0)
          Text("Square pixels").tag(1)
          Text("Fill window").tag(2)
        }
        Toggle("Integer scaling", isOn: settings.integer).disabled(o.aspect == 2)
        Toggle("Smooth pixels", isOn: settings.smooth)
      }
      Section("CRT") {
        Toggle("Phosphor mask and edge shading", isOn: settings.crt)
        slider("Scanlines", value: settings.lines, max: 0.8)
      }
      Text("Use Control-Command-F to switch full screen on or off.").foregroundStyle(.secondary)
    case 2:
      Section("Output") {
        Toggle("Mute", isOn: settings.mute)
        slider("Volume", value: settings.volume)
        Toggle("Low-pass filter", isOn: settings.filter)
        Picker("Audio buffer", selection: settings.latency) {
          Text("Low (1 frame)").tag(1)
          Text("Balanced (2 frames)").tag(2)
          Text("Stable (4 frames)").tag(4)
        }
      }
      Text("A larger buffer can reduce crackling. Audio is muted at half and double speed.")
    case 3:
      Section {
        Picker("Keyboard", selection: $player) {
          Text("Player 1").tag(0)
          Text("Player 2").tag(1)
          Text("Console").tag(2)
        }.pickerStyle(.segmented).labelsHidden()
        ForEach(0..<(player == 2 ? 3 : 6), id: \.self) { i in
          let index = player * 6 + i
          Picker(
            Options.actions[player == 2 ? i + 6 : i],
            selection: Binding(
              get: { o.keys[index] },
              set: { code in
                var keys = o.keys
                if let old = keys.firstIndex(of: code) { keys[old] = keys[index] }
                keys[index] = code
                preferences.options.keys = keys
              })
          ) {
            ForEach(Options.choices, id: \.0) { item in Text(item.1).tag(item.0) }
          }
        }
        if player == 0 && o.keyboard.action(49) == 4 && o.keys[4] != 49 {
          Text("Space also fires Player 1's first button.").font(.caption)
        }
        if player == 2 {
          Text("Reset starts some games and restarts others. Command-R always sends Reset.").font(
            .caption)
        }
        Text("Choosing a key already in use swaps the two bindings. Esc always opens the library.")
          .font(.caption)
      }
      Section("Gamepads") {
        slider("Stick dead zone", value: settings.deadZone, max: 0.8)
        Toggle("Swap controller ports", isOn: settings.swapPads)
        TimelineView(.periodic(from: .now, by: 2)) { _ in
          let pads = GCController.controllers().filter { $0.extendedGamepad != nil }
          ForEach(0..<2, id: \.self) { n in
            let index = o.swapPads ? 1 - n : n
            LabeledContent(
              "Player \(n+1)",
              value: pads.indices.contains(index) ? pads[index].vendorName ?? "Gamepad" : "Keyboard"
            )
          }
        }
        Text(
          "Connect a USB or Bluetooth gamepad through macOS. Use the D-pad or left stick and buttons A and B."
        ).font(.caption)
      }
    case 4:
      Section("Console") {
        Picker("Speed", selection: settings.speed) {
          Text("Half").tag(0.5)
          Text("Normal").tag(1.0)
          Text("Double").tag(2.0)
        }
        ForEach(0..<2, id: \.self) { n in
          Picker(
            n == 0 ? "Left difficulty" : "Right difficulty",
            selection: n == 0 ? settings.leftB : settings.rightB
          ) {
            Text("A").tag(false)
            Text("B").tag(true)
          }.pickerStyle(.segmented)
        }
      }
      Section("Next Cartridge Launch") {
        Picker("Region", selection: settings.region) {
          Text("Automatic").tag(-1)
          Text("NTSC (60 Hz)").tag(0)
          Text("PAL (50 Hz)").tag(1)
        }
        LabeledContent(
          "BIOS",
          value: o.bios.isEmpty ? "Skip boot ROM" : URL(fileURLWithPath: o.bios).lastPathComponent)
        HStack {
          Button("Choose BIOS...") {
            let panel = NSOpenPanel()
            if panel.runModal() == .OK, let url = panel.url { preferences.options.bios = url.path }
          }
          Button("Remove") { preferences.options.bios = "" }.disabled(o.bios.isEmpty)
        }
        Text("Choose a BIOS matching the region. Change region or BIOS by reopening the game.")
          .font(.caption)
      }
    case 5:
      Section("Progress") {
        Picker("Quick save slot", selection: settings.slot) {
          ForEach(1...9, id: \.self) { Text("Slot \($0)").tag($0) }
        }
        Toggle("Save automatically when leaving a game", isOn: settings.autoSave)
        Toggle("Resume the automatic save on launch", isOn: settings.resume)
        Text(
          "Command-S overwrites the selected slot. Command-L loads it. Automatic saves use a separate file."
        ).font(.caption)
      }
      folder("Save Folder", "saveDirectoryPath", folders.save)
    default:
      Section("Diagnostics") {
        Toggle("Show frame rate and frame count", isOn: settings.counter)
        Toggle("Log playback statistics every five seconds", isOn: settings.debug)
        Button("Show Runtime Log") { Retro7800Log.showWindow() }
        Button("Show Logs in Finder") { NSWorkspace.shared.open(folders.logs) }
      }
      Section("Build") {
        LabeledContent(
          "Retro7800",
          value: Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "Development")
        LabeledContent("Playback", value: "ProSystem 8a88014")
      }
    }
  }
}

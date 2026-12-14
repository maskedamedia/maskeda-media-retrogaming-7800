import Foundation

enum Retro7800Paths {
  struct ROMItem: Hashable {
    let path: String
    let relativePath: String

    var name: String {
      URL(fileURLWithPath: path).lastPathComponent
    }
  }

  private enum DefaultsKey: String {
    case romDirectoryPath
    case systemDirectoryPath
    case saveDirectoryPath
    case logDirectoryPath
    case selectedROMPath
  }

  struct Directories {
    let root: URL
    let roms: URL
    let system: URL
    let save: URL
    let logs: URL
  }

  static func ensureDefaultDirectoriesExist() {
    let fileManager = FileManager.default
    let directories = savedDirectories()
    try? fileManager.createDirectory(
      at: directories.roms,
      withIntermediateDirectories: true
    )
    try? fileManager.createDirectory(
      at: directories.system,
      withIntermediateDirectories: true
    )
    try? fileManager.createDirectory(
      at: directories.save,
      withIntermediateDirectories: true
    )
    try? fileManager.createDirectory(
      at: directories.logs,
      withIntermediateDirectories: true
    )
  }

  static func savedDirectories() -> Directories {
    let defaults = UserDefaults.standard
    let fallback = defaultDirectories()
    return Directories(
      root: fallback.root,
      roms: URL(
        fileURLWithPath: defaults.string(forKey: DefaultsKey.romDirectoryPath.rawValue)
          ?? fallback.roms.path,
        isDirectory: true
      ),
      system: URL(
        fileURLWithPath: defaults.string(forKey: DefaultsKey.systemDirectoryPath.rawValue)
          ?? fallback.system.path,
        isDirectory: true
      ),
      save: URL(
        fileURLWithPath: defaults.string(forKey: DefaultsKey.saveDirectoryPath.rawValue)
          ?? fallback.save.path,
        isDirectory: true
      ),
      logs: URL(
        fileURLWithPath: defaults.string(forKey: DefaultsKey.logDirectoryPath.rawValue)
          ?? fallback.logs.path,
        isDirectory: true
      )
    )
  }

  static func defaultOpenDirectoryURL() -> URL {
    let defaults = UserDefaults.standard
    if let selectedROMPath = defaults.string(forKey: DefaultsKey.selectedROMPath.rawValue),
      selectedROMPath.isEmpty == false
    {
      let selectedURL = URL(fileURLWithPath: selectedROMPath)
      let directoryURL = selectedURL.deletingLastPathComponent()
      if FileManager.default.fileExists(atPath: directoryURL.path) {
        return directoryURL
      }
    }

    return savedDirectories().roms
  }

  static func selectedROMURL() -> URL? {
    guard
      let selectedROMPath = UserDefaults.standard.string(
        forKey: DefaultsKey.selectedROMPath.rawValue),
      selectedROMPath.isEmpty == false
    else {
      return nil
    }

    let url = URL(fileURLWithPath: selectedROMPath)
    return FileManager.default.fileExists(atPath: url.path) ? url : nil
  }

  static func availableROMs() -> [ROMItem] {
    let rootURL = savedDirectories().roms
    guard FileManager.default.fileExists(atPath: rootURL.path) else {
      return []
    }

    return recursiveROMItems(rootURL: rootURL)
      .sorted { $0.relativePath.localizedStandardCompare($1.relativePath) == .orderedAscending }
  }

  static func rememberLoadedROM(at url: URL) {
    let defaults = UserDefaults.standard
    defaults.set(url.path, forKey: DefaultsKey.selectedROMPath.rawValue)
  }

  static func rememberROMDirectory(at url: URL) {
    UserDefaults.standard.set(url.path, forKey: DefaultsKey.romDirectoryPath.rawValue)
  }

  private static func defaultDirectories() -> Directories {
    let home = FileManager.default.homeDirectoryForCurrentUser
    let root = home.appendingPathComponent("Documents/Retro7800", isDirectory: true)
    return Directories(
      root: root,
      roms: root.appendingPathComponent("ROMs", isDirectory: true),
      system: root.appendingPathComponent("System", isDirectory: true),
      save: root.appendingPathComponent("Save", isDirectory: true),
      logs: root.appendingPathComponent("Logs", isDirectory: true)
    )
  }

  private static let supportedROMExtensions: Set<String> = ["a78", "bin", "rom"]

  private static func recursiveROMItems(rootURL: URL) -> [ROMItem] {
    let fileManager = FileManager.default
    guard
      let enumerator = fileManager.enumerator(
        at: rootURL,
        includingPropertiesForKeys: [.isDirectoryKey],
        options: [.skipsHiddenFiles]
      )
    else {
      return []
    }

    var roms: [ROMItem] = []
    for case let url as URL in enumerator {
      guard supportedROMExtensions.contains(url.pathExtension.lowercased()) else {
        continue
      }

      let relativePath = url.path.replacingOccurrences(of: rootURL.path + "/", with: "")
      roms.append(ROMItem(path: url.path, relativePath: relativePath))
    }
    return roms
  }
}

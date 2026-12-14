// swift-tools-version: 6.2
import PackageDescription

let package = Package(
  name: "MaskedaMediaRetrogaming7800",
  platforms: [
    .macOS(.v14)
  ],
  products: [
    .library(
      name: "EmulatorCore",
      targets: ["EmulatorCore"]
    ),
    .executable(
      name: "Retro7800",
      targets: ["AppMain"]
    ),
  ],
  targets: [
    .target(
      name: "CProSystem",
      exclude: ["vendor/License.txt", "vendor/LGPL-2.0.txt", "vendor/bupboop/License.txt"],
      cSettings: [
        .headerSearchPath("vendor/core"),
        .headerSearchPath("vendor/libretro-common/include"),
        .define("__LIBRETRO__"),
      ]
    ),
    .target(
      name: "EmulatorCore",
      dependencies: ["CProSystem"]
    ),
    .executableTarget(
      name: "AppMain",
      dependencies: ["EmulatorCore"]
    ),
    .testTarget(
      name: "EmulatorCoreTests",
      dependencies: ["EmulatorCore"]
    ),
  ]
)

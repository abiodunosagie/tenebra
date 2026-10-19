import Foundation
import ImageIO
import UniformTypeIdentifiers

// Writes the dynamic HEIC files macOS uses for its own changing wallpapers, so macOS switches
// the frames itself (with appearance or with the sun) even while Tenebra is not running.
//
// The format, read from Apple's own files on macOS 27: the first image carries XMP metadata in
// the `http://ns.apple.com/namespace/1.0/` namespace (prefix `apple_desktop`). Its value is a
// base64 binary plist:
// - `apple_desktop:apr` (Sonoma.heic): `{l: lightIndex, d: darkIndex}`.
// - `apple_desktop:solar` (Monterey Graphic.heic): `{ap: {l, d}, si: [{i: index, a: altitude, z: azimuth}]}`.
enum DynamicHEIC {
  static let namespace = "http://ns.apple.com/namespace/1.0/"
  static let prefix = "apple_desktop"
  static let scratchPrefix = ".tenebra-"

  struct SunPosition: Equatable, Sendable {
    let index: Int
    let altitude: Double
    let azimuth: Double
  }

  enum Kind: Equatable, Sendable {
    // Frame 0 is light, frame 1 is dark.
    case appearance
    case solar(positions: [SunPosition], light: Int, dark: Int)

    var key: String {
      switch self {
      case .appearance: "apr"
      case .solar: "solar"
      }
    }
  }

  enum WriteError: Error { case unreadableImage(URL), encoder, metadata, frameCount }

  // How many frames the metadata describes; the file must hold exactly that many.
  static func expectedFrames(for kind: Kind) -> Int {
    switch kind {
    case .appearance: 2
    case let .solar(positions, _, _): Set(positions.map(\.index)).count
    }
  }

  static func metadataPlist(for kind: Kind) throws -> Data {
    let value: [String: Any]
    switch kind {
    case .appearance:
      value = ["l": 0, "d": 1]
    case let .solar(positions, light, dark):
      value = [
        "ap": ["l": light, "d": dark],
        "si": positions.map { ["i": $0.index, "a": $0.altitude, "z": $0.azimuth] },
      ]
    }
    return try PropertyListSerialization.data(fromPropertyList: value, format: .binary, options: 0)
  }

  // Encodes the frames, in index order, into one HEIC. Writes into a private temporary folder
  // next to the destination and moves the file into place, so a half-written file never reaches
  // the desktop. The whole folder goes afterwards, including ImageIO's own scratch file, which
  // it leaves behind when encoding stops part way.
  static func write(frames: [URL], kind: Kind, to destination: URL) throws {
    guard frames.count == expectedFrames(for: kind) else { throw WriteError.frameCount }
    let scratch = destination.deletingLastPathComponent().appending(path: "\(scratchPrefix)\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: scratch) }
    let temporary = scratch.appending(path: destination.lastPathComponent)

    guard let output = CGImageDestinationCreateWithURL(
      temporary as CFURL, UTType.heic.identifier as CFString, frames.count, nil)
    else { throw WriteError.encoder }

    let metadata = CGImageMetadataCreateMutable()
    let encoded = try metadataPlist(for: kind).base64EncodedString()
    guard CGImageMetadataRegisterNamespaceForPrefix(metadata, namespace as CFString, prefix as CFString, nil),
          CGImageMetadataSetValueWithPath(metadata, nil, "\(prefix):\(kind.key)" as CFString, encoded as CFString)
    else { throw WriteError.metadata }

    // The sources are already compressed HEIC; a high quality keeps re-encoding loss invisible.
    let options = [kCGImageDestinationLossyCompressionQuality: 0.92] as CFDictionary
    for (index, frame) in frames.enumerated() {
      // One full-size frame in memory at a time; a 5K day has 30+ of them.
      try autoreleasepool {
        guard let source = CGImageSourceCreateWithURL(frame as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else { throw WriteError.unreadableImage(frame) }
        if index == 0 {
          CGImageDestinationAddImageAndMetadata(output, image, metadata, options)
        } else {
          CGImageDestinationAddImage(output, image, options)
        }
      }
    }
    guard CGImageDestinationFinalize(output) else { throw WriteError.encoder }
    _ = try FileManager.default.replaceItemAt(destination, withItemAt: temporary)
  }
}

import CoreGraphics
import Foundation
import ImageIO

// A very large picture cut into tiles at halving sizes, on disk, so Look Closer shows any part
// at any zoom while holding only the tiles on screen. Level 0 is the largest (up to
// Originals.maxSide on the long side); each next level is half the size, down to one tile.
struct TilePyramid: Codable, Equatable, Sendable {
  static let tileSize = 512
  static let infoFile = "pyramid.json"

  let width: Int
  let height: Int
  let levels: Int

  static func levels(width: Int, height: Int) -> Int {
    var levels = 1, side = max(width, height)
    while side > tileSize {
      side = (side + 1) / 2
      levels += 1
    }
    return levels
  }

  // Tiles of a level, columns by rows.
  func grid(level: Int) -> (columns: Int, rows: Int) {
    let span = Self.tileSize << level
    return ((width + span - 1) / span, (height + span - 1) / span)
  }

  // The part of the level-0 picture a tile covers.
  func rect(level: Int, column: Int, row: Int) -> CGRect {
    let span = Self.tileSize << level
    let x = column * span, y = row * span
    return CGRect(x: x, y: y, width: min(span, width - x), height: min(span, height - y))
  }

  static func tileName(level: Int, column: Int, row: Int) -> String { "\(level)-\(column)-\(row).jpg" }

  static func read(from folder: URL) -> TilePyramid? {
    guard let data = try? Data(contentsOf: folder.appending(path: infoFile)) else { return nil }
    return try? JSONDecoder().decode(TilePyramid.self, from: data)
  }

  // Cuts `source` into `folder` (written last: a folder without pyramid.json is unfinished).
  // Each level is decoded from the source at its own size, so only one level is ever in memory.
  static func build(from source: URL, into folder: URL, maxSide: Int) throws -> TilePyramid {
    guard let image = CGImageSourceCreateWithURL(source as CFURL, nil),
          let size = size(of: image)
    else { throw CocoaError(.fileReadCorruptFile) }
    let fit = min(1, Double(maxSide) / Double(max(size.width, size.height)))
    let width = Int((Double(size.width) * fit).rounded()), height = Int((Double(size.height) * fit).rounded())
    let pyramid = TilePyramid(width: width, height: height, levels: levels(width: width, height: height))
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    for level in 0..<pyramid.levels {
      try autoreleasepool {
        guard let picture = decode(image, side: max(width, height) >> level) else { throw CocoaError(.fileReadCorruptFile) }
        // The level's own pixels per level-0 pixel (a decode may round a pixel either way).
        let scale = Double(picture.width) / Double(pyramid.width)
        let (columns, rows) = pyramid.grid(level: level)
        for row in 0..<rows {
          for column in 0..<columns {
            let area = pyramid.rect(level: level, column: column, row: row)
            let crop = CGRect(x: area.minX * scale, y: area.minY * scale, width: area.width * scale, height: area.height * scale)
              .integral.intersection(CGRect(x: 0, y: 0, width: picture.width, height: picture.height))
            guard let tile = picture.cropping(to: crop), let jpeg = PhoneComposer.jpeg(tile) else { continue }
            try jpeg.write(to: folder.appending(path: tileName(level: level, column: column, row: row)))
          }
        }
      }
    }
    try JSONEncoder().encode(pyramid).write(to: folder.appending(path: infoFile), options: .atomic)
    return pyramid
  }

  // Upright pixel size (EXIF orientations 5 to 8 turn the picture a quarter).
  private static func size(of source: CGImageSource) -> (width: Int, height: Int)? {
    guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
          let width = properties[kCGImagePropertyPixelWidth] as? Int,
          let height = properties[kCGImagePropertyPixelHeight] as? Int, width > 0, height > 0
    else { return nil }
    let turned = (properties[kCGImagePropertyOrientation] as? Int).map { (5...8).contains($0) } ?? false
    return turned ? (height, width) : (width, height)
  }

  private static func decode(_ source: CGImageSource, side: Int) -> CGImage? {
    CGImageSourceCreateThumbnailAtIndex(source, 0, [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceCreateThumbnailWithTransform: true,
      kCGImageSourceThumbnailMaxPixelSize: side,
      kCGImageSourceShouldCacheImmediately: true,
    ] as CFDictionary)
  }
}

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

  // The level to draw at when one level-0 pixel covers `scale` device pixels: the smallest level
  // that still has a pixel for every device pixel.
  func level(forScale scale: Double) -> Int {
    scale >= 1 ? 0 : min(levels - 1, Int(floor(log2(1 / scale))))
  }

  // The tiles of `level` that `clip` (in level-0 pixels) touches.
  func tiles(level: Int, clip: CGRect) -> [(column: Int, row: Int)] {
    let span = CGFloat(Self.tileSize << level)
    let (columns, rows) = grid(level: level)
    let firstColumn = max(0, Int(clip.minX / span)), lastColumn = min(columns - 1, Int(clip.maxX / span))
    let firstRow = max(0, Int(clip.minY / span)), lastRow = min(rows - 1, Int(clip.maxY / span))
    guard firstColumn <= lastColumn, firstRow <= lastRow else { return [] }
    return (firstRow...lastRow).flatMap { row in (firstColumn...lastColumn).map { (column: $0, row: row) } }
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
          let size = ImageFiles.uprightSize(of: image)
    else { throw CocoaError(.fileReadCorruptFile) }
    let fit = min(1, Double(maxSide) / Double(max(size.width, size.height)))
    let width = Int((size.width * fit).rounded()), height = Int((size.height * fit).rounded())
    let pyramid = TilePyramid(width: width, height: height, levels: levels(width: width, height: height))
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    for level in 0..<pyramid.levels {
      try autoreleasepool {
        guard let picture = ImageFiles.decode(image, longestSide: max(width, height) >> level)
        else { throw CocoaError(.fileReadCorruptFile) }
        // The level's own pixels per level-0 pixel, across and down (a decode rounds each side).
        let scaleX = Double(picture.width) / Double(pyramid.width)
        let scaleY = Double(picture.height) / Double(pyramid.height)
        let (columns, rows) = pyramid.grid(level: level)
        for row in 0..<rows {
          for column in 0..<columns {
            let area = pyramid.rect(level: level, column: column, row: row)
            let crop = CGRect(x: area.minX * scaleX, y: area.minY * scaleY, width: area.width * scaleX, height: area.height * scaleY)
              .integral.intersection(CGRect(x: 0, y: 0, width: picture.width, height: picture.height))
            // A missing tile would be a hole for good, so a failure fails the whole build.
            guard let tile = picture.cropping(to: crop), let jpeg = PhoneComposer.jpeg(tile)
            else { throw CocoaError(.fileWriteUnknown) }
            try jpeg.write(to: folder.appending(path: tileName(level: level, column: column, row: row)))
          }
        }
      }
    }
    try JSONEncoder().encode(pyramid).write(to: folder.appending(path: infoFile), options: .atomic)
    return pyramid
  }
}

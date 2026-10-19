import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

// Hangs a portrait painting whole on a wide canvas, the way the owner's Rembrandt hangs: full
// height, centred, its own background tone carried out to the edges row by row (so the wall
// matches the painting's edge at every height), and the painting's sides feathered into it so
// there is no seam. Nothing of the painting is cropped.
enum PortraitComposer {
  static let fileName = "portrait.jpg"

  // Fraction of the painting's width faded into the wall on each side.
  static let feather = 0.20
  // Museum scans often carry a sliver of frame or bare canvas at the edges; this much is trimmed
  // from every side before hanging, so no frame line shows against the wall.
  static let trim = 0.025

  // `aspect` is the widest screen's width over height, so no screen crops the painting itself;
  // narrower screens only lose some of the extended wall at the sides.
  static func compose(_ data: Data, height: Int, aspect: Double) -> Data? {
    guard height > 0, aspect > 0,
          let source = CGImageSourceCreateWithData(data as CFData, nil),
          let scan = upright(source),
          let painting = trimmed(scan),
          let space = CGColorSpace(name: CGColorSpace.sRGB),
          let wall = edgeColumn(painting, space: space)
    else { return nil }
    // Never narrower than the painting plus its feathered sides, so nothing is cropped even on a
    // narrow or vertical screen.
    let paintingAspect = Double(painting.width) / Double(painting.height)
    let width = Int((Double(height) * max(aspect, paintingAspect * (1 + 2 * feather))).rounded())
    guard let canvas = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                 space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue),
          let mask = featherMask()
    else { return nil }
    canvas.interpolationQuality = .high
    canvas.draw(wall, in: CGRect(x: 0, y: 0, width: width, height: height))

    let paintedWidth = Double(height) * Double(painting.width) / Double(painting.height)
    let frame = CGRect(x: (Double(width) - paintedWidth) / 2, y: 0, width: paintedWidth, height: Double(height))
    canvas.saveGState()
    canvas.clip(to: frame, mask: mask)
    canvas.draw(painting, in: frame)
    canvas.restoreGState()

    guard let image = canvas.makeImage() else { return nil }
    let output = NSMutableData()
    guard let destination = CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil)
    else { return nil }
    CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.93] as CFDictionary)
    return CGImageDestinationFinalize(destination) ? output as Data : nil
  }

  // The full image turned the way its EXIF orientation says, as ImageCheck measured it.
  private static func upright(_ source: CGImageSource) -> CGImage? {
    guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
          let width = properties[kCGImagePropertyPixelWidth] as? Int,
          let height = properties[kCGImagePropertyPixelHeight] as? Int
    else { return nil }
    return CGImageSourceCreateThumbnailAtIndex(source, 0, [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceThumbnailMaxPixelSize: max(width, height),
      kCGImageSourceCreateThumbnailWithTransform: true,
    ] as CFDictionary)
  }

  private static func trimmed(_ image: CGImage) -> CGImage? {
    let dx = Int(Double(image.width) * trim), dy = Int(Double(image.height) * trim)
    return image.cropping(to: CGRect(x: dx, y: dy, width: image.width - 2 * dx, height: image.height - 2 * dy))
  }

  // A 1 px wide column that becomes the wall when stretched across the canvas. The painting's
  // outer columns are cut into bands from top to bottom; each band takes a dark percentile of
  // its pixels (so a face or a candle touching the edge never leaks into the wall), and the bands
  // are blended smoothly, so the wall follows the painting's background without stripes.
  private static func edgeColumn(_ painting: CGImage, space: CGColorSpace) -> CGImage? {
    let rows = 256, sample = 64, bands = 8
    var pixels = [UInt8](repeating: 0, count: sample * rows * 4)
    let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
      guard let context = CGContext(data: buffer.baseAddress, width: sample, height: rows, bitsPerComponent: 8,
                                    bytesPerRow: sample * 4, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
      else { return false }
      context.draw(painting, in: CGRect(x: 0, y: 0, width: sample, height: rows))
      return true
    }
    guard drawn else { return nil }
    let edgeColumns = [0, 1, 2, 3, sample - 4, sample - 3, sample - 2, sample - 1]
    let bandColours: [[Double]] = (0..<bands).map { band in
      let rowRange = (band * rows / bands)..<((band + 1) * rows / bands)
      let colours = rowRange.flatMap { y in
        edgeColumns.map { x in (0..<3).map { Double(pixels[(y * sample + x) * 4 + $0]) } }
      }
      let sorted = colours.sorted { luma($0) < luma($1) }
      return sorted[Int(Double(sorted.count - 1) * darkPercentile)]
    }
    var column = [UInt8](repeating: 255, count: rows * 4)
    for y in 0..<rows {
      // Position between band centres, eased, so neighbouring bands blend without a step.
      let position = (Double(y) + 0.5) / Double(rows) * Double(bands) - 0.5
      let lower = max(0, min(bands - 1, Int(position.rounded(.down))))
      let upper = min(bands - 1, lower + 1)
      let t = max(0, min(1, position - Double(lower)))
      let eased = t * t * (3 - 2 * t)
      for k in 0..<3 {
        let value = bandColours[lower][k] * (1 - eased) + bandColours[upper][k] * eased
        column[y * 4 + k] = UInt8(max(0, min(255, value)))
      }
    }
    return column.withUnsafeMutableBytes { buffer in
      CGContext(data: buffer.baseAddress, width: 1, height: rows, bitsPerComponent: 8, bytesPerRow: 4,
                space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)?.makeImage()
    }
  }

  // The wall takes this dark a share of each band's edge pixels (0 = darkest).
  static let darkPercentile = 0.3

  private static func luma(_ rgb: [Double]) -> Double {
    0.2126 * rgb[0] + 0.7152 * rgb[1] + 0.0722 * rgb[2]
  }

  // Opaque in the middle, easing to clear over the outer `feather` of each side.
  private static func featherMask() -> CGImage? {
    let width = 1024
    var values = [UInt8](repeating: 0, count: width)
    for x in 0..<width {
      let t = min(1, Double(min(x, width - 1 - x)) / (Double(width) * feather))
      values[x] = UInt8(255 * t * t * (3 - 2 * t))
    }
    return values.withUnsafeMutableBytes { buffer in
      CGContext(data: buffer.baseAddress, width: width, height: 1, bitsPerComponent: 8, bytesPerRow: width,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)?.makeImage()
    }
  }
}

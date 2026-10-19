import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

// Makes an iPhone lock screen from a library image. Portraits (and photos) fill the tall
// screen, centred, the way the owner's Rembrandt sits on his phone. A landscape painting is
// shown whole across the width, a little below the middle (clear of the clock), with its own
// top and bottom tones carried up and down the screen and its edges feathered in.
enum PhoneComposer {
  // An iPhone Pro Max screen; smaller iPhones scale it down cleanly.
  static let size = CGSize(width: 1290, height: 2796)
  static let feather = 0.15
  static let darkPercentile = 0.3
  // A kept-whole painting's centre, as a share of the screen height from the bottom: a little
  // below the middle, clear of the lock screen clock.
  static let paintingCentre = 0.42
  // The wall holds the top tone down to this share of the screen, then eases to the bottom tone
  // by `wallBlendEnd`.
  static let wallBlendStart = 0.3
  static let wallBlendEnd = 0.6
  // The painting is sampled this small to find its edge tones; the top and bottom `edgeRows`
  // rows of the sample count.
  static let sampleSize = 64
  static let edgeRows = 4

  static func compose(_ url: URL, keepWhole: Bool) -> Data? {
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
          let painting = CGImageSourceCreateImageAtIndex(source, 0, nil),
          let space = CGColorSpace(name: CGColorSpace.sRGB),
          let canvas = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8,
                                 bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
    else { return nil }
    canvas.interpolationQuality = .high
    let pw = Double(painting.width), ph = Double(painting.height)

    if !keepWhole {
      // Tall enough to fill: scale to the screen's height (or width, whichever covers), centred.
      let scale = max(size.width / pw, size.height / ph)
      let rect = CGRect(x: (size.width - pw * scale) / 2, y: (size.height - ph * scale) / 2,
                        width: pw * scale, height: ph * scale)
      canvas.draw(painting, in: rect)
    } else {
      guard let top = edgeTone(painting, top: true, space: space),
            let bottom = edgeTone(painting, top: false, space: space),
            let wall = gradient(top: top, bottom: bottom, space: space),
            let mask = featherMask()
      else { return nil }
      canvas.drawLinearGradient(wall, start: CGPoint(x: 0, y: size.height), end: .zero, options: [])
      let height = size.width * ph / pw
      let rect = CGRect(x: 0, y: size.height * paintingCentre - height / 2, width: size.width, height: height)
      canvas.saveGState()
      canvas.clip(to: rect, mask: mask)
      canvas.draw(painting, in: rect)
      canvas.restoreGState()
    }

    return canvas.makeImage().flatMap(jpeg)
  }

  static func jpeg(_ image: CGImage) -> Data? {
    let output = NSMutableData()
    guard let destination = CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil)
    else { return nil }
    CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.93] as CFDictionary)
    return CGImageDestinationFinalize(destination) ? output as Data : nil
  }

  // A dark percentile of the painting's top (or bottom) rows, so a bright detail at the edge
  // doesn't colour the whole wall.
  private static func edgeTone(_ painting: CGImage, top: Bool, space: CGColorSpace) -> CGColor? {
    let width = sampleSize, height = sampleSize
    var pixels = [UInt8](repeating: 0, count: width * height * 4)
    let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
      guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                    bytesPerRow: width * 4, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
      else { return false }
      context.draw(painting, in: CGRect(x: 0, y: 0, width: width, height: height))
      return true
    }
    guard drawn else { return nil }
    // Bitmap rows run top to bottom in memory.
    let rows = top ? Array(0..<edgeRows) : Array((height - edgeRows)..<height)
    let colours = rows.flatMap { y in (0..<width).map { x in (0..<3).map { Double(pixels[(y * width + x) * 4 + $0]) } } }
    let sorted = colours.sorted { (0.2126 * $0[0] + 0.7152 * $0[1] + 0.0722 * $0[2]) < (0.2126 * $1[0] + 0.7152 * $1[1] + 0.0722 * $1[2]) }
    let pick = sorted[Int(Double(sorted.count - 1) * darkPercentile)]
    return CGColor(colorSpace: space, components: [pick[0] / 255, pick[1] / 255, pick[2] / 255, 1])
  }

  private static func gradient(top: CGColor, bottom: CGColor, space: CGColorSpace) -> CGGradient? {
    CGGradient(colorsSpace: space, colors: [top, top, bottom, bottom] as CFArray, locations: [0, wallBlendStart, wallBlendEnd, 1])
  }

  // Opaque in the middle, easing to clear over the top and bottom `feather`.
  private static func featherMask() -> CGImage? {
    let height = 1024
    var values = [UInt8](repeating: 0, count: height)
    for y in 0..<height {
      let t = min(1, Double(min(y, height - 1 - y)) / (Double(height) * feather))
      values[y] = UInt8(255 * t * t * (3 - 2 * t))
    }
    return values.withUnsafeMutableBytes { buffer in
      CGContext(data: buffer.baseAddress, width: 1, height: height, bitsPerComponent: 8, bytesPerRow: 1,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)?.makeImage()
    }
  }
}

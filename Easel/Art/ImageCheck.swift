import Foundation
import ImageIO
import UniformTypeIdentifiers

// Decodes downloaded bytes before Easel trusts them: a real JPEG or PNG, its pixel size, and
// how bright it is overall.
struct ImageCheck: Equatable, Sendable {
  let width: Int
  let height: Int
  // Mean luminance from 0 (black) to 1 (white).
  let luminance: Double
  let fileExtension: String

  var aspect: Double { Double(width) / Double(height) }

  static func inspect(_ data: Data) -> ImageCheck? {
    guard let source = CGImageSourceCreateWithData(data as CFData, nil),
          let type = CGImageSourceGetType(source).flatMap({ UTType($0 as String) }),
          let fileExtension = type.conforms(to: .jpeg) ? "jpg" : type.conforms(to: .png) ? "png" : nil,
          let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
          let width = properties[kCGImagePropertyPixelWidth] as? Int,
          let height = properties[kCGImagePropertyPixelHeight] as? Int,
          width > 0, height > 0,
          // Making a small thumbnail decodes the image, so a broken file fails here.
          let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 64,
            kCGImageSourceCreateThumbnailWithTransform: true,
          ] as CFDictionary),
          let luminance = meanLuminance(thumbnail)
    else { return nil }
    return ImageCheck(width: width, height: height, luminance: luminance, fileExtension: fileExtension)
  }

  // Rec. 709 luma of every pixel, averaged.
  static func meanLuminance(_ image: CGImage) -> Double? {
    let width = image.width, height = image.height
    var pixels = [UInt8](repeating: 0, count: width * height * 4)
    let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
      guard let context = CGContext(
        data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
      else { return false }
      context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
      return true
    }
    guard drawn else { return nil }
    var total = 0.0
    for i in stride(from: 0, to: pixels.count, by: 4) {
      total += 0.2126 * Double(pixels[i]) + 0.7152 * Double(pixels[i + 1]) + 0.0722 * Double(pixels[i + 2])
    }
    return total / Double(width * height) / 255
  }
}

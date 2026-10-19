import CoreGraphics
import Foundation
import ImageIO

// Reading big pictures without decoding them whole: their upright size, and a decode at a chosen
// size (ImageIO scales JPEGs while decoding, so a 12,000 px scan never sits in memory in full).
enum ImageFiles {
  // Upright pixel size (EXIF orientations 5 to 8 turn the picture a quarter).
  static func uprightSize(of source: CGImageSource) -> CGSize? {
    guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
          let width = properties[kCGImagePropertyPixelWidth] as? Int,
          let height = properties[kCGImagePropertyPixelHeight] as? Int, width > 0, height > 0
    else { return nil }
    let turned = (properties[kCGImagePropertyOrientation] as? Int).map { (5...8).contains($0) } ?? false
    return turned ? CGSize(width: height, height: width) : CGSize(width: width, height: height)
  }

  // The picture upright, `longestSide` pixels on its long side (never larger than it is).
  static func decode(_ source: CGImageSource, longestSide: Int) -> CGImage? {
    CGImageSourceCreateThumbnailAtIndex(source, 0, [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceCreateThumbnailWithTransform: true,
      kCGImageSourceThumbnailMaxPixelSize: longestSide,
      kCGImageSourceShouldCacheImmediately: true,
    ] as CFDictionary)
  }
}

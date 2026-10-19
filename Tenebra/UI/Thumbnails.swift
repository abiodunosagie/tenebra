import AppKit
import ImageIO

// Small versions of library images for the window, made off the main thread and kept in memory.
// The library holds 5K frames and 3840 px scans; decoding them full size on the main thread
// would freeze the window.
@MainActor
final class Thumbnails {
  static let shared = Thumbnails()

  private let cache = NSCache<NSString, NSImage>()

  // Wall images are about 8 MB decoded, tiles under 1 MB; the cache holds about 160 MB.
  init() {
    cache.totalCostLimit = 160 * 1024 * 1024
  }

  func cached(_ url: URL, maxPixels: Int) -> NSImage? {
    cache.object(forKey: Self.key(url, maxPixels))
  }

  func image(_ url: URL, maxPixels: Int) async -> NSImage? {
    let key = Self.key(url, maxPixels)
    if let image = cache.object(forKey: key) { return image }
    let decoded = await Task.detached(priority: .userInitiated) { Self.decode(url, maxPixels: maxPixels) }.value
    guard let decoded else { return nil }
    let image = NSImage(cgImage: decoded, size: NSSize(width: decoded.width, height: decoded.height))
    cache.setObject(image, forKey: key, cost: decoded.bytesPerRow * decoded.height)
    return image
  }

  private nonisolated static func key(_ url: URL, _ maxPixels: Int) -> NSString {
    "\(maxPixels)|\(url.path)" as NSString
  }

  private nonisolated static func decode(_ url: URL, maxPixels: Int) -> CGImage? {
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
    return CGImageSourceCreateThumbnailAtIndex(source, 0, [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceThumbnailMaxPixelSize: maxPixels,
      kCGImageSourceCreateThumbnailWithTransform: true,
    ] as CFDictionary)
  }
}

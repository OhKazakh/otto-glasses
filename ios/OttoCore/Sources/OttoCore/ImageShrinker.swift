import Foundation
import ImageIO
import UniformTypeIdentifiers

/// A JPEG ready to upload: at most 1280 px on the long side and 720 px on the
/// short side (~1,200 tokens), no metadata (EXIF, GPS), orientation applied.
public struct UploadImage: Sendable, Equatable {
  public let jpeg: Data
  public let width: Int
  public let height: Int
}

public enum ImageShrinkerError: Error, Equatable {
  case unreadable
  case encodeFailed
}

public enum ImageShrinker {
  public static let maxLong = 1280
  public static let maxShort = 720
  /// For small print (labels): about twice the tokens of a normal photo.
  public static let detailSide = 1568

  /// Accepts JPEG or HEIC bytes from the glasses or the phone camera.
  public static func prepare(_ data: Data, detail: Bool = false, quality: Double = 0.7)
    throws(ImageShrinkerError) -> UploadImage
  {
    guard
      let source = CGImageSourceCreateWithData(data as CFData, nil),
      let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
      let w = props[kCGImagePropertyPixelWidth] as? Int,
      let h = props[kCGImagePropertyPixelHeight] as? Int, w > 0, h > 0
    else { throw .unreadable }

    // Orientation can swap width and height, so size the box on the displayed shape.
    let orientation = props[kCGImagePropertyOrientation] as? UInt32 ?? 1
    let rotated = (5...8).contains(orientation)
    let (dw, dh) = rotated ? (h, w) : (w, h)
    let maxSide = detail ? min(max(dw, dh), detailSide) : targetLongSide(width: dw, height: dh)

    let options: [CFString: Any] = [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceCreateThumbnailWithTransform: true,
      kCGImageSourceThumbnailMaxPixelSize: maxSide,
      kCGImageSourceShouldCacheImmediately: true,
    ]
    guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
      throw .unreadable
    }

    let out = NSMutableData()
    guard let dest = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil) else {
      throw .encodeFailed
    }
    // Only the compression setting goes in, so no source metadata is copied.
    CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
    guard CGImageDestinationFinalize(dest) else { throw .encodeFailed }
    return UploadImage(jpeg: out as Data, width: image.width, height: image.height)
  }

  /// Longest side after fitting inside maxLong x maxShort, never upscaling.
  static func targetLongSide(width: Int, height: Int) -> Int {
    let long = max(width, height), short = min(width, height)
    let scale = min(1.0, Double(maxLong) / Double(long), Double(maxShort) / Double(short))
    return max(1, Int((Double(long) * scale).rounded()))
  }
}

import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import OttoCore

func makeImage(width: Int, height: Int, type: UTType = .jpeg, orientation: UInt32 = 1, gps: Bool = false) -> Data {
  let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
  ctx.setFillColor(CGColor(red: 0.2, green: 0.5, blue: 0.8, alpha: 1))
  ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
  let image = ctx.makeImage()!
  let out = NSMutableData()
  let dest = CGImageDestinationCreateWithData(out, type.identifier as CFString, 1, nil)!
  var props: [CFString: Any] = [kCGImagePropertyOrientation: orientation]
  if gps {
    props[kCGImagePropertyGPSDictionary] = [kCGImagePropertyGPSLatitude: 37.5, kCGImagePropertyGPSLatitudeRef: "N"]
    props[kCGImagePropertyExifDictionary] = [kCGImagePropertyExifUserComment: "secret"]
  }
  CGImageDestinationAddImage(dest, image, props as CFDictionary)
  CGImageDestinationFinalize(dest)
  return out as Data
}

func properties(_ data: Data) -> [CFString: Any] {
  let src = CGImageSourceCreateWithData(data as CFData, nil)!
  return CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as! [CFString: Any]
}

@Suite struct ImageShrinkerTests {
  @Test func fullSensorPhotoFitsIn720p() throws {
    let out = try ImageShrinker.prepare(makeImage(width: 4032, height: 3024))
    #expect(out.width == 960 && out.height == 720)
    #expect(out.jpeg.starts(with: [0xFF, 0xD8, 0xFF]))
  }

  @Test func wideImageIsCappedOnTheLongSide() throws {
    let out = try ImageShrinker.prepare(makeImage(width: 2560, height: 1080))
    #expect(out.width == 1280 && out.height == 540)
  }

  @Test func smallImageIsNotUpscaled() throws {
    let out = try ImageShrinker.prepare(makeImage(width: 640, height: 480))
    #expect(out.width == 640 && out.height == 480)
  }

  @Test func orientationIsApplied() throws {
    // Stored landscape, displayed portrait (orientation 6 = rotate 90° CW).
    let out = try ImageShrinker.prepare(makeImage(width: 4032, height: 3024, orientation: 6))
    #expect(out.width == 720 && out.height == 960)
    #expect((properties(out.jpeg)[kCGImagePropertyOrientation] as? Int ?? 1) == 1)
  }

  @Test func metadataIsStripped() throws {
    let input = makeImage(width: 1000, height: 800, gps: true)
    #expect(properties(input)[kCGImagePropertyGPSDictionary] != nil)
    let out = try ImageShrinker.prepare(input)
    let p = properties(out.jpeg)
    #expect(p[kCGImagePropertyGPSDictionary] == nil)
    let exif = p[kCGImagePropertyExifDictionary] as? [CFString: Any]
    #expect(exif?[kCGImagePropertyExifUserComment] == nil)
  }

  @Test func heicIsConvertedToJpeg() throws {
    let out = try ImageShrinker.prepare(makeImage(width: 1920, height: 1440, type: .heic))
    #expect(out.jpeg.starts(with: [0xFF, 0xD8, 0xFF]))
    #expect(out.width == 960 && out.height == 720)
  }

  @Test func garbageIsRejected() {
    #expect(throws: ImageShrinkerError.unreadable) { try ImageShrinker.prepare(Data("not an image".utf8)) }
  }

  @Test func resultIsSmallEnoughToSend() throws {
    let out = try ImageShrinker.prepare(makeImage(width: 4032, height: 3024))
    #expect(out.jpeg.count < 2_000_000)
  }
}

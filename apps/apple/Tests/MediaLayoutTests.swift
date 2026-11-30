import XCTest
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import VeilUI
import VeilCore

final class MediaLayoutTests: XCTestCase {
    /// A camera photo's raw pixel size must be clamped to the chat card.
    func testPortraitCameraPhotoIsClamped() {
        let fitted = MediaCardLayout.fit(
            CGSize(width: 4032, height: 3024),
            maxWidth: 316,
            maxHeight: 330
        )
        XCTAssertLessThanOrEqual(fitted.width, 316.01)
        XCTAssertLessThanOrEqual(fitted.height, 330.01)
        XCTAssertEqual(fitted.width / fitted.height, 4032.0 / 3024.0, accuracy: 0.02)
    }

    func testTallScreenshotIsClampedByHeight() {
        let fitted = MediaCardLayout.fit(
            CGSize(width: 1170, height: 2532),
            maxWidth: 316,
            maxHeight: 330
        )
        XCTAssertLessThanOrEqual(fitted.height, 330.01)
        XCTAssertLessThanOrEqual(fitted.width, 316.01)
        XCTAssertGreaterThanOrEqual(fitted.width, 60)
    }

    /// The same ImageIO path iOS uses must shrink a large noisy photo to
    /// 1600 px / JPEG and must leave an already-small image untouched.
    func testPhotoPrepShrinksLargeImage() throws {
        let source = try writeNoiseJPEG(width: 3000, height: 2000, to: "large-\(UUID().uuidString).jpg")
        let originalBytes = try FileManager.default.attributesOfItem(atPath: source.path)[.size] as? NSNumber
        let compressed = try XCTUnwrap(PhotoPrep.compressedImage(at: source), "no compressed image produced")
        let newBytes = try XCTUnwrap(FileManager.default.attributesOfItem(atPath: compressed.path)[.size] as? NSNumber)

        let properties = try XCTUnwrap(
            CGImageSourceCopyPropertiesAtIndex(CGImageSourceCreateWithURL(compressed as CFURL, nil)!, 0, nil)
                as? [CFString: Any]
        )
        let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue ?? 0
        let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue ?? 0
        XCTAssertLessThanOrEqual(max(width, height), 1600, "photo was not downscaled")
        XCTAssertLessThan(newBytes.intValue, originalBytes?.intValue ?? Int.max, "compressed file is not smaller")
    }

    func testPhotoPrepLeavesSmallImageAlone() throws {
        let source = try writeJPEG(width: 320, height: 240, to: "small-\(UUID().uuidString).jpg")
        XCTAssertNil(PhotoPrep.compressedImage(at: source), "small image should be uploaded untouched")
    }

    private func writeNoiseJPEG(width: Int, height: Int, to name: String) throws -> URL {
        let source = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        let pixels = source.data!.bindMemory(to: UInt8.self, capacity: width * height * 4)
        for index in 0..<(width * height * 4) {
            pixels[index] = UInt8.random(in: 0...255)
        }
        return try write(source.makeImage()!, to: name, quality: 0.95)
    }

    private func writeJPEG(width: Int, height: Int, to name: String) throws -> URL {
        let source = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        source.setFillColor(CGColor(red: 0.4, green: 0.3, blue: 0.9, alpha: 1))
        source.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return try write(source.makeImage()!, to: name, quality: 0.9)
    }

    private func write(_ image: CGImage, to name: String, quality: Double) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        let destination = try XCTUnwrap(
            CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil)
        )
        CGImageDestinationAddImage(
            destination,
            image,
            [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary
        )
        XCTAssertTrue(CGImageDestinationFinalize(destination), "could not write test JPEG")
        return url
    }
}

import XCTest
import SwiftUI
import VeilUI

/// Renders the real `VeilLogo` view (which resolves the `VeilMark` asset from
/// the app bundle) and fails if the produced bitmap is blank. This is the only
/// automated proof that the logo actually draws, not just that the asset ships.
final class LogoRenderTests: XCTestCase {
    @MainActor
    func testVeilLogoRendersNonBlank() throws {
        let assetBundle = Bundle(for: LogoRenderTests.self)
        let catalog = assetBundle.path(forResource: "Assets", ofType: "car")
        print("test bundle: \(assetBundle.bundlePath) catalog=\(catalog ?? "missing")")
        XCTAssertNotNil(catalog, "Assets.car missing from the test bundle")
        let renderer = ImageRenderer(content: VeilLogo(size: 96, bundle: assetBundle))
        renderer.scale = 2
        guard let image = renderer.cgImage else {
            XCTFail("ImageRenderer produced no image")
            return
        }
        XCTAssertGreaterThanOrEqual(image.width, 180, "logo rendered too small")
        XCTAssertGreaterThanOrEqual(image.height, 180, "logo rendered too small")

        let width = image.width
        let height = image.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let space = CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: &pixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            XCTFail("could not create bitmap context")
            return
        }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))

        // The mark is violet (blue clearly above red) on a dark tile. Count those
        // pixels; a blank/missing asset yields close to zero.
        var violet = 0
        var opaque = 0
        for index in stride(from: 0, to: pixels.count, by: 4) {
            let r = Int(pixels[index])
            let g = Int(pixels[index + 1])
            let b = Int(pixels[index + 2])
            let a = Int(pixels[index + 3])
            if a > 0 { opaque += 1 }
            if a > 32 && b > 80 && b > r + 20 && g > 30 { violet += 1 }
        }
        print("logo bitmap \(width)x\(height) opaque=\(opaque) violet=\(violet)")
        XCTAssertGreaterThan(opaque, 1000, "logo bitmap is fully transparent")
        XCTAssertGreaterThan(violet, 500, "VeilMark did not render (blank logo)")
    }
}

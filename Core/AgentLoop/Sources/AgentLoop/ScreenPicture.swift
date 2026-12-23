// Added for YQcontrol (2026).

import Foundation
import GameBrains
#if canImport(ImageIO)
import CoreGraphics
import ImageIO
#endif

/// Turns the JPEG of a look into pixels.
public enum ScreenPicture {
    public static let decode: @Sendable (Data) -> BoardImage? = { jpeg in
        #if canImport(ImageIO)
        guard let source = CGImageSourceCreateWithData(jpeg as CFData, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        let width = image.width, height = image.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = pixels.withUnsafeMutableBytes { bytes -> Bool in
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                          space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return nil }
        var rgb = [UInt8](repeating: 0, count: width * height * 3)
        for index in 0..<(width * height) {
            rgb[index * 3] = pixels[index * 4]
            rgb[index * 3 + 1] = pixels[index * 4 + 1]
            rgb[index * 3 + 2] = pixels[index * 4 + 2]
        }
        return BoardImage(width: width, height: height, rgb: rgb)
        #else
        return nil
        #endif
    }
}

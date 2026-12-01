//
//  Watermark.swift
//  DualCamRecorder
//
//  Text burned into the live view pictures sent to crew phones: repeated diagonally over the whole picture,
//  half transparent, so a screenshot or a recording of the phone always carries it (and cropping cannot remove it).
//  And the DualCamRecorder logo burned into every picture while there is no licence (see `logo`).
//

import Foundation
import CoreGraphics
import CoreText
import ImageIO
import UniformTypeIdentifiers
import SwiftUI

enum Watermark {
    static let defaultText = "CONFIDENTIAL"

    /// The JPEG with `text` tiled over it (nil when it cannot be decoded / encoded).
    static func apply(to jpeg: Data, text: String, quality: Double) -> Data? {
        guard let source = CGImageSourceCreateWithData(jpeg as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                                  bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        let width = CGFloat(image.width), height = CGFloat(image.height)
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))

        let label = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? defaultText : text
        let fontSize = max(12, height / 13)
        let font = CTFontCreateWithName("Helvetica-Bold" as CFString, fontSize, nil)
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 1, alpha: 0.3),
        ]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: label, attributes: attributes))
        let bounds = CTLineGetBoundsWithOptions(line, [])

        // Diagonal rows, every other row shifted by half a step, covering the rotated picture completely.
        ctx.saveGState()
        ctx.setShadow(offset: .zero, blur: fontSize / 8, color: CGColor(gray: 0, alpha: 0.35))
        ctx.translateBy(x: width / 2, y: height / 2)
        ctx.rotate(by: .pi / 8)
        let stepX = bounds.width + fontSize * 2.5
        let stepY = fontSize * 3.2
        let reach = hypot(width, height) / 2 + stepX
        var row = 0
        var y = -reach
        while y < reach {
            var x = -reach + (row % 2 == 0 ? 0 : stepX / 2)
            while x < reach {
                ctx.textPosition = CGPoint(x: x, y: y)
                CTLineDraw(line, ctx)
                x += stepX
            }
            y += stepY
            row += 1
        }
        ctx.restoreGState()

        guard let marked = ctx.makeImage() else { return nil }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(destination, marked,
                                   [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }

    // MARK: - Logo without a licence

    /// Without a valid licence the app records with this logo in the middle of every picture (PictureAdjuster):
    /// the BENJONI double B (as on a camera without signal), the app name and the website, half transparent. A frame-sized picture with alpha
    /// (premultiplied BGRA), nil if it cannot be drawn.
    static func logo(width: Int, height: Int) -> CGImage? {
        guard width > 0, height > 0, let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: space, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
                                    | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        let w = CGFloat(width), h = CGFloat(height)
        let unit = min(w / 16 * 9, h)   // the same look on 16:9 and on narrower / portrait frames
        ctx.setAlpha(0.55)
        ctx.beginTransparencyLayer(auxiliaryInfo: nil)
        ctx.setShadow(offset: CGSize(width: 0, height: -unit / 200), blur: unit / 60, color: CGColor(gray: 0, alpha: 0.6))

        // BENJONI logo above the middle (the shape is drawn top-down, the context counts from the bottom)
        let logoHeight = unit * 0.30
        let logoRect = CGRect(x: 0, y: 0, width: w, height: logoHeight)
        ctx.saveGState()
        ctx.translateBy(x: 0, y: h / 2 + unit * 0.04 + logoHeight)
        ctx.scaleBy(x: 1, y: -1)
        ctx.addPath(BenjoniLogo().path(in: logoRect).cgPath)
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fillPath()
        ctx.restoreGState()

        // Name and website below it
        func draw(_ text: String, font name: String, size: CGFloat, color: CGColor, baseline: CGFloat) {
            let font = CTFontCreateWithName(name as CFString, size, nil)
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): color,
            ]))
            let bounds = CTLineGetBoundsWithOptions(line, [])
            ctx.textPosition = CGPoint(x: (w - bounds.width) / 2 - bounds.minX, y: baseline)
            CTLineDraw(line, ctx)
        }
        let nameSize = unit * 0.085
        draw("Benjoni Video Assist", font: "HelveticaNeue-Bold", size: nameSize, color: CGColor(gray: 1, alpha: 1),
             baseline: h / 2 - nameSize * 1.05)
        #if APPSTORE
        let unlicensed = "Unlicensed"   // no website in the App Store version (it would point to the other shop)
        #else
        let unlicensed = "Unlicensed · videoassist.benjoni.com"
        #endif
        draw(unlicensed, font: "HelveticaNeue-Medium", size: nameSize * 0.42,
             color: CGColor(gray: 1, alpha: 1), baseline: h / 2 - nameSize * 1.85)
        ctx.endTransparencyLayer()
        return ctx.makeImage()
    }
}

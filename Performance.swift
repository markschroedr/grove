import CoreGraphics
import CoreText
import Foundation

// Completed Metal work only. Capture and encoding are outside the timed interval.
// Reuse a small transparent strip so the digits update without frame-by-frame flicker.
final class Performance {
    private let chip: String
    private var total = 0.0, samples = 0
    private var strip: CGImage?
    private static let format =
        CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue

    init(_ device: String) {
        chip = device.replacingOccurrences(of: "Apple ", with: "")
    }

    func measure(_ ms: Double, bodies: Int, refresh: Int) -> CGImage? {
        guard ms.isFinite, ms > 0 else { return nil }
        total += ms
        samples += 1
        if strip != nil && samples < refresh { return nil }
        let text =
            chip + String(format: "   ·   GPU %5.1f ms   ·   %3d bodies", total / Double(samples), bodies)
        samples = 0
        total = 0
        let font = CTFontCreateWithName("Menlo" as CFString, 16, nil)
        let style: [NSAttributedString.Key: Any] = [
            .init(kCTFontAttributeName as String): font,
            .init(kCTForegroundColorAttributeName as String): CGColor(gray: 1, alpha: 0.83),
        ]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: style))
        let width = Int(ceil(CTLineGetTypographicBounds(line, nil, nil, nil))) + 24
        let canvas = CGContext(
            data: nil, width: width, height: 34, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: Self.format)!
        canvas.setFillColor(CGColor(gray: 0.035, alpha: 0.46))
        canvas.addPath(
            CGPath(
                roundedRect: CGRect(x: 0, y: 0, width: width, height: 34), cornerWidth: 7, cornerHeight: 7,
                transform: nil))
        canvas.fillPath()
        canvas.textPosition = CGPoint(x: 12, y: 11)
        CTLineDraw(line, canvas)
        strip = canvas.makeImage()
        return strip
    }

    func stamp(_ bytes: inout [UInt8], width: Int, height: Int) {
        guard let strip else { return }
        let scale = min(CGFloat(width) / 1920, CGFloat(height) / 1080)
        let h = min(height, max(1, Int(ceil(scale * 34))))
        let w = min(width, max(1, Int(ceil(scale * CGFloat(strip.width)))))
        let inset = Int(30 * scale)
        let start = ((height - inset - h) * width + inset) * 4
        bytes.withUnsafeMutableBytes { raw in
            let canvas = CGContext(
                data: raw.baseAddress!.advanced(by: start), width: w, height: h,
                bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: Self.format)!
            canvas.draw(strip, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
    }
}

import AppKit
import CoreGraphics
import CoreImage
import simd


/// Images drawn in code, so the turntable needs no asset files.
enum TurntableTextures {
    private static func context(width: Int, height: Int) -> CGContext {
        CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
    }

    /// The grooved surface of a record: fine concentric rings, smooth gaps between tracks, smooth run-out near the label.
    /// - Parameter trackStarts: where each track after the first begins, as 0...1 between lead-in and lead-out.
    static func vinyl(
        size: Int = 2048,
        base: CGFloat,
        leadInFraction: CGFloat,
        leadOutFraction: CGFloat,
        trackStarts: [CGFloat]
    ) -> CGImage {
        let ctx = context(width: size, height: size)
        let centre = CGPoint(x: size / 2, y: size / 2)
        let outer = CGFloat(size) / 2

        ctx.setFillColor(gray: base, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: size, height: size))

        var generator = SeededGenerator(seed: 33)
        let first = leadOutFraction * outer
        let last = leadInFraction * outer
        var radius = first
        var drift: CGFloat = 0.008
        ctx.setLineWidth(1.5)
        while radius < last {
            // A slow drift gives the bands of louder and quieter grooves that read from a distance.
            drift = min(0.018, max(0.0, drift + CGFloat.random(in: -0.003...0.003, using: &generator)))
            let tone = base + drift + CGFloat.random(in: 0.0...0.012, using: &generator)
            ctx.setStrokeColor(gray: tone, alpha: 1)
            ctx.strokeEllipse(in: CGRect(
                x: centre.x - radius, y: centre.y - radius, width: radius * 2, height: radius * 2
            ))
            radius += CGFloat.random(in: 1.0...2.2, using: &generator)
        }

        // Track gaps: narrow smooth bands.
        ctx.setLineWidth(max(4, CGFloat(size) / 220))
        ctx.setStrokeColor(gray: base * 0.5, alpha: 1)
        for start in trackStarts {
            let r = last - start * (last - first)
            ctx.strokeEllipse(in: CGRect(x: centre.x - r, y: centre.y - r, width: r * 2, height: r * 2))
        }
        return ctx.makeImage()!
    }

    /// The record's roughness: fine grooves are a little rough; the smooth bands between tracks and the run-out are
    /// glossier.
    static func vinylRoughness(
        size: Int = 1024,
        grooves: CGFloat,
        smooth: CGFloat,
        leadInFraction: CGFloat,
        leadOutFraction: CGFloat,
        trackStarts: [CGFloat]
    ) -> CGImage {
        let ctx = context(width: size, height: size)
        let centre = CGPoint(x: size / 2, y: size / 2)
        let outer = CGFloat(size) / 2
        let first = leadOutFraction * outer
        let last = leadInFraction * outer

        ctx.setFillColor(gray: smooth, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: size, height: size))

        ctx.setFillColor(gray: grooves, alpha: 1)
        ctx.addEllipse(in: CGRect(x: centre.x - last, y: centre.y - last, width: last * 2, height: last * 2))
        ctx.addEllipse(in: CGRect(x: centre.x - first, y: centre.y - first, width: first * 2, height: first * 2))
        ctx.fillPath(using: .evenOdd)

        ctx.setLineWidth(max(2, CGFloat(size) / 440))
        ctx.setStrokeColor(gray: smooth, alpha: 1)
        for start in trackStarts {
            let r = last - start * (last - first)
            ctx.strokeEllipse(in: CGRect(x: centre.x - r, y: centre.y - r, width: r * 2, height: r * 2))
        }
        return ctx.makeImage()!
    }

    /// The label shown before any music is loaded.
    static func placeholderLabel(size: Int = 1024) -> CGImage {
        let ctx = context(width: size, height: size)
        let s = CGFloat(size)
        ctx.setFillColor(CGColor(srgbRed: 0.93, green: 0.91, blue: 0.86, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: s, height: s))

        ctx.setStrokeColor(gray: 0.1, alpha: 1)
        ctx.setLineWidth(s * 0.006)
        ctx.strokeEllipse(in: CGRect(x: s * 0.06, y: s * 0.06, width: s * 0.88, height: s * 0.88))

        let graphics = NSGraphicsContext(cgContext: ctx, flipped: false)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = graphics
        draw("record-player", at: CGPoint(x: s / 2, y: s * 0.70), size: s * 0.075, weight: .semibold)
        draw("33⅓", at: CGPoint(x: s / 2, y: s * 0.24), size: s * 0.05, weight: .regular)
        NSGraphicsContext.restoreGraphicsState()
        return ctx.makeImage()!
    }

    /// A cover as a round label's image, `size` pixels on a side. The whole cover fits inside the circle, so
    /// nothing printed near its corners is cut; a blurred, darker copy of it fills the rest of the label.
    static func coverLabel(_ cover: CGImage, size: Int) -> CGImage {
        let ctx = context(width: size, height: size)
        let s = CGFloat(size)
        ctx.interpolationQuality = .high
        ctx.draw(backdrop(of: cover, size: size), in: CGRect(x: 0, y: 0, width: s, height: s))
        // The largest rectangle of the cover's shape whose corners touch the circle.
        let aspect = CGFloat(cover.width) / CGFloat(cover.height)
        let height = s / (aspect * aspect + 1).squareRoot()
        let width = height * aspect
        ctx.draw(cover, in: CGRect(x: (s - width) / 2, y: (s - height) / 2, width: width, height: height))
        return ctx.makeImage()!
    }

    /// The cover stretched over the whole square, blurred to soft colour and darkened, for the label's edge.
    private static func backdrop(of cover: CGImage, size: Int) -> CGImage {
        let small = 64
        let ctx = context(width: small, height: small)
        ctx.interpolationQuality = .medium
        ctx.draw(cover, in: CGRect(x: 0, y: 0, width: small, height: small))
        let image = CIImage(cgImage: ctx.makeImage()!)
        let blurred = image.clampedToExtent()
            .applyingGaussianBlur(sigma: Double(small) * 0.12)
            .applyingFilter("CIColorControls", parameters: [kCIInputBrightnessKey: -0.12, kCIInputSaturationKey: 1.1])
            .cropped(to: image.extent)
        return CIContext().createCGImage(blurred, from: image.extent) ?? ctx.makeImage()!
    }

    private static func draw(_ text: String, at centre: CGPoint, size: CGFloat, weight: NSFont.Weight) {
        let string = NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: size, weight: weight),
            .foregroundColor: NSColor(white: 0.1, alpha: 1),
            .kern: size * 0.04,
        ])
        let bounds = string.size()
        string.draw(at: CGPoint(x: centre.x - bounds.width / 2, y: centre.y - bounds.height / 2))
    }
}

/// Deterministic random numbers, so the grooves look the same on every launch.
private struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed &* 0x9E37_79B9_7F4A_7C15 | 1 }
    mutating func next() -> UInt64 {
        state ^= state << 13
        state ^= state >> 7
        state ^= state << 17
        return state
    }
}

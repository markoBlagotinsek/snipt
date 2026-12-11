import AppKit

/// Lucide "crop" (ISC license, https://lucide.dev/icons/crop), drawn natively:
///   <path d="M6 2v14a2 2 0 0 0 2 2h14"/> <path d="M18 22V8a2 2 0 0 0-2-2H2"/>
/// on a 24×24 grid, stroke-width 2, round caps and joins.
enum AppIcon {

    /// Strokes the glyph into `rect` (treated as the 24×24 viewBox). Uses the current stroke color.
    static func drawGlyph(in rect: NSRect, strokeWidth: CGFloat = 2) {
        let s = rect.width / 24
        let path = NSBezierPath()
        // Built in SVG coordinates (y down), then mapped into `rect` (y up).
        path.move(to: NSPoint(x: 6, y: 2))
        path.line(to: NSPoint(x: 6, y: 16))
        path.appendArc(withCenter: NSPoint(x: 8, y: 16), radius: 2, startAngle: 180, endAngle: 90, clockwise: true)
        path.line(to: NSPoint(x: 22, y: 18))
        path.move(to: NSPoint(x: 18, y: 22))
        path.line(to: NSPoint(x: 18, y: 8))
        path.appendArc(withCenter: NSPoint(x: 16, y: 8), radius: 2, startAngle: 0, endAngle: -90, clockwise: true)
        path.line(to: NSPoint(x: 2, y: 6))

        let t = NSAffineTransform()
        t.translateX(by: rect.minX, yBy: rect.maxY)
        t.scaleX(by: s, yBy: -s)
        path.transform(using: t as AffineTransform)
        path.lineWidth = strokeWidth * s
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        path.stroke()
    }

    /// Template image for the menu bar (adapts to light/dark automatically).
    static func menuBarImage() -> NSImage {
        let img = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { r in
            NSColor.black.setStroke()
            drawGlyph(in: r)
            return true
        }
        img.isTemplate = true
        return img
    }

    /// Full-colour app icon at `px`×`px` pixels (used to build AppIcon.icns).
    static func renderAppIcon(px: Int) -> Data? {
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        let size = CGFloat(px)

        // macOS Big Sur+ icon grid: 824/1024 body, ~185/1024 corner radius.
        let inset = size * 100 / 1024
        let body = NSRect(x: inset, y: inset, width: size - inset * 2, height: size - inset * 2)
        let shape = NSBezierPath(roundedRect: body, xRadius: size * 185 / 1024, yRadius: size * 185 / 1024)

        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.3)
        shadow.shadowBlurRadius = size * 0.02
        shadow.shadowOffset = NSSize(width: 0, height: -size * 0.01)
        shadow.set()
        NSColor.black.setFill()
        shape.fill()
        NSGraphicsContext.restoreGraphicsState()

        NSColor.black.setFill()
        shape.fill()

        NSColor.white.setStroke()
        let glyph = size * 0.56
        drawGlyph(in: NSRect(x: (size - glyph) / 2, y: (size - glyph) / 2, width: glyph, height: glyph))

        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:])
    }
}

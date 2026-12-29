import AppKit

let base = URL(fileURLWithPath: ".build/AppIcon.iconset")
for side in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let px = side * scale
        let img = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        let g = NSGraphicsContext(bitmapImageRep: img)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = g
        let ctx = g.cgContext
        ctx.scaleBy(x: CGFloat(px) / 1024, y: CGFloat(px) / 1024)
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 24, color: CGColor(gray: 0, alpha: 0.23))
        let box = NSBezierPath(
            roundedRect: NSRect(x: 92, y: 92, width: 840, height: 840), xRadius: 190, yRadius: 190)
        NSColor.systemTeal.setFill()
        box.fill()
        ctx.restoreGState()
        NSGradient(
            starting: NSColor(srgbRed: 0.0, green: 0.38, blue: 0.36, alpha: 1),
            ending: NSColor(srgbRed: 0.24, green: 0.83, blue: 0.69, alpha: 1))!.draw(in: box, angle: 65)
        ctx.saveGState()
        ctx.translateBy(x: 445, y: 530)
        ctx.rotate(by: 0.23)
        NSColor(srgbRed: 0.71, green: 0.97, blue: 0.89, alpha: 1).setFill()
        NSBezierPath(roundedRect: NSRect(x: -193, y: -235, width: 386, height: 470), xRadius: 75, yRadius: 75)
            .fill()
        ctx.restoreGState()
        ctx.saveGState()
        ctx.setShadow(
            offset: CGSize(width: 0, height: -9), blur: 32,
            color: CGColor(red: 0, green: 0.25, blue: 0.22, alpha: 0.28))
        let card = NSBezierPath()
        card.move(to: NSPoint(x: 442, y: 240))
        card.line(to: NSPoint(x: 621, y: 240))
        card.line(to: NSPoint(x: 769, y: 388))
        for (a, b) in [
            (NSPoint(x: 769, y: 702), NSPoint(x: 370, y: 702)),
            (NSPoint(x: 370, y: 702), NSPoint(x: 370, y: 240)),
            (NSPoint(x: 370, y: 240), NSPoint(x: 621, y: 240)),
        ] {
            card.appendArc(from: a, to: b, radius: 72)
        }
        card.close()
        NSColor.white.setFill()
        card.fill()
        ctx.restoreGState()
        let fold = NSBezierPath()
        fold.move(to: NSPoint(x: 621, y: 240))
        fold.appendArc(from: NSPoint(x: 621, y: 388), to: NSPoint(x: 769, y: 388), radius: 58)
        fold.line(to: NSPoint(x: 769, y: 388))
        fold.close()
        NSColor(srgbRed: 0.4, green: 0.86, blue: 0.76, alpha: 1).setFill()
        fold.fill()
        NSColor(srgbRed: 0.03, green: 0.51, blue: 0.42, alpha: 1).setFill()
        for (y, w) in [(558, 225), (464, 147)] {
            NSBezierPath(roundedRect: NSRect(x: 458, y: y, width: w, height: 45), xRadius: 22, yRadius: 22)
                .fill()
        }
        NSGraphicsContext.restoreGraphicsState()
        let suffix = scale == 1 ? "" : "@2x"
        try img.representation(using: .png, properties: [:])!.write(
            to: base.appendingPathComponent("icon_\(side)x\(side)\(suffix).png"))
    }
}

import AppKit

let output = URL(fileURLWithPath: CommandLine.arguments[1])
for dimension in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = dimension * scale
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
                                      bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                      colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        let factor = CGFloat(pixels) / 1024
        NSGraphicsContext.current!.cgContext.scaleBy(x: factor, y: factor)
        let plate = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824),
                                 xRadius: 186, yRadius: 186)
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.25)
        shadow.shadowOffset = NSSize(width: 0, height: -14)
        shadow.shadowBlurRadius = 26
        NSGraphicsContext.saveGraphicsState()
        shadow.set()
        NSColor.white.setFill()
        plate.fill()
        NSGraphicsContext.restoreGraphicsState()
        let top = NSColor(srgbRed: 0.48, green: 0.47, blue: 1, alpha: 1)
        let bottom = NSColor(srgbRed: 0.23, green: 0.17, blue: 0.73, alpha: 1)
        NSGradient(starting: bottom, ending: top)!.draw(in: plate, angle: 75)
        let font = NSFont(name: "Georgia-Bold", size: 410) ?? NSFont.boldSystemFont(ofSize: 410)
        let text = NSAttributedString(string: "Aa", attributes: [.font: font, .foregroundColor: NSColor.white])
        text.draw(at: NSPoint(x: (1024 - text.size().width)/2, y: (1024 - text.size().height)/2 + 30))
        let check = NSBezierPath()
        check.move(to: NSPoint(x: 625, y: 295))
        check.line(to: NSPoint(x: 670, y: 249))
        check.line(to: NSPoint(x: 789, y: 364))
        check.lineCapStyle = .round
        check.lineJoinStyle = .round
        check.lineWidth = 45
        NSColor(srgbRed: 0.46, green: 1, blue: 0.86, alpha: 1).setStroke()
        check.stroke()
        let suffix = scale == 1 ? "" : "@2x"
        let file = output.appendingPathComponent("icon_\(dimension)x\(dimension)\(suffix).png")
        try bitmap.representation(using: .png, properties: [:])!.write(to: file)
    }
}

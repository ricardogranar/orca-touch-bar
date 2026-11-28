// Draws the listing images in media/: a MacBook Pro seen from the front, with a Touch Bar screenshot in place.
//   swiftc -O -o build/cover dev/cover.swift
//   build/cover docs/screenshots/agent.png media/cover.jpg "Touch Bar for Orca" "One tap for…" compat
//   build/cover docs/screenshots/needs-you.png media/screenshots/needs-you.jpg "Headline" "Second line"
// `compat` adds the compatible Macs to the screen. The output is JPEG when its name ends in .jpg, else PNG.
import AppKit
let args = CommandLine.arguments
let barPath = args[1], outPath = args[2], headline = args[3], sub = args[4], compat = args.count > 5 && args[5] == "compat"
let W: CGFloat = 1600, H: CGFloat = 1000

func rgb(_ hex: Int, _ a: CGFloat = 1) -> NSColor { NSColor(srgbRed: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: a) }
/// A rect given from the top-left corner, as one thinks about a picture.
func R(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> NSRect { NSRect(x: x, y: H - y - h, width: w, height: h) }
func rr(_ r: NSRect, _ radius: CGFloat) -> NSBezierPath { NSBezierPath(roundedRect: r, xRadius: radius, yRadius: radius) }
func fill(_ r: NSRect, _ radius: CGFloat, _ c: NSColor) { c.setFill(); rr(r, radius).fill() }
func grad(_ r: NSRect, _ radius: CGFloat, _ top: NSColor, _ bottom: NSColor) { NSGradient(colors: [top, bottom])!.draw(in: rr(r, radius), angle: -90) }
func stroke(_ r: NSRect, _ radius: CGFloat, _ c: NSColor, _ w: CGFloat = 1) { c.setStroke(); let p = rr(r.insetBy(dx: w / 2, dy: w / 2), radius); p.lineWidth = w; p.stroke() }
func font(_ size: CGFloat, _ weight: NSFont.Weight) -> NSFont { NSFont.systemFont(ofSize: size, weight: weight) }
func attrs(_ size: CGFloat, _ weight: NSFont.Weight, _ color: NSColor, kern: CGFloat = 0) -> [NSAttributedString.Key: Any] { [.font: font(size, weight), .foregroundColor: color, .kern: kern] }
/// Text centred on (cx, cy), cy measured from the top.
func center(_ s: String, _ cx: CGFloat, _ cy: CGFloat, _ a: [NSAttributedString.Key: Any]) {
    let size = (s as NSString).size(withAttributes: a)
    (s as NSString).draw(at: NSPoint(x: cx - size.width / 2, y: H - cy - size.height / 2), withAttributes: a)
}
func left(_ s: String, _ x: CGFloat, _ cy: CGFloat, _ a: [NSAttributedString.Key: Any]) {
    let size = (s as NSString).size(withAttributes: a)
    (s as NSString).draw(at: NSPoint(x: x, y: H - cy - size.height / 2), withAttributes: a)
}
func right(_ s: String, _ x: CGFloat, _ cy: CGFloat, _ a: [NSAttributedString.Key: Any]) {
    let size = (s as NSString).size(withAttributes: a)
    (s as NSString).draw(at: NSPoint(x: x - size.width, y: H - cy - size.height / 2), withAttributes: a)
}

let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(W), pixelsHigh: Int(H), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
NSGraphicsContext.current?.imageInterpolation = .high

// The room.
NSGradient(colors: [rgb(0x16181D), rgb(0x050506)])!.draw(in: NSRect(x: 0, y: 0, width: W, height: H), angle: -90)

// Display: aluminium lid edge, black bezel, the screen, and the chin with the model name.
let lid = R(96, -40, 1408, 418)
grad(lid, 30, rgb(0x8A8C91), rgb(0x5C5E63))
fill(lid.insetBy(dx: 4, dy: 4), 27, rgb(0x050506))
let screen = R(118, 0, 1364, 330)
NSGradient(colors: [rgb(0x1B2440), rgb(0x16132E), rgb(0x0B0C14)], atLocations: [0, 0.55, 1], colorSpace: .sRGB)!.draw(in: screen, angle: -65)
NSGradient(colors: [rgb(0x6EA8FE, 0.20), rgb(0x6EA8FE, 0)])!.draw(in: NSBezierPath(rect: screen), relativeCenterPosition: NSPoint(x: -0.55, y: 0.9))
center("MacBook Pro", W / 2, 354, attrs(15, .medium, rgb(0x8E8E93), kern: 0.6))

// What is on the screen.
if compat {
    left(headline, 176, 74, attrs(62, .bold, .white, kern: -1.4))
    left(sub, 180, 128, attrs(24, .regular, rgb(0xC7CBD6)))
    left("WORKS ON EVERY MACBOOK PRO WITH A TOUCH BAR THAT RUNS ORCA", 181, 180, attrs(15, .bold, rgb(0x8FB8FF), kern: 1.6))
    var x: CGFloat = 180
    for chip in ["13″ M2 · 2022", "13″ M1 · 2020", "13″ Intel · 2017–2020", "15″ Intel · 2017–2019", "16″ Intel · 2019"] {
        let a = attrs(20, .semibold, .white)
        let w = (chip as NSString).size(withAttributes: a).width + 36
        fill(R(x, 202, w, 42), 21, rgb(0xFFFFFF, 0.12)); stroke(R(x, 202, w, 42), 21, rgb(0xFFFFFF, 0.22))
        center(chip, x + w / 2, 223, a)
        x += w + 12
    }
    left("macOS 13.4 or later, like Orca  ·  tested on macOS 26 Tahoe and macOS 27 Golden Gate  ·  free and open source", 182, 284, attrs(18, .regular, rgb(0x9CA3B4)))
} else {
    left("TOUCH BAR FOR ORCA", 180, 70, attrs(18, .bold, rgb(0x8FB8FF), kern: 2.2))
    left(headline, 176, 138, attrs(64, .bold, .white, kern: -1.4))
    left(sub, 180, 212, attrs(28, .regular, rgb(0xC7CBD6)))
}

// Hinge.
grad(R(150, 378, 1300, 20), 6, rgb(0x2A2B2E), rgb(0x0E0E10))

// The deck: aluminium, with a lit top edge.
let deck = R(34, 396, 1532, 700)
grad(deck, 34, rgb(0x94969B), rgb(0x66686D))
NSGradient(colors: [rgb(0xFFFFFF, 0.35), rgb(0xFFFFFF, 0)])!.draw(in: rr(R(34, 396, 1532, 10), 5), angle: -90)

// The keyboard well.
let wellX: CGFloat = 84, wellW: CGFloat = 1432, wellY: CGFloat = 424
let u = wellW / 14.5, gap: CGFloat = 8, rowH: CGFloat = 96, barH: CGFloat = 60
fill(R(wellX - 7, wellY - 7, wellW + 14 - gap, barH + 5 * rowH + 14 + 4), 14, rgb(0x08080A))

func key(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> NSRect {
    let r = R(x, y, w - gap, h - gap)
    grad(r, 8, rgb(0x2A2A2D), rgb(0x18181A))
    NSGradient(colors: [rgb(0xFFFFFF, 0.10), rgb(0xFFFFFF, 0)])!.draw(in: rr(NSRect(x: r.minX, y: r.maxY - 6, width: r.width, height: 6), 6), angle: -90)
    return r
}
let legend = rgb(0xE8E8EA)
/// cy of a point `dy` below the top of a key.
func top(_ r: NSRect, _ dy: CGFloat) -> CGFloat { H - r.maxY + dy }

// Touch Bar row: Esc, the bar, Touch ID.
let esc = key(wellX, wellY, u, barH + 6)
center("esc", esc.midX, top(esc, esc.height / 2), attrs(15, .regular, legend))
let strip = R(wellX + u, wellY, wellW - 2 * u - gap, barH - 2)
NSGraphicsContext.saveGraphicsState()
let glow = NSShadow(); glow.shadowColor = rgb(0x6EA8FE, 0.55); glow.shadowBlurRadius = 34; glow.set()
fill(strip, 9, .black)
NSGraphicsContext.restoreGraphicsState()
fill(strip, 9, .black)
stroke(strip, 9, rgb(0xFFFFFF, 0.16))
if let bar = NSImage(contentsOfFile: barPath) {
    let bw = strip.width - 20, bh = bw * 60 / 2008
    bar.draw(in: NSRect(x: strip.minX + 10, y: strip.midY - bh / 2, width: bw, height: bh))
}
let touchID = R(wellX + wellW - u, wellY, u - gap, barH - 2)
grad(touchID, 8, rgb(0x1C1C1E), rgb(0x0E0E10)); stroke(touchID, 8, rgb(0xFFFFFF, 0.10))

// Key rows.
var y = wellY + barH + 6
func row(_ keys: [(String, CGFloat)]) {
    var x = wellX
    for (label, units) in keys {
        let r = key(x, y, units * u, rowH)
        let parts = label.split(separator: " ", omittingEmptySubsequences: false).map(String.init)
        if label.hasPrefix("L:") {           // a word in the bottom left corner
            left(String(label.dropFirst(2)), r.minX + 9, top(r, r.height - 17), attrs(14, .regular, legend))
        } else if label.hasPrefix("R:") {    // a word in the bottom right corner
            right(String(label.dropFirst(2)), r.maxX - 9, top(r, r.height - 17), attrs(14, .regular, legend))
        } else if parts.count == 2 {         // two legends, one above the other
            center(parts[0], r.midX, top(r, 28), attrs(19, .regular, legend))
            center(parts[1], r.midX, top(r, 60), attrs(22, .regular, legend))
        } else if !label.isEmpty {
            center(label, r.midX, top(r, r.height / 2), attrs(27, .regular, legend))
        }
        x += units * u
    }
    y += rowH
}
row([("~ `", 1), ("! 1", 1), ("@ 2", 1), ("# 3", 1), ("$ 4", 1), ("% 5", 1), ("^ 6", 1), ("& 7", 1), ("* 8", 1), ("( 9", 1), (") 0", 1), ("_ -", 1), ("+ =", 1), ("R:delete", 1.5)])
row([("L:tab", 1.5)] + "QWERTYUIOP".map { (String($0), CGFloat(1)) } + [("{ [", 1), ("} ]", 1), ("| \\", 1)])
row([("L:caps lock", 1.75)] + "ASDFGHJKL".map { (String($0), CGFloat(1)) } + [(": ;", 1), ("\" '", 1), ("R:return", 1.75)])
row([("L:shift", 2.25)] + "ZXCVBNM".map { (String($0), CGFloat(1)) } + [("< ,", 1), ("> .", 1), ("? /", 1), ("R:shift", 2.25)])
// Bottom row, with the arrow keys as an inverted T.
do {
    var x = wellX
    for (word, symbol, units) in [("fn", "", 1.0), ("control", "⌃", 1.0), ("option", "⌥", 1.0), ("command", "⌘", 1.25), ("", "", 5.0), ("command", "⌘", 1.25), ("option", "⌥", 1.0)] as [(String, String, CGFloat)] {
        let r = key(x, y, units * u, rowH)
        if !word.isEmpty { center(word, r.midX, top(r, r.height - 17), attrs(13, .regular, legend)) }
        if !symbol.isEmpty { right(symbol, r.maxX - 10, top(r, 20), attrs(17, .regular, legend)) }
        x += units * u
    }
    let half = rowH / 2
    for (glyph, dx, dy) in [("◀", 0, half), ("▲", 1, 0), ("▼", 1, half), ("▶", 2, half)] as [(String, CGFloat, CGFloat)] {
        let r = R(x + dx * u, y + dy, u - gap, half - (dy == 0 ? 2 : gap))
        grad(r, 6, rgb(0x2A2A2D), rgb(0x18181A))
        center(glyph, r.midX, H - r.midY, attrs(11, .regular, legend))
    }
}

// The eye goes to the bar: the keys below it sink into the dark.
NSGradient(colors: [rgb(0x000000, 0), rgb(0x000000, 0.5)])!.draw(in: R(0, 520, W, 480), angle: -90)

NSGraphicsContext.restoreGraphicsState()
let jpeg = outPath.hasSuffix(".jpg")
try! rep.representation(using: jpeg ? .jpeg : .png, properties: jpeg ? [.compressionFactor: 0.93] : [:])!.write(to: URL(fileURLWithPath: outPath))

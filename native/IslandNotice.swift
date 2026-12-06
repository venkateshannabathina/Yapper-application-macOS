import AppKit
import CoreText

// The island is the recording pill. A notice springs the pill open into a bubble (like the iOS 17
// Dynamic Island going from compact to expanded), says one thing, and folds back into the pill.
// The bubble copies the compact banners of the "iOS 17 Dynamic Island Components" Figma file
// element for element: every position, size and colour below is Figma's, in Figma points, times
// `scale`. Island.swift writes the notices, RecordingBar opens the pill for them, and BarSurface
// draws them with `draw(in:time:buttonHover:)`.

/// One notice. Live's notices outrank device notices, so an earphone event never hides "Live off".
struct IslandNotice {
    /// Which Figma banner the notice copies.
    enum Layout {
        /// "Connected · Ladislav's Air Pods": the device's glyph, a grey caption over its name in
        /// bold, and the battery ring (or the check circle).
        case device(symbol: String, dimmed: Bool, caption: String, name: String, end: DeviceEnd)
        /// "Moved to iPhone": the glyph, one grey line, and ↩ when there's somewhere to go back to.
        case moved(symbol: String, line: String, undo: (() -> Void)?)
        /// Live dictate: "CONNECTED · Keep pointing at Satelite"'s caps caption over its title, in
        /// Live's red, without the radar: the text starts where Figma's icon-less "Screen Recording"
        /// banner starts it. While Live is on, Figma's X button (from "Timer") turns it off.
        case live(on: Bool, caption: String, title: String, stop: (() -> Void)?)
        /// "SilentMode · On · Unmute": a bare glyph, a grey caption over a bold title, and a grey button.
        case action(symbol: String, caption: String, title: String, button: String?, run: (() -> Void)?)
    }
    enum DeviceEnd { case battery(Int), check, none }

    var layout: Layout
    var priority = 0
    /// Read out by VoiceOver.
    var announcement: String

    var caption: String {
        switch layout {
        case .device(_, _, let caption, _, _), .live(_, let caption, _, _), .action(_, let caption, _, _, _): return caption
        case .moved: return ""
        }
    }
    var title: String {
        switch layout {
        case .device(_, _, _, let name, _): return name
        case .moved(_, let line, _): return line
        case .live(_, _, let title, _), .action(_, _, let title, _, _): return title
        }
    }
    /// The button's spoken name, if the notice has one.
    var buttonLabel: String? {
        switch layout {
        case .moved(_, _, let undo): return undo == nil ? nil : "Switch back"
        case .live(true, _, _, let stop): return stop == nil ? nil : "Turn off Live dictate"
        case .action(_, _, _, let button, let run): return run == nil ? nil : button
        default: return nil
        }
    }
    var buttonAction: (() -> Void)? {
        switch layout {
        case .moved(_, _, let undo): return undo
        case .live(true, _, _, let stop): return stop
        case .action(_, _, _, _, let run): return run
        default: return nil
        }
    }
    /// How long the bubble stays open; hovering it keeps it open longer.
    var duration: TimeInterval { buttonLabel == nil ? 3.2 : 5 }
    /// The battery ring fills as the bubble opens, so it redraws every frame while it shows.
    var animated: Bool {
        if case .device(_, _, _, _, .battery(_)) = layout { return true }
        return false
    }

    /// Figma's island is 38 pt tall; Yapper's active pill is 30. Every Figma measurement is
    /// multiplied by this, so the pill grows into the bubble exactly as the island grows into a
    /// banner (38 → 86, ×2.263) and the bubble keeps the banner's 367:86 shape.
    static let scale: CGFloat = 30.0 / 38.0
    /// The open bubble (Figma's 367 × 86 banner), upright on every dock. Its corner radius is half
    /// its height, like the banner's rx 43.
    static let size = NSSize(width: 367 * scale, height: 86 * scale)
}

enum IslandColor {
    static let caption = NSColor(hex: 0xA4A4A9)
    static let green = NSColor(hex: 0x37C058)
    static let ringTrack = NSColor(hex: 0x13351F)
    static let check = NSColor(hex: 0xF0F0F5)
    static let greyButton = NSColor(hex: 0x2C2C2D)
    static let greyButtonHover = NSColor(hex: 0x3A3A3C)
    static let blueButton = NSColor(hex: 0x1E2854)
    static let blueButtonHover = NSColor(hex: 0x28356D)
    static let blueIcon = NSColor(hex: 0x37A3DE)
    /// Live dictate's red: Figma's recording red ("● 00:06 · Screen Recording").
    static let red = NSColor(hex: 0xFA3532)
    /// Figma's X button ("Timer"): #838388 at 70 %.
    static let closeButton = NSColor(hex: 0x838388).withAlphaComponent(0.7)
    static let closeButtonHover = NSColor(hex: 0x838388).withAlphaComponent(0.9)
}

private extension NSColor {
    convenience init(hex: Int) {
        self.init(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}

/// Which notice the pill shows, and the one waiting for it. The pill only opens while it rests:
/// a notice that arrives during a recording waits, and only the most important one waits.
struct NoticeQueue {
    /// A notice that waited longer than this is stale and dropped.
    static let patience: TimeInterval = 30
    enum Outcome: Equatable {
        /// Open the pill.
        case show
        /// The pill is already open (or folding): swap the content and keep it open.
        case replace
        /// The pill is busy; shown once it rests.
        case wait
        case drop
    }
    /// On the pill, open or folding.
    private(set) var showing: IslandNotice?
    private(set) var waiting: IslandNotice?
    private var waitingSince: TimeInterval = 0

    /// `free`: the pill rests (no recording, processing or message), so it can open now.
    mutating func offer(_ notice: IslandNotice, at time: TimeInterval, free: Bool) -> Outcome {
        if let showing {
            // A device notice never covers Live's.
            guard notice.priority >= showing.priority else { return .drop }
            self.showing = notice
            return .replace
        }
        if let waiting, time - waitingSince <= Self.patience, waiting.priority > notice.priority { return .drop }
        if free { waiting = nil; showing = notice; return .show }
        waiting = notice; waitingSince = time
        return .wait
    }
    /// The pill rests again: the waiting notice, if it's still fresh.
    mutating func resume(at time: TimeInterval) -> IslandNotice? {
        guard showing == nil, let next = waiting else { return nil }
        waiting = nil
        guard time - waitingSince <= Self.patience else { return nil }
        showing = next
        return next
    }
    /// The notice folded away, or a recording took the pill.
    mutating func finish() { showing = nil }
}

// MARK: - Drawing (Figma points from the banner's top-left, times `scale`)

extension IslandNotice {
    /// Opening: the content fades in as the growing pill reveals it.
    static func contentAlpha(opening elapsed: Double, delay: Double = 0.08) -> Double {
        BarMotion.easeOut((elapsed - delay) / 0.2)
    }
    /// Folding: the content goes first, then the pill shrinks.
    static func contentAlpha(folding elapsed: Double) -> Double {
        1 - BarMotion.clamp(elapsed / 0.1)
    }

    /// Where the button is, for clicks; nil without one.
    func buttonRect(in r: NSRect) -> NSRect? {
        guard buttonLabel != nil else { return nil }
        if case .moved = layout { return Self.box(276, 26, 70, 34, in: r) }
        if case .live = layout { return Self.closeCircle(in: r) }
        return Self.box(264, 26, 79, 34, in: r)
    }

    /// The bubble's content in `r` (the open bubble's size). `time`: seconds since it opened.
    func draw(in r: NSRect, time: Double, buttonHover: Bool) {
        switch layout {
        case .device(let symbol, let dimmed, let caption, let name, let end):
            // A 44 pt circle at (24, 21) holds the device, as the AirPods image does.
            Self.glyph(symbol, fit: NSSize(width: 30, height: 30), center: (46, 43), tint: dimmed ? IslandColor.caption : .white, in: r)
            let right: CGFloat
            if case .none = end { right = 343 } else { right = 287 }
            Self.text(caption, size: 14, weight: .regular, color: IslandColor.caption, x: 76.2, baseline: 38.8, right: right, in: r)
            Self.text(name, size: 14, weight: .semibold, color: .white, x: 76.2, baseline: 56.2, right: right, in: r)
            switch end {
            case .battery(let level): Self.batteryRing(level, filled: BarMotion.easeOut(time / 0.7), in: r)
            case .check:
                Self.glyph("checkmark.circle", fit: NSSize(width: 47.8, height: 47.8), center: (319.8, 42.6),
                           tint: IslandColor.check, weight: .regular, in: r)
            case .none: break
            }
        case .moved(let symbol, let line, let undo):
            Self.glyph(symbol, fit: NSSize(width: 30, height: 30), center: (39, 43), tint: .white, in: r)
            Self.text(line, size: 14, weight: .regular, color: IslandColor.caption, x: 69, baseline: 56.2,
                      right: undo == nil ? 343 : 268, in: r)
            if undo != nil {
                Self.pill(Self.box(276, 26, 70, 34, in: r), fill: buttonHover ? IslandColor.blueButtonHover : IslandColor.blueButton)
                Self.glyph("arrow.uturn.backward", fit: NSSize(width: 16.8, height: 16.7), center: (311, 43.5),
                           tint: IslandColor.blueIcon, weight: .semibold, in: r)
            }
        case .live(let on, let caption, let title, let stop):
            let right: CGFloat = on && stop != nil ? 289 : 343
            Self.text(caption.uppercased(), size: 13, weight: .regular, color: on ? IslandColor.red : IslandColor.caption,
                      x: 30.7, baseline: 38.8, right: right, in: r)
            Self.text(title, size: 16, weight: .regular, color: .white, x: 30.7, baseline: 57.2, right: right, in: r)
            if on, stop != nil {
                let button = Self.closeCircle(in: r)
                (buttonHover ? IslandColor.closeButtonHover : IslandColor.closeButton).setFill()
                NSBezierPath(ovalIn: button).fill()
                Self.glyph("xmark", fit: NSSize(width: 19, height: 19), center: (323.3, 42.7), tint: .white, weight: .semibold, in: r)
            }
        case .action(let symbol, let caption, let title, let button, let run):
            Self.glyph(symbol, fit: NSSize(width: 23, height: 24.7), center: (49.4, 44), tint: .white, in: r)
            let right: CGFloat = run == nil ? 343 : 256
            Self.text(caption, size: 14, weight: .regular, color: IslandColor.caption, x: 84.45, baseline: 38.8, right: right, in: r)
            Self.text(title, size: 16, weight: .semibold, color: .white, x: 84.45, baseline: 57.2, right: right, in: r)
            if let button, run != nil {
                let frame = Self.box(264, 26, 79, 34, in: r)
                Self.pill(frame, fill: buttonHover ? IslandColor.greyButtonHover : IslandColor.greyButton)
                Self.centred(button, size: 14, weight: .semibold, color: .white, in: frame)
            }
        }
    }

    // MARK: Elements

    /// Figma's battery ring: a 48.6 pt track, a green arc clockwise from 12 o'clock, "NN%" inside.
    private static func batteryRing(_ level: Int, filled: Double, in r: NSRect) {
        let frame = circle(319.9, 42.7, 48.6, in: r)
        let width = 4.42 * scale
        let track = NSBezierPath(ovalIn: frame)
        track.lineWidth = width
        IslandColor.ringTrack.setStroke(); track.stroke()
        let fraction = Double(max(0, min(100, level))) / 100 * filled
        if fraction > 0 {
            let arc = NSBezierPath()
            arc.appendArc(withCenter: NSPoint(x: frame.midX, y: frame.midY), radius: frame.width / 2,
                          startAngle: 90, endAngle: 90 - 360 * fraction, clockwise: true)
            arc.lineWidth = width; arc.lineCapStyle = .round
            IslandColor.green.setStroke(); arc.stroke()
        }
        centred("\(level)%", size: 14, weight: .semibold, color: IslandColor.green, in: frame)
    }

    /// Figma's X button, 52.2 pt, ending where the banners' right-hand elements end.
    private static func closeCircle(in r: NSRect) -> NSRect { circle(323.3, 42.7, 52.16, in: r) }

    private static func pill(_ frame: NSRect, fill: NSColor) {
        fill.setFill()
        NSBezierPath(roundedRect: frame, xRadius: frame.height / 2, yRadius: frame.height / 2).fill()
    }

    // MARK: Figma coordinates

    /// A Figma point (from the banner's top-left, y down) in `r`.
    static func point(_ x: CGFloat, _ y: CGFloat, in r: NSRect) -> NSPoint {
        NSPoint(x: r.minX + x * scale, y: r.maxY - y * scale)
    }
    /// A Figma box (top-left x, y, width, height) in `r`.
    static func box(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, in r: NSRect) -> NSRect {
        NSRect(x: r.minX + x * scale, y: r.maxY - (y + h) * scale, width: w * scale, height: h * scale)
    }
    /// A Figma circle (centre, diameter) in `r`.
    static func circle(_ cx: CGFloat, _ cy: CGFloat, _ d: CGFloat, in r: NSRect) -> NSRect {
        box(cx - d / 2, cy - d / 2, d, d, in: r)
    }

    // MARK: Text: SF at Figma's size times `scale`, on Figma's baseline

    private static func line(_ text: String, size: CGFloat, weight: NSFont.Weight, color: NSColor) -> CTLine {
        CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: size * scale, weight: weight), .foregroundColor: color]))
    }
    /// One line starting at Figma's text x on its baseline, cut with … before `right`.
    private static func text(_ text: String, size: CGFloat, weight: NSFont.Weight, color: NSColor,
                             x: CGFloat, baseline: CGFloat, right: CGFloat, in r: NSRect) {
        var drawn = line(text, size: size, weight: weight, color: color)
        let width = (right - x) * scale
        if CTLineGetTypographicBounds(drawn, nil, nil, nil) > width,
           let truncated = CTLineCreateTruncatedLine(drawn, width, .end, line("…", size: size, weight: weight, color: color)) {
            drawn = truncated
        }
        draw(drawn, at: point(x, baseline, in: r))
    }
    /// A label whose ink is centred in `frame`, as Figma centres "Unmute" and "75%".
    private static func centred(_ text: String, size: CGFloat, weight: NSFont.Weight, color: NSColor, in frame: NSRect) {
        let line = line(text, size: size, weight: weight, color: color)
        let ink = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
        let capHeight = NSFont.systemFont(ofSize: size * scale, weight: weight).capHeight
        draw(line, at: NSPoint(x: frame.midX - ink.midX, y: frame.midY - capHeight / 2))
    }
    private static func draw(_ line: CTLine, at origin: NSPoint) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        context.textMatrix = .identity
        context.textPosition = origin
        CTLineDraw(line, context)
        context.restoreGState()
    }

    // MARK: Glyphs

    /// An SF Symbol in one colour whose ink is as large as fits in Figma's `fit` box, centred on
    /// `center`, the way Figma sizes its glyphs and images.
    private static func glyph(_ name: String, fit: NSSize, center: (CGFloat, CGFloat), tint: NSColor,
                              weight: NSFont.Weight = .regular, in r: NSRect) {
        guard let image = symbol(name, weight: weight, tint: tint) else { return }
        let ink = inkBounds(of: image, key: "\(name)|\(weight.rawValue)")
        let s = min(fit.width / ink.width, fit.height / ink.height) * scale
        let c = point(center.0, center.1, in: r)
        // Place the image so its ink's centre lands on `center`.
        let origin = NSPoint(x: c.x - (ink.midX * s), y: c.y - (ink.midY * s))
        image.draw(in: NSRect(x: origin.x, y: origin.y, width: image.size.width * s, height: image.size.height * s))
    }

    private static var inks = [String: NSRect]()
    /// Where a symbol image's ink is, in its own points: symbols carry padding around the ink.
    private static func inkBounds(of image: NSImage, key: String) -> NSRect {
        if let known = inks[key] { return known }
        let zoom = 4.0
        let width = Int(image.size.width * zoom), height = Int(image.size.height * zoom)
        guard width > 0, height > 0,
              let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8,
                                            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                            bytesPerRow: 0, bitsPerPixel: 0) else { return NSRect(origin: .zero, size: image.size) }
        bitmap.size = image.size
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        image.draw(in: NSRect(origin: .zero, size: image.size))
        NSGraphicsContext.restoreGraphicsState()
        var minX = width, maxX = -1, minY = height, maxY = -1
        let data = bitmap.bitmapData!, row = bitmap.bytesPerRow
        for y in 0..<height { for x in 0..<width where data[y * row + x * 4 + 3] > 24 {
            minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
        } }
        // Bitmap rows run top-down; the image's points run bottom-up.
        let ink = maxX < 0 ? NSRect(origin: .zero, size: image.size)
            : NSRect(x: Double(minX) / zoom, y: Double(height - 1 - maxY) / zoom,
                     width: Double(maxX - minX + 1) / zoom, height: Double(maxY - minY + 1) / zoom)
        inks[key] = ink
        return ink
    }

    private static var symbols = [String: NSImage]()
    /// An SF Symbol in one colour, cached: the bubble redraws every frame while it moves.
    static func symbol(_ name: String, weight: NSFont.Weight = .regular, tint: NSColor) -> NSImage? {
        let key = "\(name)|\(weight.rawValue)|\(tint.description)"
        if let cached = symbols[key] { return cached }
        guard let base = (NSImage(systemSymbolName: name, accessibilityDescription: nil)
                          ?? NSImage(systemSymbolName: "speaker.wave.2.fill", accessibilityDescription: nil))?
            .withSymbolConfiguration(.init(pointSize: 40, weight: weight)) else { return nil }
        let image = NSImage(size: base.size, flipped: false) { rect in
            base.draw(in: rect)
            tint.set()
            rect.fill(using: .sourceAtop)
            return true
        }
        symbols[key] = image
        return image
    }
}

import AppKit

// Render the vector into the standard PNG-based ICNS entries without changing the artwork.
let args = CommandLine.arguments
guard args.count == 3, let image = NSImage(contentsOfFile: args[1]) else {
    fatalError("Usage: swift generate-icon.swift <SVG or PNG> <output.icns>")
}
let output = URL(fileURLWithPath: args[2])
func uint32(_ value:Int)->Data {var n=UInt32(value).bigEndian;return Data(bytes:&n,count:4)}
let types = [16:["icp4","ic11"],32:["icp5","ic12"],128:["ic07","ic13"],256:["ic08","ic14"],512:["ic09","ic10"]]
var chunks=Data()
for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = points * scale
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0), let context = NSGraphicsContext(bitmapImageRep: bitmap) else { fatalError("Cannot allocate icon bitmap") }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        context.imageInterpolation = .high
        let bounds = NSRect(x: 0, y: 0, width: pixels, height: pixels)
        NSColor.clear.setFill(); bounds.fill()
        image.draw(in: bounds, from: .zero, operation: .sourceOver, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()
        guard let png = bitmap.representation(using: .png, properties: [:]) else { fatalError("Cannot encode icon") }
        chunks.append(Data(types[points]![scale-1].utf8))
        chunks.append(uint32(png.count+8));chunks.append(png)
    }
}
var icns=Data("icns".utf8);icns.append(uint32(chunks.count+8));icns.append(chunks)
try icns.write(to:output,options:.atomic)

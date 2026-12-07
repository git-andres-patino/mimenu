// Dibuja el ícono de la app (opción C) y crea AppIcon.icns. Uso: swift icon.swift
// Grid de Apple: lienzo 1024, cuerpo 824x824 con margen 100.
import AppKit

func png(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let c = NSGraphicsContext.current!.cgContext
    let s = CGFloat(px) / 1024
    c.scaleBy(x: s, y: -s); c.translateBy(x: 0, y: -1024) // y hacia abajo, como el SVG
    func hex(_ v: UInt32) -> NSColor { NSColor(red: CGFloat(v >> 16 & 255) / 255, green: CGFloat(v >> 8 & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: 1) }
    let body = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 185, yRadius: 185)
    c.saveGState()
    c.setShadow(offset: CGSize(width: 0, height: 10), blur: 24, color: NSColor.black.withAlphaComponent(0.25).cgColor)
    NSColor.white.setFill(); body.fill()
    c.restoreGState()
    hex(0xD3D1C7).setStroke(); body.lineWidth = 3; body.stroke()
    for (x, col) in [(347.0, 0x1D9E75), (512.0, 0xEF9F27), (677.0, 0xE24B4A)] as [(CGFloat, UInt32)] {
        hex(col).setFill(); NSBezierPath(ovalIn: NSRect(x: x - 62, y: 375 - 62, width: 124, height: 124)).fill()
    }
    hex(0x2C2C2A).setFill()
    NSBezierPath(roundedRect: NSRect(x: 265, y: 540, width: 494, height: 234), xRadius: 117, yRadius: 117).fill()
    NSColor.white.setFill(); NSBezierPath(ovalIn: NSRect(x: 642 - 82, y: 657 - 82, width: 164, height: 164)).fill()
    return rep.representation(using: .png, properties: [:])!
}

let dir = URL(fileURLWithPath: "AppIcon.iconset")
try? FileManager.default.removeItem(at: dir)
try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
for pt in [16, 32, 128, 256, 512] {
    try! png(pt).write(to: dir.appendingPathComponent("icon_\(pt)x\(pt).png"))
    try! png(pt * 2).write(to: dir.appendingPathComponent("icon_\(pt)x\(pt)@2x.png"))
}
let p = Process()
p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
p.arguments = ["-c", "icns", dir.path, "-o", "AppIcon.icns"]
try! p.run(); p.waitUntilExit()
try? FileManager.default.removeItem(at: dir)
print(p.terminationStatus == 0 ? "AppIcon.icns listo" : "iconutil falló")

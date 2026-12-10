import SwiftUI
import Carbon.HIToolbox
import IOKit.pwr_mgt

// Run with: .build/debug/MiMenu --selftest   (or ./build.sh test)
// Prints PASS/FAIL/SKIP per check and exits 1 if anything failed.
enum SelfTest {
    private static var failures = 0

    private static func check(_ name: String, _ ok: Bool, _ detail: @autoclosure () -> String = "") {
        if ok { print("PASS \(name)") } else { failures += 1; print("FAIL \(name): \(detail())") }
    }

    private static func skip(_ name: String, _ reason: String) { print("SKIP \(name): \(reason)") }

    private static func near(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.minX - b.minX) < 0.01 && abs(a.minY - b.minY) < 0.01 && abs(a.width - b.width) < 0.01 && abs(a.height - b.height) < 0.01
    }

    static func run() -> Never {
        let generalBefore = NSPasteboard.general.changeCount
        stats()
        windowManager()
        clipboard()
        annotate()
        check("clipboard.general-untouched", NSPasteboard.general.changeCount == generalBefore,
              "changeCount \(generalBefore) -> \(NSPasteboard.general.changeCount)")
        diskCleaner()
        memoryCleaner()
        menuIcon()
        noSleep()
        brightness()
        hotkeys()
        altTab()
        keyboardCleaner()
        features()
        panelSnapshot()
        print(failures == 0 ? "OK" : "\(failures) FAILED")
        fflush(stdout)
        exit(failures == 0 ? 0 : 1)
    }

    // Renders the real panel offscreen (dark mode) to MIMENU_PANEL_PNG, for visual review without Screen Recording.
    private static func panelSnapshot() {
        guard let path = ProcessInfo.processInfo.environment["MIMENU_PANEL_PNG"] else { return }
        // ponytail: AppKit-backed controls (toggles, slider) render as placeholders; good enough to review layout.
        let png: Data? = MainActor.assumeIsolated {
            let r = ImageRenderer(content: PanelView().environmentObject(Features.shared)
                .background(Color(white: 0.13)).environment(\.colorScheme, .dark))
            r.scale = 2
            return r.nsImage?.tiffRepresentation.flatMap { NSBitmapImageRep(data: $0)?.representation(using: .png, properties: [:]) }
        }
        check("panel.png-written", (try? png?.write(to: URL(fileURLWithPath: path))) != nil, path)
    }

    // MARK: Stats

    private static func stats() {
        let m = Stats.memoryUsed()
        check("stats.memory", m > 0 && m <= 1, "\(m)")
        let d = Stats.diskUsed()
        check("stats.disk", d.map { $0 > 0 && $0 < 1 } ?? false, "\(String(describing: d))")

        var prev: [UInt32] = [0, 0, 0, 0]
        _ = Stats.cpuLoad(&prev)
        // Kernel tick counters update coarsely: burn CPU until a non-zero sample shows up (max 3s).
        var x = 0.0, c = 0.0
        let deadline = Date().addingTimeInterval(3)
        repeat {
            let end = Date().addingTimeInterval(0.3)
            while Date() < end { for i in 0..<10_000 { x += Double(i).squareRoot() } }
            c = Stats.cpuLoad(&prev)
        } while c == 0 && Date() < deadline
        check("stats.cpu", c > 0 && c <= 1 && x > 0, "\(c)")
    }

    // MARK: WindowManager

    private static func windowManager() {
        let r = CGRect(x: 0, y: 25, width: 1000, height: 800)
        func layout(_ key: Int) -> CGRect? { WindowManager.layouts.first { $0.1 == key }.map { $0.2(r) } }
        check("windows.left", layout(kVK_LeftArrow).map { near($0, CGRect(x: 0, y: 25, width: 500, height: 800)) } ?? false, "\(String(describing: layout(kVK_LeftArrow)))")
        check("windows.right", layout(kVK_RightArrow).map { near($0, CGRect(x: 500, y: 25, width: 500, height: 800)) } ?? false, "\(String(describing: layout(kVK_RightArrow)))")
        check("windows.up", layout(kVK_UpArrow).map { near($0, r) } ?? false, "\(String(describing: layout(kVK_UpArrow)))")
        let down = layout(kVK_DownArrow)
        check("windows.down", down.map { $0.width < r.width && $0.height < r.height && abs($0.midX - r.midX) < 0.01 && abs($0.midY - r.midY) < 0.01 } ?? false, "\(String(describing: down))")
        check("windows.layout-ids", Set(WindowManager.layouts.map { $0.0 }).count == 4, "ids must be unique")

        // Primary screen: menu bar 25pt at the top, visibleFrame 875 tall on a 900pt screen.
        let a = WindowManager.axRect(visibleFrame: CGRect(x: 0, y: 0, width: 1440, height: 875), primaryHeight: 900)
        check("windows.axRect-primary", near(a, CGRect(x: 0, y: 25, width: 1440, height: 875)), "\(a)")
        // Secondary screen above the primary (Cocoa y grows up): AX y goes negative.
        let up = WindowManager.axRect(visibleFrame: CGRect(x: 0, y: 900, width: 1920, height: 1055), primaryHeight: 900)
        check("windows.axRect-above", near(up, CGRect(x: 0, y: -1055, width: 1920, height: 1055)), "\(up)")
        // Secondary screen to the right, taller than the primary.
        let right = WindowManager.axRect(visibleFrame: CGRect(x: 1440, y: 0, width: 1920, height: 1055), primaryHeight: 900)
        check("windows.axRect-right", near(right, CGRect(x: 1440, y: -155, width: 1920, height: 1055)), "\(right)")
    }

    // MARK: Clipboard

    private static func txt(_ s: String...) -> [ClipItem] { s.map { ClipItem(text: $0) } }

    // Solid-colour PNG.
    private static func pngData(_ w: Int, _ h: Int, _ c: NSColor = .white) -> Data {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        c.setFill(); NSRect(x: 0, y: 0, width: w, height: h).fill()
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:])!
    }

    private static func clipboard() {
        let fm = FileManager.default
        let pb = NSPasteboard(name: .init("mimenu-selftest-\(UUID())"))
        defer { pb.releaseGlobally() }
        let dir = fm.temporaryDirectory.appendingPathComponent("mimenu-selftest-\(UUID())")
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) } // temp dir only: history file + images folder
        let file = dir.appendingPathComponent("clipboard.json")
        let images = dir.appendingPathComponent("images")
        func imageFiles() -> Int { (try? fm.contentsOfDirectory(atPath: images.path))?.count ?? 0 }

        func write(_ s: String, extra: [String] = []) {
            pb.declareTypes([.string] + extra.map { NSPasteboard.PasteboardType($0) }, owner: nil)
            pb.setString(s, forType: .string)
        }
        func writeImage(_ png: Data, extra: [String] = []) {
            pb.declareTypes([.png] + extra.map { NSPasteboard.PasteboardType($0) }, owner: nil)
            pb.setData(png, forType: .png)
        }

        let c = Clipboard(pasteboard: pb, file: file)
        check("clipboard.starts-empty", c.items.isEmpty, "\(c.items)")
        write("hola"); c.poll()
        check("clipboard.first", c.items == txt("hola"), "\(c.items)")
        write("mundo"); c.poll()
        check("clipboard.order", c.items == txt("mundo", "hola"), "\(c.items)")
        write("hola"); c.poll()
        check("clipboard.dedup", c.items == txt("hola", "mundo"), "\(c.items)")
        write("  \n\t "); c.poll()
        check("clipboard.whitespace-ignored", c.items == txt("hola", "mundo"), "\(c.items)")
        write("secreto", extra: ["org.nspasteboard.ConcealedType"]); c.poll()
        check("clipboard.concealed-ignored", c.items == txt("hola", "mundo"), "\(c.items)")
        write("temporal", extra: ["org.nspasteboard.TransientType"]); c.poll()
        check("clipboard.transient-ignored", c.items == txt("hola", "mundo"), "\(c.items)")
        c.poll(); c.poll()
        check("clipboard.no-change-noop", c.items == txt("hola", "mundo"), "\(c.items)")

        let c2 = Clipboard(pasteboard: pb, file: file)
        check("clipboard.persistence", c2.items == txt("hola", "mundo"), "\(c2.items)")
        c2.copy(ClipItem(text: "copiado")); c2.poll()
        check("clipboard.copy-roundtrip", pb.string(forType: .string) == "copiado" && c2.items.first == ClipItem(text: "copiado"), "\(c2.items)")

        // Save as file: the file holds the full text and the clipboard holds its path
        let long = String(repeating: "línea larga ñ 😀\n", count: 20_000)
        let files = dir.appendingPathComponent("files")
        let txtURL = c2.saveAsFile(long, ext: "txt", dir: files)
        check("clipboard.file-txt", txtURL?.pathExtension == "txt" && txtURL.flatMap { try? String(contentsOf: $0, encoding: .utf8) } == long)
        check("clipboard.file-path-copied", txtURL != nil && pb.string(forType: .string) == txtURL?.path, pb.string(forType: .string) ?? "nil")
        let mdURL = c2.saveAsFile(long, ext: "md", dir: files)
        check("clipboard.file-md", mdURL?.pathExtension == "md" && mdURL != txtURL && mdURL.flatMap { try? String(contentsOf: $0, encoding: .utf8) } == long)
        check("clipboard.file-unwritable", c2.saveAsFile("x", ext: "txt", dir: URL(fileURLWithPath: "/System/mimenu-no")) == nil)

        // Images
        let a = pngData(40, 30, .red), b = pngData(20, 10, .blue)
        writeImage(a); c.poll()
        let itemA = c.items.first
        check("clipboard.image-added", c.items.count == 3 && itemA?.image != nil && itemA?.text == nil && imageFiles() == 1,
              "\(c.items), files \(imageFiles())")
        check("clipboard.image-file-is-png", itemA?.image.flatMap { try? Data(contentsOf: c.imageURL($0)) } == a)
        writeImage(b); c.poll()
        let itemB = c.items.first
        check("clipboard.image-order", c.items.count == 4 && itemB != itemA && c.items[1] == itemA && imageFiles() == 2, "\(c.items)")
        writeImage(a); c.poll()
        check("clipboard.image-dedup", c.items.count == 4 && c.items.first == itemA && c.items[1] == itemB && imageFiles() == 2,
              "\(c.items), files \(imageFiles())")
        write("despues"); c.poll()
        check("clipboard.text-after-image", c.items.first == ClipItem(text: "despues") && c.items[1] == itemA, "\(c.items)")
        // TIFF-only sources (screenshots from some apps) are converted to PNG.
        let tiff = NSBitmapImageRep(data: pngData(8, 8, .green))!.tiffRepresentation!
        pb.declareTypes([.tiff], owner: nil); pb.setData(tiff, forType: .tiff); c.poll()
        check("clipboard.tiff-converted", c.items.first?.image != nil && imageFiles() == 3, "\(c.items), files \(imageFiles())")
        // String wins over image when both are on the pasteboard.
        pb.declareTypes([.string, .png], owner: nil); pb.setString("celdas", forType: .string); pb.setData(b, forType: .png); c.poll()
        check("clipboard.string-wins", c.items.first == ClipItem(text: "celdas") && imageFiles() == 3, "\(c.items)")

        let n = c.items.count
        writeImage(pngData(5, 5, .black), extra: ["org.nspasteboard.ConcealedType"]); c.poll()
        check("clipboard.concealed-image-ignored", c.items.count == n && imageFiles() == 3, "\(c.items.count) vs \(n)")
        writeImage(Data("not a png".utf8)); c.poll()
        check("clipboard.invalid-image-ignored", c.items.count == n && imageFiles() == 3, "\(c.items.count) vs \(n)")
        let big = pngData(4, 4, .orange) + Data(count: Clipboard.maxImageBytes) // trailing bytes after IEND still decode
        check("clipboard.oversize-is-decodable", CGImageSourceCreateWithData(big as CFData, nil).map { CGImageSourceGetCount($0) } == 1)
        writeImage(big); c.poll()
        check("clipboard.oversize-ignored", c.items.count == n && imageFiles() == 3, "\(c.items.count) vs \(n)")

        // copy(image item): the pasteboard gets a PNG (and TIFF) of the same pixel size, and polling it again changes nothing.
        write("otro"); c.poll()
        c.copy(itemA!)
        let back = pb.data(forType: .png).flatMap { NSBitmapImageRep(data: $0) }
        check("clipboard.copy-image", back?.pixelsWide == 40 && back?.pixelsHigh == 30 && pb.data(forType: .tiff) != nil,
              "\(String(describing: back?.pixelsWide))x\(String(describing: back?.pixelsHigh))")
        let m = c.items.count
        c.poll()
        check("clipboard.copy-image-dedup", c.items.count == m && c.items.first == itemA && imageFiles() == 3, "\(c.items.count) vs \(m)")
        check("clipboard.thumbnail", itemA?.image.flatMap { c.thumbnail($0) }.map { $0.size == NSSize(width: 40, height: 30) } ?? false)
        check("clipboard.matches", itemA?.matches("imagen") == true && itemA?.matches("IMA") == true && itemA?.matches("hola") == false
              && ClipItem(text: "hola").matches("imagen") == false && ClipItem(text: "hola").matches("OL") && itemA?.matches("") == true)

        // New format on disk, and image items survive a reload.
        let c3 = Clipboard(pasteboard: pb, file: file)
        check("clipboard.image-persistence", c3.items == c.items && c3.items.first == itemA, "\(c3.items)")

        // Old history files were a plain [String].
        let legacy = dir.appendingPathComponent("legacy").appendingPathComponent("clipboard.json")
        try? fm.createDirectory(at: legacy.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Data(#"["uno","dos \"tres\""]"#.utf8).write(to: legacy)
        let old = Clipboard(pasteboard: pb, file: legacy)
        check("clipboard.migration", old.items == txt("uno", "dos \"tres\""), "\(old.items)")
        write("nuevo"); old.poll()
        let migrated = (try? JSONDecoder().decode([ClipItem].self, from: Data(contentsOf: legacy))) ?? []
        check("clipboard.migration-rewrites-new-format", migrated == txt("nuevo", "uno", "dos \"tres\""), "\(migrated)")
        try? Data("garbage".utf8).write(to: legacy)
        check("clipboard.corrupt-file-is-empty", Clipboard(pasteboard: pb, file: legacy).items.isEmpty)

        c.clear()
        let onDisk = (try? JSONDecoder().decode([ClipItem].self, from: Data(contentsOf: file))) ?? [ClipItem(text: "<unreadable>")]
        check("clipboard.clear", c.items.isEmpty && onDisk.isEmpty && imageFiles() == 0, "memory \(c.items), file \(onDisk), images \(imageFiles())")
    }

    // MARK: Annotation.render

    private static func annotate() {
        let w = 200, h = 100
        let base = NSImage(data: pngData(w, h))!
        func pix(_ img: NSImage, _ x: Int, _ y: Int) -> (r: CGFloat, g: CGFloat, b: CGFloat) {
            let rep = NSBitmapImageRep(cgImage: img.cgImage(forProposedRect: nil, context: nil, hints: nil)!)
            let c = rep.colorAt(x: x, y: y)!.usingColorSpace(.deviceRGB)!
            return (c.redComponent, c.greenComponent, c.blueComponent)
        }
        func isWhite(_ p: (r: CGFloat, g: CGFloat, b: CGFloat)) -> Bool { p.r > 0.98 && p.g > 0.98 && p.b > 0.98 }
        func px(_ img: NSImage) -> Data { (img.representations.first as! NSBitmapImageRep).bitmapData.map { Data(bytes: $0, count: w * h * 4) } ?? Data() }

        let pen = Annotation(tool: .pen, ink: .rojo, width: 6, points: [CGPoint(x: 20, y: 50), CGPoint(x: 100, y: 50), CGPoint(x: 180, y: 50)])
        let out = Annotation.render(base: base, annotations: [pen])
        let cg = out.cgImage(forProposedRect: nil, context: nil, hints: nil)!
        check("annotate.size", cg.width == w && cg.height == h, "\(cg.width)x\(cg.height)")
        let red = pix(out, 100, 50)
        check("annotate.pen", red.r > 0.8 && red.g < 0.3 && red.b < 0.3, "\(red)")
        check("annotate.pen-only-on-stroke", isWhite(pix(out, 100, 30)) && isWhite(pix(out, 10, 50)), "\(pix(out, 100, 30)) \(pix(out, 10, 50))")

        let hl = Annotation.render(base: base, annotations: [Annotation(tool: .highlighter, ink: .amarillo, width: 20, points: [CGPoint(x: 20, y: 50), CGPoint(x: 180, y: 50)])])
        let y = pix(hl, 100, 50)
        check("annotate.highlighter-blended", y.r > 0.95 && y.b > 0.5 && y.b < 0.8, "\(y)")
        check("annotate.highlighter-flat-cap", isWhite(pix(hl, 15, 50)), "\(pix(hl, 15, 50))")
        let both = Annotation.render(base: base, annotations: [pen, Annotation(tool: .highlighter, ink: .amarillo, width: 20, points: [CGPoint(x: 20, y: 50), CGPoint(x: 180, y: 50)])])
        let under = pix(both, 100, 50)
        check("annotate.highlighter-translucent-over-red", under.r > 0.9 && under.g > 0.2 && under.g < 0.9, "\(under)")

        let rect = Annotation.render(base: base, annotations: [Annotation(tool: .rect, ink: .azul, width: 4, points: [CGPoint(x: 160, y: 80), CGPoint(x: 40, y: 20)])])
        let top = pix(rect, 100, 20), centre = pix(rect, 100, 50)
        check("annotate.rect-border", top.b > 0.8 && top.r < 0.3, "\(top)")
        check("annotate.rect-hollow", isWhite(centre), "\(centre)")

        let arrow = Annotation.render(base: base, annotations: [Annotation(tool: .arrow, ink: .verde, width: 4, points: [CGPoint(x: 20, y: 50), CGPoint(x: 150, y: 50)])])
        let tip = pix(arrow, 148, 50)
        check("annotate.arrow-tip", tip.g > 0.6 && tip.r < 0.4, "\(tip)")
        var head = false
        for yy in 40...60 where abs(yy - 50) >= 3 { for xx in 134...150 where !isWhite(pix(arrow, xx, yy)) { head = true } }
        check("annotate.arrow-head", head, "no coloured pixel off the shaft near the tip")
        check("annotate.arrow-not-past-tip", isWhite(pix(arrow, 165, 50)))

        let text = Annotation.render(base: base, annotations: [Annotation(tool: .text, ink: .negro, width: 4, points: [CGPoint(x: 20, y: 30)], text: "Hola")])
        var dark = 0
        for yy in 30..<60 { for xx in 20..<120 where !isWhite(pix(text, xx, yy)) { dark += 1 } }
        check("annotate.text", dark > 20, "\(dark) non-white pixels in the text box")
        check("annotate.text-upright", { var top = 0, bottom = 0
            for xx in 20..<120 { for yy in 30..<42 where !isWhite(pix(text, xx, yy)) { top += 1 }; for yy in 42..<54 where !isWhite(pix(text, xx, yy)) { bottom += 1 } }
            return top > 0 && bottom > 0 && isWhite(pix(text, 150, 90)) }(), "text not drawn inside its top-left box")

        // Undo = dropping the last annotation: identical to rendering without it.
        let rectA = Annotation(tool: .rect, ink: .azul, width: 4, points: [CGPoint(x: 40, y: 20), CGPoint(x: 160, y: 80)])
        let undone = Annotation.render(base: base, annotations: [pen, rectA].dropLast())
        check("annotate.undo", px(undone) == px(Annotation.render(base: base, annotations: [pen])) && px(undone) != px(Annotation.render(base: base, annotations: [pen, rectA])))
        let none = Annotation.render(base: base, annotations: [pen, rectA].dropLast(2))
        check("annotate.undo-all", isWhite(pix(none, 100, 50)) && px(none) == px(Annotation.render(base: base, annotations: [])))
        let tone = NSImage(data: pngData(30, 30, NSColor(deviceRed: 0.64, green: 0.6, blue: 0.69, alpha: 1)))!
        let kept = Annotation.render(base: tone, annotations: []).png.flatMap { NSImage(data: $0) }
        let (p0, p1) = (pix(tone, 10, 10), kept.map { pix($0, 10, 10) } ?? (r: 0, g: 0, b: 0))
        check("annotate.colors-preserved", abs(p0.r - p1.r) + abs(p0.g - p1.g) + abs(p0.b - p1.b) < 0.02, "\(p0) -> \(p1)")
        check("annotate.png", out.png.flatMap { NSBitmapImageRep(data: $0) }.map { $0.pixelsWide == w && $0.pixelsHigh == h } ?? false)
    }

    // MARK: DiskCleaner

    private static func diskCleaner() {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("mimenu-selftest-\(UUID())")
        defer { try? fm.removeItem(at: dir) } // temp dir only
        let sub = dir.appendingPathComponent("sub")
        let f1 = dir.appendingPathComponent("a.bin"), f2 = sub.appendingPathComponent("b.bin")
        do {
            try fm.createDirectory(at: sub, withIntermediateDirectories: true)
            try Data(count: 10_000).write(to: f1)
            try Data(count: 50_000).write(to: f2)
        } catch { return check("disk.setup", false, "\(error)") }

        let before = DiskCleaner.size(dir)
        check("disk.size", before >= 60_000, "\(before)")
        DiskCleaner.remove([f1, sub])
        check("disk.remove", !fm.fileExists(atPath: f1.path) && !fm.fileExists(atPath: sub.path), "files still exist")
        check("disk.size-missing", DiskCleaner.size(f1) == 0 && DiskCleaner.size(sub) == 0, "\(DiskCleaner.size(f1)) \(DiskCleaner.size(sub))")
        check("disk.size-shrinks", DiskCleaner.size(dir) < before, "\(DiskCleaner.size(dir)) vs \(before)")
        DiskCleaner.remove([f1]) // removing something already gone must not crash
        check("disk.remove-missing", true)
        check("disk.dirs", DiskCleaner.dirs.count == 3 && DiskCleaner.dirs.allSatisfy { $0.path.hasPrefix(NSHomeDirectory() + "/Library") }, "\(DiskCleaner.dirs)")
    }

    // MARK: MemoryCleaner (never runs purge or osascript)

    private static func memoryCleaner() {
        check("memory.script", MemoryCleaner.script == #"do shell script "/usr/sbin/purge" with administrator privileges"#, MemoryCleaner.script)
        let gb: UInt64 = 1 << 30
        let freed = MemoryCleaner.freedText(before: 0.6, after: 0.5, total: 16 * gb)
        check("memory.freed-text", freed.contains("Liberaste") && (freed.contains("GB") || freed.contains("MB")), freed)
        let same = MemoryCleaner.freedText(before: 0.5, after: 0.6, total: 16 * gb)
        check("memory.already-optimized", same.contains("ya estaba optimizada") && !same.contains("Liberaste"), same)
        check("memory.equal-optimized", MemoryCleaner.freedText(before: 0.5, after: 0.5, total: 16 * gb) == same)
        check("memory.tiny-optimized", MemoryCleaner.freedText(before: 0.50001, after: 0.5, total: 16 * gb) == same, "tiny amounts shouldn't print 'Zero KB'")
    }

    // MARK: MenuIcon

    // Renders the icon into a bitmap `scale`x its point size; `bg` pre-fills it (nil = transparent).
    private static func render(_ img: NSImage, scale: Int, bg: NSColor? = nil) -> NSBitmapImageRep {
        let w = Int(img.size.width) * scale, h = Int(img.size.height) * scale
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        if let bg { bg.setFill(); NSRect(x: 0, y: 0, width: w, height: h).fill() }
        img.draw(in: NSRect(x: 0, y: 0, width: w, height: h))
        NSGraphicsContext.restoreGraphicsState()
        return rep
    }

    private static func menuIcon() {
        let img = MenuIcon.image
        check("icon.template", img.isTemplate)
        check("icon.size", img.size == NSSize(width: 20, height: 16), "\(img.size)")
        let rep = render(img, scale: 2)
        // Point coordinates, y from the top (bitmap row 0 is the top).
        func alpha(_ x: Double, _ y: Double) -> CGFloat { rep.colorAt(x: Int(x * 2), y: Int(y * 2))?.alphaComponent ?? -1 }
        for x in [4.0, 10.0, 16.0] { check("icon.dot-\(Int(x))", alpha(x, 3) > 0.9, "alpha \(alpha(x, 3))") }
        check("icon.dot-gaps", alpha(7, 3) < 0.1 && alpha(13, 3) < 0.1, "alpha \(alpha(7, 3)) \(alpha(13, 3))")
        check("icon.row-gap", alpha(10, 6.5) < 0.1, "alpha \(alpha(10, 6.5))")
        check("icon.pill-right", alpha(12, 11.5) > 0.9 && alpha(17, 11.5) > 0.9, "alpha \(alpha(12, 11.5)) \(alpha(17, 11.5))")
        check("icon.knob-hole", alpha(4.5, 11.5) < 0.1, "alpha \(alpha(4.5, 11.5))")
        check("icon.pill-left-rim", alpha(1.8, 11.5) > 0.9, "alpha \(alpha(1.8, 11.5))")

        if let path = ProcessInfo.processInfo.environment["MIMENU_ICON_PNG"] {
            let png = render(img, scale: 8, bg: .white).representation(using: .png, properties: [:])
            check("icon.png-written", (try? png?.write(to: URL(fileURLWithPath: path))) != nil, path)
        }
    }

    // MARK: NoSleep

    private static func assertionCount() -> Int {
        var d: Unmanaged<CFDictionary>?
        guard IOPMCopyAssertionsByProcess(&d) == kIOReturnSuccess, let dict = d?.takeRetainedValue() as? [Int: [[String: Any]]] else { return -1 }
        let mine = dict[Int(getpid())] ?? []
        return mine.filter { ($0[kIOPMAssertionNameKey as String] as? String) == "MiMenu: No dormir" }.count
    }

    private static func noSleep() {
        check("nosleep.initial", !NoSleep.isActive && assertionCount() == 0, "active \(NoSleep.isActive), count \(assertionCount())")
        NoSleep.enable(true)
        check("nosleep.on", NoSleep.isActive && assertionCount() == 1, "active \(NoSleep.isActive), count \(assertionCount())")
        NoSleep.enable(true)
        check("nosleep.twice", assertionCount() == 1, "count \(assertionCount())")
        NoSleep.enable(false)
        check("nosleep.off", !NoSleep.isActive && assertionCount() == 0, "active \(NoSleep.isActive), count \(assertionCount())")
        NoSleep.enable(false)
        check("nosleep.off-twice", !NoSleep.isActive)
    }

    // MARK: Brightness

    private static func brightness() {
        Brightness.set(1)
        check("brightness.set-1", true)
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var n: UInt32 = 0
        CGGetOnlineDisplayList(16, &ids, &n)
        guard let ext = ids.prefix(Int(n)).first(where: { CGDisplayIsBuiltin($0) == 0 }) else {
            return skip("brightness.external", "no external display online")
        }
        Brightness.set(0.5)
        var rMin: CGGammaValue = 0, rMax: CGGammaValue = 0, rGamma: CGGammaValue = 0
        var gMin: CGGammaValue = 0, gMax: CGGammaValue = 0, gGamma: CGGammaValue = 0
        var bMin: CGGammaValue = 0, bMax: CGGammaValue = 0, bGamma: CGGammaValue = 0
        CGGetDisplayTransferByFormula(ext, &rMin, &rMax, &rGamma, &gMin, &gMax, &gGamma, &bMin, &bMax, &bGamma)
        check("brightness.external", [rMax, gMax, bMax].allSatisfy { abs($0 - 0.5) < 0.02 }, "max r/g/b = \(rMax) \(gMax) \(bMax)")
        Brightness.set(1)
        CGDisplayRestoreColorSyncSettings()
    }

    // MARK: Hotkeys

    private static func hotkeys() {
        let mods = cmdKey | optionKey | controlKey | shiftKey
        check("hotkeys.register", Hotkeys.register(999, kVK_F19, mods) {} == noErr)
        check("hotkeys.register-again", Hotkeys.register(999, kVK_F19, mods) {} == noErr)
        // Same combo under another id must fail while 999 holds it, and succeed once 999 is released.
        check("hotkeys.conflict", Hotkeys.register(998, kVK_F19, mods) {} != noErr, "duplicate combo accepted")
        Hotkeys.unregister(999)
        check("hotkeys.unregister", Hotkeys.register(998, kVK_F19, mods) {} == noErr, "combo still held after unregister")
        Hotkeys.unregister(998)
        Hotkeys.unregister(998) // unregistering an unknown id is a no-op
        check("hotkeys.unregister-twice", true)
    }

    // MARK: AltTab

    private static func altTab() {
        let wins = AltTab.listWindows()
        if AXIsProcessTrusted() {
            check("alttab.titles", wins.allSatisfy { !$0.title.isEmpty }, "empty title in \(wins.count) windows")
        } else {
            skip("alttab.titles", "Accessibility not granted (\(wins.count) windows listed)")
        }
    }

    // MARK: KeyboardCleaner

    private static func keyboardCleaner() {
        if AXIsProcessTrusted() {
            let on = KeyboardCleaner.enable(true)
            let off = KeyboardCleaner.enable(false) // release immediately so the keyboard is never held
            check("keyboard.enable", on, "tap not created although trusted")
            check("keyboard.disable", off)
        } else {
            check("keyboard.untrusted", !KeyboardCleaner.enable(true), "enable(true) succeeded without permission")
            _ = KeyboardCleaner.enable(false)
        }
    }

    // MARK: Features defaults

    private static func features() {
        let d = UserDefaults(suiteName: "mimenu-selftest-\(UUID())")!
        check("features.pref-fallback", pref("x", true, d) && !pref("x", false, d))
        d.set(false, forKey: "x")
        check("features.pref-stored", !pref("x", true, d))
        d.set("no-bool", forKey: "x")
        check("features.pref-wrong-type", pref("x", true, d))

        // Features() reads the real defaults (read-only; didSet doesn't fire in init), so only judge it on a fresh state.
        let keys = ["monitoring", "windows", "altTab", "clipboard", "noSleep", "brightness"]
        guard keys.allSatisfy({ UserDefaults.standard.object(forKey: $0) == nil }) else {
            return skip("features.defaults", "user defaults already hold values")
        }
        let f = Features()
        check("features.defaults", f.monitoring && f.windows && f.altTab && f.clipboard && !f.noSleep && !f.keyboardClean && f.brightness == 1,
              "\(f.monitoring) \(f.windows) \(f.altTab) \(f.clipboard) \(f.noSleep) \(f.keyboardClean) \(f.brightness)")
    }
}

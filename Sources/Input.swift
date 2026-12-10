import SwiftUI
import Carbon.HIToolbox
import CryptoKit

// MARK: - Atajos globales (Carbon: no necesita permisos)

enum Hotkeys {
    private static var handlers: [UInt32: () -> Void] = [:]
    private static var refs: [UInt32: EventHotKeyRef] = [:]
    private static var installed = false

    @discardableResult
    static func register(_ id: UInt32, _ key: Int, _ mods: Int, _ fn: @escaping () -> Void) -> OSStatus {
        if !installed {
            var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, ev, _ in
                var hk = EventHotKeyID()
                GetEventParameter(ev, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                  nil, MemoryLayout<EventHotKeyID>.size, nil, &hk)
                Hotkeys.handlers[hk.id]?()
                return noErr
            }, 1, &spec, nil, nil)
            installed = true
        }
        unregister(id)
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(UInt32(key), UInt32(mods), EventHotKeyID(signature: OSType(0x4D694D6E), id: id),
                                         GetApplicationEventTarget(), 0, &ref)
        refs[id] = ref
        handlers[id] = fn
        return status
    }

    static func unregister(_ id: UInt32) {
        if let r = refs.removeValue(forKey: id) { UnregisterEventHotKey(r) }
        handlers[id] = nil
    }
}

// MARK: - Accessibility helpers

private func ax<T>(_ e: AXUIElement, _ attr: String) -> T? {
    var v: CFTypeRef?
    return AXUIElementCopyAttributeValue(e, attr as CFString, &v) == .success ? v as? T : nil
}

// MARK: - Gestor de ventanas

enum WindowManager {
    // Rects are in AX coordinates (top-left origin).
    static let layouts: [(UInt32, Int, (CGRect) -> CGRect)] = [
        (1, kVK_LeftArrow, { CGRect(x: $0.minX, y: $0.minY, width: $0.width / 2, height: $0.height) }),
        (2, kVK_RightArrow, { CGRect(x: $0.midX, y: $0.minY, width: $0.width / 2, height: $0.height) }),
        (3, kVK_UpArrow, { $0 }),
        (4, kVK_DownArrow, { $0.insetBy(dx: $0.width * 0.2, dy: $0.height * 0.15) }),
    ]

    static func enable(_ on: Bool) {
        for (id, key, layout) in layouts {
            if on { Hotkeys.register(id, key, controlKey | optionKey) { snap(layout) } } else { Hotkeys.unregister(id) }
        }
    }

    /// Cocoa visibleFrame (bottom-left origin) → AX rect (top-left origin of the primary screen).
    static func axRect(visibleFrame vf: CGRect, primaryHeight: CGFloat) -> CGRect {
        CGRect(x: vf.minX, y: primaryHeight - vf.maxY, width: vf.width, height: vf.height)
    }

    private static func snap(_ layout: (CGRect) -> CGRect) {
        guard let app = NSWorkspace.shared.frontmostApplication,
              let w: AXUIElement = ax(AXUIElementCreateApplication(app.processIdentifier), kAXFocusedWindowAttribute)
        else { return requestAccessibility() }

        var pos = CGPoint.zero
        if let v: AXValue = ax(w, kAXPositionAttribute) { AXValueGetValue(v, .cgPoint, &pos) }
        let primaryH = NSScreen.screens[0].frame.height
        let screen = NSScreen.screens.first { $0.frame.contains(CGPoint(x: pos.x + 1, y: primaryH - pos.y - 1)) } ?? NSScreen.main!
        let r = layout(axRect(visibleFrame: screen.visibleFrame, primaryHeight: primaryH))

        var origin = r.origin, size = r.size
        let p = AXValueCreate(.cgPoint, &origin)!, s = AXValueCreate(.cgSize, &size)!
        // position → size → position: some apps clamp size against the old position.
        AXUIElementSetAttributeValue(w, kAXPositionAttribute as CFString, p)
        AXUIElementSetAttributeValue(w, kAXSizeAttribute as CFString, s)
        AXUIElementSetAttributeValue(w, kAXPositionAttribute as CFString, p)
    }
}

// MARK: - Alt-Tab

final class AltTab: ObservableObject {
    static let shared = AltTab()

    struct Win { let el: AXUIElement; let app: NSRunningApplication; let title: String }

    @Published var wins: [Win] = []
    @Published var sel = 0
    private var panel: NSPanel?
    private var monitors: [Any] = []

    func enable(_ on: Bool) {
        monitors.forEach(NSEvent.removeMonitor); monitors = []
        guard on else { Hotkeys.unregister(10); Hotkeys.unregister(11); return }
        Hotkeys.register(10, kVK_Tab, optionKey) { [unowned self] in step(1) }
        Hotkeys.register(11, kVK_Tab, optionKey | shiftKey) { [unowned self] in step(-1) }
        monitors = [
            NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { [unowned self] in flags($0) } as Any,
            NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [unowned self] in flags($0); return $0 } as Any,
        ]
    }

    private func step(_ d: Int) {
        if panel?.isVisible != true {
            wins = Self.listWindows()
            guard !wins.isEmpty else { return }
            sel = 0
            show()
        }
        sel = (sel + d + wins.count) % wins.count
    }

    private func flags(_ e: NSEvent) {
        if panel?.isVisible == true, !e.modifierFlags.contains(.option) { commit() }
    }

    private func commit() {
        panel?.orderOut(nil)
        guard wins.indices.contains(sel) else { return }
        let w = wins[sel]
        AXUIElementSetAttributeValue(w.el, kAXMainAttribute as CFString, kCFBooleanTrue)
        AXUIElementPerformAction(w.el, kAXRaiseAction as CFString)
        w.app.activate()
    }

    private func show() {
        if panel == nil {
            let p = NSPanel(contentRect: .zero, styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
            p.level = .popUpMenu
            p.backgroundColor = .clear
            p.isOpaque = false
            p.hasShadow = true
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            p.contentView = NSHostingView(rootView: AltTabView())
            panel = p
        }
        guard let p = panel, let host = p.contentView else { return }
        host.layoutSubtreeIfNeeded()
        p.setContentSize(host.fittingSize)
        if let sf = NSScreen.main?.frame {
            p.setFrameOrigin(NSPoint(x: sf.midX - p.frame.width / 2, y: sf.midY - p.frame.height / 2))
        }
        p.orderFrontRegardless()
    }

    // ponytail: orders apps by front-to-back z-order, windows inside an app by AX order.
    // No thumbnails (would need Screen Recording permission); windows on other Spaces aren't listed.
    static func listWindows() -> [Win] {
        let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        var order: [pid_t] = []
        for i in info where (i[kCGWindowLayer as String] as? Int) == 0 {
            if let p = i[kCGWindowOwnerPID as String] as? pid_t, !order.contains(p) { order.append(p) }
        }
        // The frontmost app always goes first, so the first Tab lands on "the other window" even if some other
        // app's window sits above it in the global z-order (floating/overlay windows, other displays).
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let rank = { (a: NSRunningApplication) in a.processIdentifier == front ? -1 : order.firstIndex(of: a.processIdentifier) ?? Int.max }
        return NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular }
            .sorted { rank($0) < rank($1) }
            .flatMap { app -> [Win] in
                let list: [AXUIElement] = ax(AXUIElementCreateApplication(app.processIdentifier), kAXWindowsAttribute) ?? []
                return list.compactMap { w in
                    guard (ax(w, kAXSubroleAttribute) as String?) == kAXStandardWindowSubrole else { return nil }
                    let t: String = ax(w, kAXTitleAttribute) ?? ""
                    return Win(el: w, app: app, title: t.isEmpty ? (app.localizedName ?? "") : t)
                }
            }
    }
}

struct AltTabView: View {
    @ObservedObject var m = AltTab.shared

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.fixed(120)), count: max(1, min(m.wins.count, 7))), spacing: 8) {
            ForEach(m.wins.indices, id: \.self) { i in
                VStack(spacing: 6) {
                    Image(nsImage: m.wins[i].app.icon ?? NSImage()).resizable().frame(width: 64, height: 64)
                    Text(m.wins[i].title).font(.caption).lineLimit(1)
                }
                .frame(width: 112)
                .padding(.vertical, 8)
                .background(i == m.sel ? Color.accentColor.opacity(0.35) : .clear, in: RoundedRectangle(cornerRadius: 10))
            }
        }
        .padding(14)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
    }
}

// MARK: - Limpiar teclado

enum KeyboardCleaner {
    private static var tap: CFMachPort?

    /// Returns false if the tap couldn't be created (missing Accessibility permission); the caller asks for it.
    static func enable(_ on: Bool) -> Bool {
        if let t = tap { CGEvent.tapEnable(tap: t, enable: false); CFMachPortInvalidate(t); tap = nil }
        guard on else { return true }
        let types: [CGEventType] = [.keyDown, .keyUp, .flagsChanged]
        let mask = types.reduce(CGEventMask(1 << 14)) { $0 | CGEventMask(1 << $1.rawValue) } // 14 = system-defined (media/brightness keys)
        guard let t = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                        eventsOfInterest: mask, callback: { _, type, ev, _ in
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                if let t = KeyboardCleaner.tap { CGEvent.tapEnable(tap: t, enable: true) }
                return Unmanaged.passUnretained(ev)
            }
            return nil // swallow the key
        }, userInfo: nil) else { return false }
        CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, t, 0), .commonModes)
        tap = t
        return true
    }
}

// MARK: - Portapapeles

// Text or an image. An image is the name of a PNG in the images folder next to the history file (named by its SHA256).
struct ClipItem: Codable, Hashable {
    var text: String?
    var image: String?

    func matches(_ q: String) -> Bool {
        q.isEmpty || (text?.localizedCaseInsensitiveContains(q) ?? "imagen".localizedCaseInsensitiveContains(q))
    }
}

final class Clipboard: ObservableObject {
    static let shared = Clipboard()
    static let maxImageBytes = 25 << 20
    @Published var items: [ClipItem] = []
    private var timer: Timer?
    private let pb: NSPasteboard
    private var last: Int
    private let file: URL
    private let imagesDir: URL
    private let thumbs = NSCache<NSString, NSImage>()

    static var defaultFile: URL {
        let d = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("MiMenu")
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d.appendingPathComponent("clipboard.json")
    }

    init(pasteboard: NSPasteboard = .general, file: URL = Clipboard.defaultFile) {
        pb = pasteboard
        last = pasteboard.changeCount
        self.file = file
        imagesDir = file.deletingLastPathComponent().appendingPathComponent("images")
        let data = try? Data(contentsOf: file)
        // Old history files were a plain [String]: keep them as text items.
        items = data.flatMap { try? JSONDecoder().decode([ClipItem].self, from: $0) }
            ?? data.flatMap { try? JSONDecoder().decode([String].self, from: $0) }?.map { ClipItem(text: $0) } ?? []
    }

    func enable(_ on: Bool) {
        timer?.invalidate(); timer = nil
        guard on else { Hotkeys.unregister(20); return }
        last = pb.changeCount // whatever was copied while the history was off is never recorded
        timer = .scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in self?.poll() }
        Hotkeys.register(20, kVK_ANSI_V, cmdKey | shiftKey) { ClipboardPanel.shared.show() }
    }

    // ponytail: unlimited, whole JSON rewritten per copy. Fine up to tens of thousands
    // of entries; switch to SQLite if it ever lags. Image files are never pruned except by clear().
    func poll() {
        guard pb.changeCount != last else { return }
        last = pb.changeCount
        // Password managers mark secrets as concealed/transient: never store them.
        let skip = ["org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType"].map { NSPasteboard.PasteboardType($0) }
        if pb.types?.contains(where: skip.contains) == true { return }
        if let s = pb.string(forType: .string), !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            insert(ClipItem(text: s))
        } else if let png = pasteboardPNG(), png.count <= Self.maxImageBytes {
            addImage(png)
        }
    }

    private func pasteboardPNG() -> Data? {
        if let d = pb.data(forType: .png) { return d }
        return pb.data(forType: .tiff).flatMap { NSBitmapImageRep(data: $0) }?.representation(using: .png, properties: [:])
    }

    private func insert(_ item: ClipItem) {
        items.removeAll { $0 == item }
        items.insert(item, at: 0)
        save()
    }

    /// Stores a PNG (deduped by hash) and puts it at the top. Nil if the data isn't an image or can't be written.
    @discardableResult
    func addImage(_ png: Data) -> ClipItem? {
        guard let src = CGImageSourceCreateWithData(png as CFData, nil), CGImageSourceGetCount(src) > 0 else { return nil }
        let name = SHA256.hash(data: png).map { String(format: "%02x", $0) }.joined() + ".png"
        let url = imageURL(name)
        if !FileManager.default.fileExists(atPath: url.path) {
            try? FileManager.default.createDirectory(at: imagesDir, withIntermediateDirectories: true)
            do { try png.write(to: url, options: .atomic) } catch { return nil }
        }
        let item = ClipItem(image: name)
        insert(item)
        return item
    }

    func imageURL(_ name: String) -> URL { imagesDir.appendingPathComponent(name) }

    /// Downsampled copy for lists (cached); nil if the file is gone.
    func thumbnail(_ name: String) -> NSImage? {
        if let t = thumbs.object(forKey: name as NSString) { return t }
        guard let src = CGImageSourceCreateWithURL(imageURL(name) as CFURL, nil),
              let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                                                    kCGImageSourceCreateThumbnailWithTransform: true,
                                                                    kCGImageSourceThumbnailMaxPixelSize: 600] as CFDictionary) else { return nil }
        let t = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
        thumbs.setObject(t, forKey: name as NSString)
        return t
    }

    func copy(_ item: ClipItem) {
        if let s = item.text {
            pb.clearContents()
            pb.setString(s, forType: .string)
        } else if let name = item.image, let png = try? Data(contentsOf: imageURL(name)) {
            pb.clearContents()
            pb.setData(png, forType: .png) // same bytes as the stored file, so the next poll dedupes it
            if let tiff = NSBitmapImageRep(data: png)?.tiffRepresentation { pb.setData(tiff, forType: .tiff) }
        }
    }

    // ponytail: /tmp so nothing piles up: macOS empties it on restart and drops files untouched for 3 days.
    static let filesDir = URL(fileURLWithPath: "/tmp/mimenu")

    /// Writes the text to a new .txt/.md file and copies the file's path, so a long text can be handed
    /// to Claude as "read this file". Returns the file, or nil if it can't be written.
    @discardableResult
    func saveAsFile(_ text: String, ext: String, dir: URL = Clipboard.filesDir) -> URL? {
        let f = DateFormatter(); f.dateFormat = "yyyyMMdd-HHmmss-SSS"
        let url = dir.appendingPathComponent("texto-\(f.string(from: Date())).\(ext)")
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try text.write(to: url, atomically: true, encoding: .utf8)
        } catch { return nil }
        pb.clearContents()
        pb.setString(url.path, forType: .string)
        return url
    }

    func clear() {
        items.compactMap(\.image).forEach { try? FileManager.default.removeItem(at: imageURL($0)) }
        items = []
        save()
    }

    private func save() { try? JSONEncoder().encode(items).write(to: file, options: [.atomic, .completeFileProtection]) }
}

final class ClipboardPanel {
    static let shared = ClipboardPanel()
    private var panel: NSPanel?
    private var prev: NSRunningApplication?

    func show() {
        prev = NSWorkspace.shared.frontmostApplication
        if panel == nil {
            let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 440, height: 500),
                            styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
            p.title = "Portapapeles"
            p.level = .floating
            p.isReleasedWhenClosed = false
            p.contentView = NSHostingView(rootView: ClipboardView())
            panel = p
        }
        panel?.center()
        NSApp.activate(ignoringOtherApps: true)
        panel?.makeKeyAndOrderFront(nil)
    }

    /// Copies, returns to the previous app and pastes there.
    func pick(_ item: ClipItem) {
        Clipboard.shared.copy(item)
        panel?.close()
        prev?.activate()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            let src = CGEventSource(stateID: .hidSystemState)
            for down in [true, false] {
                let e = CGEvent(keyboardEventSource: src, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: down)
                e?.flags = .maskCommand
                e?.post(tap: .cghidEventTap)
            }
        }
    }
}

// One history row, shared by the menu panel (compact, boxed) and the history window.
// Image rows show pencil/copy buttons on hover; they stay in the accessibility tree at all times.
struct ClipRow: View {
    @ObservedObject var clip = Clipboard.shared
    let item: ClipItem
    let compact: Bool
    let pick: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: pick) {
            Group {
                if let name = item.image {
                    Group {
                        if let t = clip.thumbnail(name) { Image(nsImage: t).resizable().scaledToFit() } else { Image(systemName: "photo") }
                    }
                    .frame(height: compact ? 44 : 90)
                } else {
                    Text(item.text ?? "").lineLimit(compact ? 1 : 2)
                }
            }
            .font(compact ? .caption : .body)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, compact ? 8 : 0).padding(.vertical, compact ? 5 : 0)
            .background(.quaternary.opacity(compact ? 1 : 0), in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(item.image == nil ? (item.text ?? "") : "Imagen")
        .accessibilityValue(item.text ?? "Imagen")
        .overlay(alignment: .trailing) {
            if item.image != nil {
                HStack(spacing: 4) {
                    iconButton("pencil", "Editar imagen") { ImageEditor.show(item) }
                    iconButton("doc.on.doc", "Copiar imagen") { clip.copy(item) }
                }
                .padding(.trailing, 4).opacity(hover ? 1 : 0)
            } else if let text = item.text {
                HStack(spacing: 4) {
                    fileButton("txt", "Guardar como .txt") { clip.saveAsFile(text, ext: "txt") }
                    fileButton("md", "Guardar como .md") { clip.saveAsFile(text, ext: "md") }
                }
                .padding(.trailing, 4).opacity(hover ? 1 : 0)
            }
        }
        .onHover { hover = $0 }
    }

    private func iconButton(_ symbol: String, _ id: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).padding(5).background(.regularMaterial, in: Circle())
        }
        .buttonStyle(.plain).help(id).accessibilityLabel(id).accessibilityIdentifier(id)
    }

    private func fileButton(_ ext: String, _ id: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(ext, systemImage: "doc.text").font(.caption2.weight(.medium))
                .padding(.horizontal, 6).padding(.vertical, 3).background(.regularMaterial, in: Capsule())
        }
        .buttonStyle(.plain).help(id + " y copiar la ruta").accessibilityLabel(id).accessibilityIdentifier(id)
    }
}

struct ClipboardView: View {
    @ObservedObject var clip = Clipboard.shared
    @State var q = ""

    var body: some View {
        VStack(spacing: 8) {
            TextField("Buscar", text: $q).textFieldStyle(.roundedBorder)
            List(Array(clip.items.filter { $0.matches(q) }.prefix(500)), id: \.self) { item in
                ClipRow(item: item, compact: false) { ClipboardPanel.shared.pick(item) }
            }
            HStack {
                Text("\(clip.items.count) elementos").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Borrar historial") { clip.clear() }
            }
        }
        .padding(12)
    }
}

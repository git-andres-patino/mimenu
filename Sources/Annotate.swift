import SwiftUI

// MARK: - Anotaciones

// One mark on an image. Coordinates are image pixels, origin top-left, so the editor preview
// (SwiftUI Canvas) and the final render (Core Graphics) share the same geometry.
struct Annotation {
    enum Tool: String, CaseIterable {
        case pen = "Lápiz", highlighter = "Resaltador", rect = "Rectángulo", arrow = "Flecha", text = "Texto"

        var icon: String {
            switch self {
            case .pen: "pencil.tip"
            case .highlighter: "highlighter"
            case .rect: "rectangle"
            case .arrow: "arrow.up.right"
            case .text: "textformat"
            }
        }
    }

    enum Ink: String, CaseIterable {
        case rojo = "Rojo", amarillo = "Amarillo", verde = "Verde", azul = "Azul", negro = "Negro", blanco = "Blanco"

        var ns: NSColor {
            switch self {
            case .rojo: NSColor(deviceRed: 0.95, green: 0.15, blue: 0.15, alpha: 1)
            case .amarillo: NSColor(deviceRed: 1, green: 0.9, blue: 0, alpha: 1)
            case .verde: NSColor(deviceRed: 0.15, green: 0.7, blue: 0.25, alpha: 1)
            case .azul: NSColor(deviceRed: 0.1, green: 0.35, blue: 0.95, alpha: 1)
            case .negro: NSColor(deviceRed: 0, green: 0, blue: 0, alpha: 1)
            case .blanco: NSColor(deviceRed: 1, green: 1, blue: 1, alpha: 1)
            }
        }
    }

    var tool: Tool
    var ink: Ink
    var width: CGFloat      // stroke width in pixels; for text the font size is 6x this
    var points: [CGPoint]   // pen/highlighter: the path; rect/arrow: [start, end]; text: [top-left]
    var text = ""

    var alpha: CGFloat { tool == .highlighter ? 0.35 : 1 }
    var fontSize: CGFloat { width * 6 }
    var style: StrokeStyle {
        StrokeStyle(lineWidth: width, lineCap: tool == .highlighter ? .butt : .round, lineJoin: tool == .rect ? .miter : .round)
    }

    var path: Path {
        guard let a = points.first, let b = points.last else { return Path() }
        switch tool {
        case .pen, .highlighter:
            return Path { p in p.move(to: a); p.addLine(to: a); points.forEach { p.addLine(to: $0) } } // a lone click is a dot
        case .rect:
            return Path(CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y)))
        case .arrow:
            let ang = atan2(b.y - a.y, b.x - a.x), len = max(10, width * 4)
            return Path { p in
                p.move(to: a); p.addLine(to: b)
                for d in [-0.45, 0.45] { p.move(to: b); p.addLine(to: CGPoint(x: b.x - len * cos(ang + d), y: b.y - len * sin(ang + d))) }
            }
        case .text:
            return Path()
        }
    }

    /// Draws into a top-left-origin context; for text, NSGraphicsContext.current must be the flipped one for it.
    func draw(_ ctx: CGContext) {
        if tool == .text, let p = points.first {
            (text as NSString).draw(at: p, withAttributes: [.font: NSFont.systemFont(ofSize: fontSize), .foregroundColor: ink.ns])
            return
        }
        ctx.saveGState()
        ctx.setStrokeColor(ink.ns.withAlphaComponent(alpha).cgColor)
        ctx.setLineWidth(style.lineWidth); ctx.setLineCap(style.lineCap); ctx.setLineJoin(style.lineJoin)
        ctx.addPath(path.cgPath)
        ctx.strokePath()
        ctx.restoreGState()
    }

    /// Paints the annotations over `base` at its real pixel size, in the base's own colour space (colours don't shift).
    static func render(base: NSImage, annotations: [Annotation]) -> NSImage {
        guard let cg = base.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return base }
        func context(_ space: CGColorSpace) -> CGContext? {
            CGContext(data: nil, width: cg.width, height: cg.height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        }
        guard let ctx = cg.colorSpace.flatMap(context) ?? context(CGColorSpace(name: CGColorSpace.sRGB)!) else { return base }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
        ctx.translateBy(x: 0, y: CGFloat(cg.height)); ctx.scaleBy(x: 1, y: -1)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        annotations.forEach { $0.draw(ctx) }
        NSGraphicsContext.restoreGraphicsState()
        let out = NSImage(size: NSSize(width: cg.width, height: cg.height))
        if let img = ctx.makeImage() { out.addRepresentation(NSBitmapImageRep(cgImage: img)) }
        return out
    }
}

extension NSImage {
    var png: Data? {
        (representations.first as? NSBitmapImageRep ?? tiffRepresentation.flatMap { NSBitmapImageRep(data: $0) })?
            .representation(using: .png, properties: [:])
    }
}

// MARK: - Editor

enum ImageEditor {
    private static var window: NSWindow?

    static func show(_ item: ClipItem, clip: Clipboard = .shared) {
        guard let name = item.image, let base = NSImage(contentsOf: clip.imageURL(name)),
              let cg = base.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
        window?.close()
        let px = CGSize(width: cg.width, height: cg.height)
        let toolbar = AnnotateView.toolbarHeight
        let vis = (NSScreen.main ?? NSScreen.screens[0]).visibleFrame
        let s = min(1, vis.width * 0.8 / px.width, (vis.height * 0.8 - toolbar) / px.height)
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: max(780, px.width * s), height: px.height * s + toolbar),
                         styleMask: [.titled, .closable], backing: .buffered, defer: false)
        w.title = "Editar imagen"
        w.level = .floating
        w.isReleasedWhenClosed = false
        w.contentView = NSHostingView(rootView: AnnotateView(base: base, px: px, save: { img in
            // Saved as a new history item (the original stays) and put on the clipboard.
            if let png = img.png, let saved = clip.addImage(png) { clip.copy(saved) }
            w.close()
        }, cancel: { w.close() }))
        w.center()
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
        window = w
    }
}

struct AnnotateView: View {
    static let toolbarHeight: CGFloat = 53
    let base: NSImage
    let px: CGSize
    let save: (NSImage) -> Void
    let cancel: () -> Void
    @State private var tool = Annotation.Tool.pen
    @State private var ink = Annotation.Ink.rojo
    @State private var thick = 1
    @State private var anns: [Annotation] = []
    @State private var cur: Annotation?
    @State private var textAt: CGPoint?
    @State private var text = ""
    @FocusState private var focus: Bool

    // Stroke widths scale with the image so marks stay visible on large screenshots.
    private var lineWidth: CGFloat { [2, 4, 8][thick] * max(1, max(px.width, px.height) / 800) * (tool == .highlighter ? 4 : 1) }

    var body: some View {
        VStack(spacing: 0) {
            toolbar.padding(.horizontal, 12).frame(height: Self.toolbarHeight - 1)
            Divider()
            GeometryReader { geo in
                let s = min(1, geo.size.width / px.width, geo.size.height / px.height)
                canvas(s)
                    .frame(width: px.width * s, height: px.height * s)
                    .frame(width: geo.size.width, height: geo.size.height)
            }
        }
        .onChange(of: tool) { _, _ in commitText() }
    }

    private var toolbar: some View {
        HStack(spacing: 6) {
            ForEach(Annotation.Tool.allCases, id: \.self) { t in
                chip(t.rawValue, tool == t, { tool = t }) { Image(systemName: t.icon) }
            }
            Divider().frame(height: 20)
            ForEach(Annotation.Ink.allCases, id: \.self) { c in
                chip(c.rawValue, ink == c, { ink = c }) {
                    Circle().fill(Color(nsColor: c.ns)).overlay(Circle().stroke(.secondary, lineWidth: 1)).frame(width: 16, height: 16)
                }
            }
            Divider().frame(height: 20)
            ForEach(0..<3, id: \.self) { i in
                chip(["Fino", "Medio", "Grueso"][i], thick == i, { thick = i }) {
                    Capsule().frame(width: 16, height: [2, 4, 7][i])
                }
            }
            Spacer()
            Button("Deshacer") {
                if textAt != nil { textAt = nil; text = "" } else { anns.removeLast() }
            }
            .keyboardShortcut("z").disabled(anns.isEmpty && textAt == nil).accessibilityIdentifier("Deshacer")
            Button("Cancelar", action: cancel).keyboardShortcut(.cancelAction).accessibilityIdentifier("Cancelar")
            Button("Guardar") { commitText(); save(Annotation.render(base: base, annotations: anns)) }
                .keyboardShortcut("s").accessibilityIdentifier("Guardar")
        }
    }

    private func chip<C: View>(_ id: String, _ on: Bool, _ action: @escaping () -> Void, @ViewBuilder _ label: () -> C) -> some View {
        Button(action: action) {
            label().frame(width: 28, height: 28)
                .background(on ? Color.accentColor.opacity(0.3) : .clear, in: RoundedRectangle(cornerRadius: 6))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(id).accessibilityLabel(id).accessibilityIdentifier(id)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func canvas(_ s: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            Image(nsImage: base).resizable()
            Canvas { ctx, _ in
                ctx.scaleBy(x: s, y: s)
                for a in anns + (cur.map { [$0] } ?? []) {
                    let color = Color(nsColor: a.ink.ns)
                    if a.tool == .text, let p = a.points.first {
                        ctx.draw(Text(a.text).font(.system(size: a.fontSize)).foregroundStyle(color), at: p, anchor: .topLeading)
                    } else {
                        ctx.stroke(a.path, with: .color(color.opacity(a.alpha)), style: a.style)
                    }
                }
            }
            .accessibilityLabel("Lienzo").accessibilityIdentifier("Lienzo")
            if let p = textAt {
                TextField("", text: $text)
                    .textFieldStyle(.plain)
                    .font(.system(size: lineWidth * 6 * s))
                    .foregroundStyle(Color(nsColor: ink.ns))
                    .focused($focus)
                    .onAppear { DispatchQueue.main.async { focus = true } }
                    .onSubmit(commitText)
                    .frame(width: 240)
                    .background(.black.opacity(0.1))
                    .offset(x: p.x * s, y: p.y * s)
            }
        }
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { v in
                guard tool != .text else { return }
                let p = CGPoint(x: v.location.x / s, y: v.location.y / s)
                if cur == nil {
                    commitText()
                    cur = Annotation(tool: tool, ink: ink, width: lineWidth, points: [CGPoint(x: v.startLocation.x / s, y: v.startLocation.y / s)])
                }
                if tool == .pen || tool == .highlighter { cur?.points.append(p) } else if let a = cur?.points.first { cur?.points = [a, p] }
            }
            .onEnded { v in
                if tool == .text {
                    commitText()
                    textAt = CGPoint(x: v.location.x / s, y: v.location.y / s)
                } else if let a = cur {
                    // A rectangle/arrow that was only clicked has no size: drop it.
                    if (tool == .pen || tool == .highlighter) || hypot(v.translation.width, v.translation.height) >= 3 { anns.append(a) }
                    cur = nil
                }
            })
    }

    private func commitText() {
        if let p = textAt, !text.isEmpty { anns.append(Annotation(tool: .text, ink: ink, width: lineWidth, points: [p], text: text)) }
        textAt = nil
        text = ""
    }
}

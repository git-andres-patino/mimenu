import SwiftUI
import ServiceManagement

@main
struct MiMenuApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @StateObject var f = Features.shared

    var body: some Scene {
        MenuBarExtra {
            PanelView().environmentObject(f)
        } label: {
            Image(nsImage: MenuIcon.image)
        }
        .menuBarExtraStyle(.window)

        Window("Preferencias", id: "prefs") { PrefsView() }
            .windowResizability(.contentSize)
            .defaultLaunchBehavior(.suppressed)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ n: Notification) {
        // Self-test mode: runs the checks and exits before any hotkey, timer or permission prompt starts.
        if CommandLine.arguments.contains("--selftest") { SelfTest.run() }
        Features.shared.applyAll()
    }
}

func requestAccessibility() {
    AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue(): true] as CFDictionary)
}

func pref(_ k: String, _ def: Bool, _ d: UserDefaults = .standard) -> Bool { d.object(forKey: k) as? Bool ?? def }
private func save(_ k: String, _ v: Any) { UserDefaults.standard.set(v, forKey: k) }

final class Features: ObservableObject {
    static let shared = Features()

    @Published var monitoring = pref("monitoring", true) { didSet { save("monitoring", monitoring); Stats.shared.run(monitoring) } }
    @Published var windows = pref("windows", true) { didSet { save("windows", windows); WindowManager.enable(windows) } }
    @Published var altTab = pref("altTab", true) { didSet { save("altTab", altTab); AltTab.shared.enable(altTab) } }
    @Published var clipboard = pref("clipboard", true) { didSet { save("clipboard", clipboard); Clipboard.shared.enable(clipboard) } }
    // ponytail: not persisted on purpose, nobody wants to boot with the keyboard locked
    @Published var keyboardClean = false { didSet { if !KeyboardCleaner.enable(keyboardClean) { requestAccessibility(); keyboardClean = false } } }
    @Published var noSleep = pref("noSleep", false) { didSet { save("noSleep", noSleep); NoSleep.enable(noSleep) } }
    @Published var brightness = UserDefaults.standard.object(forKey: "brightness") as? Double ?? 1 {
        didSet { save("brightness", brightness); Brightness.set(brightness) }
    }

    func applyAll() {
        if windows || altTab || clipboard { requestAccessibility() }
        Stats.shared.run(monitoring)
        WindowManager.enable(windows)
        AltTab.shared.enable(altTab)
        Clipboard.shared.enable(clipboard)
        NoSleep.enable(noSleep)
        if brightness < 1 { Brightness.set(brightness) }
    }
}

// MARK: - Panel

struct PanelView: View {
    @EnvironmentObject var f: Features
    @ObservedObject var stats = Stats.shared
    @ObservedObject var clip = Clipboard.shared
    @Environment(\.openWindow) var openWindow
    @State var purging = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Ring(label: "CPU", value: stats.cpu)
                Ring(label: "Memoria", value: stats.mem)
                Ring(label: "Disco", value: stats.disk)
            }
            .padding(.bottom, 12)
            Divider()

            VStack(spacing: 6) {
                row("Monitoreo", "waveform.path.ecg", $f.monitoring)
                row("Gestor de ventanas", "rectangle.split.2x1", $f.windows)
                row("Alt-Tab", "rectangle.stack", $f.altTab)
                row("Historial portapapeles", "doc.on.clipboard", $f.clipboard)
                row("Limpiar teclado", "keyboard", $f.keyboardClean)
                row("No dormir", "cup.and.saucer", $f.noSleep)
            }
            .padding(.vertical, 10)
            Divider()

            if f.clipboard {
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text("Portapapeles reciente").font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Button("Ver todo ⌘⇧V") { ClipboardPanel.shared.show() }
                            .buttonStyle(.link).font(.caption)
                            .accessibilityIdentifier("Ver todo")
                    }
                    ForEach(clip.items.prefix(3), id: \.self) { item in
                        ClipRow(item: item, compact: true) { clip.copy(item) }
                    }
                    if clip.items.isEmpty { Text("Copia algo y aparecerá aquí").font(.caption).foregroundStyle(.tertiary) }
                }
                .padding(.vertical, 10)
                Divider()
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Brillo monitor externo").font(.caption).foregroundStyle(.secondary)
                HStack {
                    Image(systemName: "moon")
                    Slider(value: $f.brightness, in: 0.1...1).accessibilityLabel("Brillo monitor externo")
                    Image(systemName: "sun.max")
                }
                .foregroundStyle(.secondary)
            }
            .padding(.vertical, 10)
            Divider()

            VStack(spacing: 8) {
                HStack(spacing: 8) {
                    Button {
                        purging = true
                        MemoryCleaner.run { purging = false }
                    } label: {
                        HStack(spacing: 4) {
                            if purging { ProgressView().controlSize(.small) } else { Image(systemName: "memorychip") }
                            Text(purging ? "Liberando…" : "Liberar memoria")
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .disabled(purging).accessibilityIdentifier("Liberar memoria")
                    Button { DiskCleaner.run() } label: {
                        Label("Limpiar disco", systemImage: "trash").frame(maxWidth: .infinity)
                    }.accessibilityIdentifier("Limpiar disco")
                }
                HStack {
                    Button {
                        openWindow(id: "prefs")
                        NSApp.activate(ignoringOtherApps: true)
                    } label: { Label("Preferencias", systemImage: "gearshape") }.accessibilityIdentifier("Preferencias")
                    Spacer()
                    Button { NSApp.terminate(nil) } label: { Image(systemName: "power") }
                        .help("Salir").accessibilityIdentifier("Salir")
                }
            }
            .padding(.top, 12)
        }
        .padding(16)
        .frame(width: 330)
    }

    func row(_ title: String, _ icon: String, _ b: Binding<Bool>) -> some View {
        HStack {
            Label(title, systemImage: icon)
            Spacer()
            Toggle("", isOn: b).labelsHidden().toggleStyle(.switch).controlSize(.small).accessibilityIdentifier(title)
        }
    }
}

struct Ring: View {
    let label: String
    let value: Double?

    var color: Color {
        guard let v = value else { return .gray }
        return v < 0.6 ? .green : v < 0.85 ? .orange : .red
    }

    var body: some View {
        VStack(spacing: 4) {
            ZStack {
                Circle().stroke(Color.secondary.opacity(0.25), lineWidth: 6)
                Circle().trim(from: 0, to: value ?? 0)
                    .stroke(color, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Text(value.map { "\(Int($0 * 100))%" } ?? "–")
                    .font(.system(size: 13, weight: .medium)).monospacedDigit()
            }
            .frame(width: 62, height: 62)
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }
}

// MARK: - Menu bar icon

// Three dots over a "switch off" toggle: dark pill with the knob on the left. Template = monochrome.
// The knob is a hole in the pill (even-odd), not a clear blend, so it also works when drawn straight onto the menu bar.
enum MenuIcon {
    static let size = NSSize(width: 20, height: 16)
    static let image: NSImage = {
        let img = NSImage(size: size, flipped: true) { _ in
            NSColor.black.setFill()
            for x in [4.0, 10.0, 16.0] { NSBezierPath(ovalIn: NSRect(x: x - 2.25, y: 0.75, width: 4.5, height: 4.5)).fill() }
            let pill = NSBezierPath(roundedRect: NSRect(x: 1, y: 8, width: 18, height: 7), xRadius: 3.5, yRadius: 3.5)
            pill.append(NSBezierPath(ovalIn: NSRect(x: 2.25, y: 9.25, width: 4.5, height: 4.5)))
            pill.windingRule = .evenOdd
            pill.fill()
            return true
        }
        img.isTemplate = true
        return img
    }()
}

// MARK: - Preferencias

struct PrefsView: View {
    @State var login = SMAppService.mainApp.status == .enabled

    var body: some View {
        Form {
            Toggle("Abrir al iniciar sesión", isOn: $login)
                .onChange(of: login) { _, on in
                    try? on ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister()
                    login = SMAppService.mainApp.status == .enabled
                }
            Section("Permisos") {
                Text(AXIsProcessTrusted() ? "Accesibilidad: concedido" : "Accesibilidad: falta el permiso")
                Button("Abrir ajustes de Accesibilidad") {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
                }
            }
            Section("Atajos") {
                LabeledContent("Mitad izquierda / derecha", value: "⌃⌥ ← / →")
                LabeledContent("Maximizar", value: "⌃⌥ ↑")
                LabeledContent("Centrar", value: "⌃⌥ ↓")
                LabeledContent("Cambiar ventana", value: "⌥ Tab  (⌥⇧ Tab atrás)")
                LabeledContent("Historial portapapeles", value: "⌘⇧ V")
            }
        }
        .formStyle(.grouped)
        .frame(width: 420)
    }
}

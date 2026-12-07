import AppKit
import IOKit.pwr_mgt

// MARK: - CPU / memoria / disco

final class Stats: ObservableObject {
    static let shared = Stats()
    @Published var cpu: Double?
    @Published var mem: Double?
    @Published var disk: Double?
    private var timer: Timer?
    private var prev: [UInt32] = [0, 0, 0, 0]

    func run(_ on: Bool) {
        timer?.invalidate(); timer = nil
        guard on else { cpu = nil; mem = nil; disk = nil; return }
        tick()
        timer = .scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in self?.tick() }
    }

    // Re-reads everything now, but only while monitoring is on (otherwise the rings stay empty).
    func refresh() { if timer != nil { tick() } }

    private func tick() {
        cpu = Self.cpuLoad(&prev)
        mem = Self.memoryUsed()
        disk = Self.diskUsed()
    }

    static func cpuLoad(_ prev: inout [UInt32]) -> Double {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.size / MemoryLayout<integer_t>.size)
        _ = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count) }
        }
        let t = [info.cpu_ticks.0, info.cpu_ticks.1, info.cpu_ticks.2, info.cpu_ticks.3] // user, system, idle, nice
        let d = zip(t, prev).map { Double($0 &- $1) }
        prev = t
        let total = d.reduce(0, +)
        return total > 0 ? 1 - d[2] / total : 0
    }

    // Same formula as Activity Monitor's "Memory Used": app + wired + compressed.
    static func memoryUsed() -> Double {
        var s = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        _ = withUnsafeMutablePointer(to: &s) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count) }
        }
        let pages = Double(s.internal_page_count) - Double(s.purgeable_count) + Double(s.wire_count) + Double(s.compressor_page_count)
        return min(1, pages * Double(vm_kernel_page_size) / Double(ProcessInfo.processInfo.physicalMemory))
    }

    static func diskUsed() -> Double? {
        let v = try? URL(fileURLWithPath: "/").resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey])
        guard let total = v?.volumeTotalCapacity, let free = v?.volumeAvailableCapacityForImportantUsage, total > 0 else { return nil }
        return 1 - Double(free) / Double(total)
    }
}

// MARK: - No dormir

enum NoSleep {
    private static var id: IOPMAssertionID = 0
    static var isActive: Bool { id != 0 }

    static func enable(_ on: Bool) {
        if on, id == 0 {
            IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
                                        IOPMAssertionLevel(kIOPMAssertionLevelOn), "MiMenu: No dormir" as CFString, &id)
        } else if !on, id != 0 {
            IOPMAssertionRelease(id); id = 0
        }
    }
}

// MARK: - Brillo monitor externo

// ponytail: software dimming via gamma, works on any external monitor. Real backlight
// control needs DDC/CI (private IOAVService on Apple Silicon); add it if gamma isn't enough.
// macOS resets gamma when the app quits or a display reconnects.
enum Brightness {
    static func set(_ v: Double) {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var n: UInt32 = 0
        CGGetOnlineDisplayList(16, &ids, &n)
        let m = Float(max(0.1, min(1, v)))
        for d in ids.prefix(Int(n)) where CGDisplayIsBuiltin(d) == 0 {
            CGSetDisplayTransferByFormula(d, 0, m, 1, 0, m, 1, 0, m, 1)
        }
    }
}

// MARK: - Limpiar disco

enum DiskCleaner {
    static let dirs = ["Library/Caches", "Library/Logs", "Library/Developer/Xcode/DerivedData"]
        .map { FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent($0) }

    static func run() {
        DispatchQueue.global(qos: .userInitiated).async {
            let items = dirs.flatMap { (try? FileManager.default.contentsOfDirectory(at: $0, includingPropertiesForKeys: nil)) ?? [] }
            let bytes = items.reduce(Int64(0)) { $0 + size($1) }
            DispatchQueue.main.async {
                let a = NSAlert()
                a.messageText = "Limpiar disco"
                a.informativeText = "Se borrarán \(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)) de cachés, logs y DerivedData. Las apps los vuelven a crear cuando los necesitan. Mejor cierra el navegador antes."
                a.addButton(withTitle: "Limpiar")
                a.addButton(withTitle: "Cancelar")
                NSApp.activate(ignoringOtherApps: true)
                guard a.runModal() == .alertFirstButtonReturn else { return }
                // Files in use or protected by macOS are skipped silently.
                DispatchQueue.global().async { remove(items) }
            }
        }
    }

    static func remove(_ items: [URL]) {
        items.forEach { try? FileManager.default.removeItem(at: $0) }
    }

    static func size(_ url: URL) -> Int64 {
        let key: Set<URLResourceKey> = [.totalFileAllocatedSizeKey]
        var t = Int64((try? url.resourceValues(forKeys: key).totalFileAllocatedSize) ?? 0)
        if let e = FileManager.default.enumerator(at: url, includingPropertiesForKeys: Array(key)) {
            for case let f as URL in e { t += Int64((try? f.resourceValues(forKeys: key).totalFileAllocatedSize) ?? 0) }
        }
        return t
    }
}

// MARK: - Liberar memoria

enum MemoryCleaner {
    // macOS shows its own password dialog; we never see the password.
    static let script = #"do shell script "/usr/sbin/purge" with administrator privileges"#

    static func freedText(before: Double, after: Double, total: UInt64) -> String {
        let bytes = Int64((before - after) * Double(total))
        guard bytes >= 1_000_000 else { return "La memoria ya estaba optimizada" } // avoid "Zero KB"
        return "Liberaste \(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .memory)) de memoria"
    }

    // purge takes seconds, so it runs off the main thread; `done` is called on main when everything is over.
    static func run(done: @escaping () -> Void) {
        let before = Stats.memoryUsed()
        DispatchQueue.global(qos: .userInitiated).async {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            p.arguments = ["-e", script]
            p.standardOutput = FileHandle.nullDevice
            p.standardError = FileHandle.nullDevice
            var ok = false
            if (try? p.run()) != nil { p.waitUntilExit(); ok = p.terminationStatus == 0 }
            DispatchQueue.main.async {
                defer { done() }
                guard ok else { return } // cancelled in the password dialog (or osascript failed)
                Stats.shared.refresh()
                let a = NSAlert()
                a.messageText = "Liberar memoria"
                a.informativeText = freedText(before: before, after: Stats.memoryUsed(), total: ProcessInfo.processInfo.physicalMemory)
                NSApp.activate(ignoringOtherApps: true)
                a.runModal()
            }
        }
    }
}

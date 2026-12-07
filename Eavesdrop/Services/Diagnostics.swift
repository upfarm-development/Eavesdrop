import Foundation
import os

/// Appends timing notes to a file inside the app's container.
@MainActor
enum Diagnostics {
    private static let fileURL: URL = {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return documents.appendingPathComponent("diagnostics.log")
    }()

    /// Past this the file is started again, so a long soak can't fill the disk.
    private static let sizeLimit = 2 << 20

    private static var handle: FileHandle?
    private static let launchedAt = Date()

    /// Kept in `UserDefaults` rather than with the rest of the settings.
    private static let enabledKey = "diagnosticsEnabled"

    static var isEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: enabledKey) }
        set {
            UserDefaults.standard.set(newValue, forKey: enabledKey)
            if newValue {
                begin("switched on")
            } else {
                log("---- switched off ----")
                handle = nil
            }
        }
    }

    /// Where the log is, for sharing it out of the app.
    static var location: URL { fileURL }

    static var sizeOnDisk: Int {
        (try? FileManager.default.attributesOfItem(atPath: fileURL.path)[.size] as? Int) ?? 0
    }

    static func erase() {
        handle = nil
        try? FileManager.default.removeItem(at: fileURL)
        if isEnabled { begin("erased") }
    }

    private static let stamp: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "MM-dd HH:mm:ss.SSS"
        return formatter
    }()

    /// Recorded in every launch line. Debug and Release differ enough in SwiftData
    /// and retain costs that a measurement without this is not interpretable.
    private static var configuration: String {
#if DEBUG
        "debug"
#else
        "release"
#endif
    }

    static func begin(_ note: String) {
        guard isEnabled else { return }
        let manager = FileManager.default

        if let size = try? manager.attributesOfItem(atPath: fileURL.path)[.size] as? Int, size > sizeLimit {
            try? manager.removeItem(at: fileURL)
        }
        if !manager.fileExists(atPath: fileURL.path) {
            manager.createFile(atPath: fileURL.path, contents: nil)
        }

        handle = try? FileHandle(forWritingTo: fileURL)
        _ = try? handle?.seekToEnd()

        log("---- launch: \(configuration), \(note) ----")
        log(footprint())
    }

    static func log(_ message: @autoclosure () -> String) {
        guard isEnabled, let handle else { return }
        let line = "\(stamp.string(from: Date()))  +\(elapsed)  \(message())\n"
        guard let data = line.data(using: .utf8) else { return }
        try? handle.write(contentsOf: data)
    }

    /// How much memory the app is using, and how much it has left before iOS takes it away.
    static func footprint() -> String {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        // The result is read after the call rather than inside it: reading `info`
        // while the same pointer is still being written through is an overlapping
        // access, and the compiler is right to refuse it.
        let ok = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) == KERN_SUCCESS
            }
        }
        let used: UInt64 = ok ? info.phys_footprint : 0
        let headroom = os_proc_available_memory()
        return "memory \(used >> 20)MB used, \(headroom >> 20)MB before iOS steps in"
    }

    /// Seconds since this process started, which is what makes launch traces
    /// readable without cross-referencing wall clock times.
    private static var elapsed: String {
        String(format: "%6.2fs", Date().timeIntervalSince(launchedAt))
    }

    /// Logs only when the work was slow enough to matter, so ordinary operation
    /// doesn't bury the interesting lines.
    static func measure<T>(_ label: @autoclosure () -> String, threshold: Double = 0.05, _ work: () -> T) -> T {
        guard isEnabled else { return work() }
        let started = CFAbsoluteTimeGetCurrent()
        let result = work()
        let took = CFAbsoluteTimeGetCurrent() - started
        if took >= threshold {
            log(String(format: "%@ took %.0fms", label(), took * 1000))
        }
        return result
    }

    static func measure<T>(_ label: @autoclosure () -> String, threshold: Double = 0.05, _ work: () async -> T) async -> T {
        guard isEnabled else { return await work() }
        let started = CFAbsoluteTimeGetCurrent()
        let result = await work()
        let took = CFAbsoluteTimeGetCurrent() - started
        if took >= threshold {
            log(String(format: "%@ took %.0fms", label(), took * 1000))
        }
        return result
    }
}

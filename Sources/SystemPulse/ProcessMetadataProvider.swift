import AppKit
import Foundation

/// Resolves bundle metadata (name, identifier, icon, launch date) for running processes.
enum ProcessMetadataProvider {

    struct BundleInfo: Sendable, Equatable {
        let bundlePath: String?
        let bundleIdentifier: String?
        let displayName: String?
    }

    private final class BundleInfoCache: @unchecked Sendable {
        private let lock = NSLock()
        private let limit = 1024
        private var entries: [String: BundleInfo] = [:]

        func get(_ path: String) -> BundleInfo? {
            lock.withLock { entries[path] }
        }

        func set(_ info: BundleInfo, for path: String) {
            lock.withLock {
                if entries.count >= limit, entries[path] == nil {
                    entries.removeAll(keepingCapacity: true)
                }
                entries[path] = info
            }
        }

        func clear() {
            lock.withLock { entries.removeAll() }
        }
    }

    private static let bundleCache = BundleInfoCache()

    static func clearBundleCache() {
        bundleCache.clear()
    }

    /// Walks top-down from the filesystem root to find the outermost enclosing `.app`
    /// bundle so nested helpers (Chromium/Electron/Safari) roll up under their parent app.
    static func bundleInfo(for executablePath: String) -> BundleInfo {
        if let cached = bundleCache.get(executablePath) {
            return cached
        }
        let resolved = resolveBundleInfo(for: executablePath)
        bundleCache.set(resolved, for: executablePath)
        return resolved
    }

    static func resolveBundleInfo(for executablePath: String) -> BundleInfo {
        let components = (executablePath as NSString).pathComponents
        var prefix: [String] = []
        prefix.reserveCapacity(components.count)

        for component in components {
            prefix.append(component)
            if component.hasSuffix(".app") {
                let joined = NSString.path(withComponents: prefix)
                let bundle = Bundle(path: joined)
                let fallbackName =
                    component.hasSuffix(".app") ? String(component.dropLast(4)) : component
                let displayName =
                    (bundle?.localizedInfoDictionary?["CFBundleDisplayName"] as? String)
                    ?? (bundle?.infoDictionary?["CFBundleDisplayName"] as? String)
                    ?? (bundle?.localizedInfoDictionary?["CFBundleName"] as? String)
                    ?? (bundle?.infoDictionary?["CFBundleName"] as? String)
                    ?? fallbackName
                let cleanName = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
                return BundleInfo(
                    bundlePath: joined,
                    bundleIdentifier: bundle?.bundleIdentifier,
                    displayName: cleanName.isEmpty ? fallbackName : cleanName
                )
            }
        }
        return BundleInfo(bundlePath: nil, bundleIdentifier: nil, displayName: nil)
    }

    /// Returns the best icon for a given cache key (bundle path preferred, else executable path).
    @MainActor
    static func icon(forKey key: String) -> NSImage? {
        if let cached = IconCache.shared.get(key) {
            return cached
        }

        let icon: NSImage
        if !key.isEmpty, FileManager.default.fileExists(atPath: key) {
            icon = NSWorkspace.shared.icon(forFile: key)
        } else {
            icon = NSWorkspace.shared.icon(for: .unixExecutable)
        }
        icon.size = NSSize(width: 32, height: 32)
        IconCache.shared.set(icon, for: key)
        return icon
    }

    /// Returns the process start timestamp (seconds since 1970) via `proc_pidinfo` / `sysctl`.
    static func startTimestamp(for pid: pid_t) -> TimeInterval? {
        guard pid > 0 else { return nil }
        var bsdInfo = proc_bsdinfo()
        let bsdSize = Int32(MemoryLayout<proc_bsdinfo>.size)
        if proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &bsdInfo, bsdSize) == bsdSize {
            let interval = TimeInterval(bsdInfo.pbi_start_tvsec) + TimeInterval(bsdInfo.pbi_start_tvusec) / 1_000_000
            if interval > 0 { return interval }
        }
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        let result = sysctl(&mib, UInt32(mib.count), &info, &size, nil, 0)
        guard result == 0, size == MemoryLayout<kinfo_proc>.stride else { return nil }
        let ts = info.kp_proc.p_un.__p_starttime
        let interval = TimeInterval(ts.tv_sec) + TimeInterval(ts.tv_usec) / 1_000_000
        return interval > 0 ? interval : nil
    }

    /// Returns the process start date via BSD process info.
    static func startDate(for pid: pid_t) -> Date? {
        startTimestamp(for: pid).map { Date(timeIntervalSince1970: $0) }
    }
}

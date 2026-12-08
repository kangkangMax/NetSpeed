import AppKit

/// nettop 给出的进程名会被截断到 16 字符，这里用 NSRunningApplication 换成真实名称和图标。
/// 仅主线程使用。
enum AppIcons {

    struct Info {
        let name: String
        let icon: NSImage?
    }

    private static var cache: [Int32: Info] = [:]
    private static var order: [Int32] = []
    private static let limit = 200

    static func info(for pid: Int32, fallback: String) -> Info {
        // 负 pid 表示只从代理侧拿到的进程，没有 pid 可查，直接走首字母色块
        if pid < 0 { return Info(name: fallback, icon: nil) }
        if let cached = cache[pid] { return cached }

        var name = fallback
        var icon: NSImage?

        if let running = NSRunningApplication(processIdentifier: pid) {
            if let localized = running.localizedName, !localized.isEmpty {
                name = localized
            }
            // 只认真正的 .app 包图标；守护进程/命令行进程返回 nil，由视图画首字母色块
            if let bundlePath = running.bundleURL?.path, bundlePath.hasSuffix(".app") {
                icon = NSWorkspace.shared.icon(forFile: bundlePath)
            }
        }

        let info = Info(name: name, icon: icon)
        if cache.count >= limit, let oldest = order.first {
            cache[oldest] = nil
            order.removeFirst()
        }
        cache[pid] = info
        order.append(pid)
        return info
    }

    static func prune(keeping pids: Set<Int32>) {
        let stale = cache.keys.filter { !pids.contains($0) }
        for pid in stale { cache[pid] = nil }
        order.removeAll { !pids.contains($0) }
    }
}

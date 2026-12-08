import Foundation

enum Fmt {
    /// 状态栏用的紧凑速率，右对齐补位到固定宽度，避免菜单栏宽度抖动
    static func compact(_ bps: Double) -> String {
        let s = raw(bps)
        let width = 6
        guard s.count < width else { return s }
        return String(repeating: "\u{2002}", count: width - s.count) + s
    }

    private static func raw(_ bps: Double) -> String {
        let v = max(0, bps)
        if v >= 1_073_741_824 { return String(format: "%.1fG", v / 1_073_741_824) }
        if v >= 1_048_576 { return String(format: "%.1fM", v / 1_048_576) }
        if v >= 1024 { return String(format: "%.0fK", v / 1024) }
        if v >= 1 { return String(format: "%.0fB", v) }
        return "0K"
    }

    /// 状态栏双行图标用，右对齐占 5 个字符宽度，宽度稳定不抖动
    static func bare(_ bps: Double) -> String {
        let s = raw(bps)
        let width = 5
        guard s.count < width else { return s }
        return String(repeating: "\u{2002}", count: width - s.count) + s
    }

    /// 面板里的速率，带单位
    static func human(_ bps: Double) -> String {
        let v = max(0, bps)
        if v >= 1_073_741_824 { return String(format: "%.2f GB/s", v / 1_073_741_824) }
        if v >= 1_048_576 { return String(format: "%.1f MB/s", v / 1_048_576) }
        if v >= 1024 { return String(format: "%.0f KB/s", v / 1024) }
        return String(format: "%.0f B/s", v)
    }

    /// 面板每行里的短速率，单位省略 /s
    static func short(_ bps: Double) -> String {
        let v = max(0, bps)
        if v >= 1_073_741_824 { return String(format: "%.1fG", v / 1_073_741_824) }
        if v >= 1_048_576 { return String(format: "%.1fM", v / 1_048_576) }
        if v >= 1024 { return String(format: "%.0fK", v / 1024) }
        if v >= 1 { return String(format: "%.0fB", v) }
        return "0"
    }

    static func bytes(_ b: Double) -> String {
        let v = max(0, b)
        if v >= 1_073_741_824 { return String(format: "%.2f GB", v / 1_073_741_824) }
        if v >= 1_048_576 { return String(format: "%.1f MB", v / 1_048_576) }
        if v >= 1024 { return String(format: "%.0f KB", v / 1024) }
        return String(format: "%.0f B", v)
    }
}

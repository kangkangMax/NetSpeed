import Foundation

/// 进程名 -> pid 索引。
/// 代理侧只给出进程名（`metadata.process`），没有 pid；而 nettop 的进程表里
/// 只有绑定了真实网卡的进程，走代理的进程（socket 全在 loopback）根本不在里面。
/// 所以直接问 libproc 要一份完整进程表，用来反查 pid。
enum ProcessIndex {

    private static var index: [String: Int32] = [:]
    private static var builtAt: Date?
    private static let ttl: TimeInterval = 5

    /// 只应在采样队列上调用
    static func pid(matching name: String) -> Int32? {
        let key = normalize(name)
        guard key.count >= 3 else { return nil }

        if builtAt == nil || Date().timeIntervalSince(builtAt!) > ttl {
            rebuild()
        }

        if let exact = index[key] { return exact }

        // clash 给的是完整名，proc_name 可能截断，用前缀互相匹配
        var fallback: Int32?
        for (candidate, pid) in index where candidate.count >= 4 {
            if candidate.hasPrefix(key) || key.hasPrefix(candidate) {
                fallback = pid
                break
            }
        }
        return fallback
    }

    private static func normalize(_ name: String) -> String {
        name.lowercased()
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: ".", with: "")
    }

    private static func rebuild() {
        builtAt = Date()
        let capacity = Int(proc_listallpids(nil, 0)) + 32
        guard capacity > 32 else { return }

        var pids = [pid_t](repeating: 0, count: capacity)
        let filled: Int32 = pids.withUnsafeMutableBufferPointer { buffer in
            guard let base = buffer.baseAddress else { return 0 }
            return proc_listallpids(base, Int32(buffer.count * MemoryLayout<pid_t>.size))
        }
        let count = Int(filled) / MemoryLayout<pid_t>.size
        guard count > 0 else { return }

        var fresh: [String: Int32] = [:]
        fresh.reserveCapacity(count)
        let bufferSize = 256
        var buffer = [CChar](repeating: 0, count: bufferSize)

        for i in 0..<count {
            let pid = pids[i]
            guard pid > 0 else { continue }
            buffer.withUnsafeMutableBufferPointer { ptr in
                guard let base = ptr.baseAddress else { return }
                memset(base, 0, bufferSize)
                _ = proc_name(pid, base, UInt32(bufferSize))
            }
            let name = String(cString: buffer)
            if !name.isEmpty {
                fresh[normalize(name)] = pid
            }
        }

        index = fresh
    }
}

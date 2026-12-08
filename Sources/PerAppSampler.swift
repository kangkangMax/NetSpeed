import Foundation

struct AppRate: Identifiable, Equatable {
    let pid: Int32
    let name: String
    var down: Double
    var up: Double
    /// 累计字节：直连来自 nettop 计数，代理部分来自 Clash 的累加
    var totalDown: Int64 = 0
    var totalUp: Int64 = 0

    /// 负数 pid 表示只在代理侧拿到的进程，用名字做稳定标识
    var id: String { pid >= 0 ? "p\(pid)" : "n\(name)" }
    var total: Double { down + up }
    var totalBytes: Int64 { totalDown + totalUp }
    var hasPid: Bool { pid >= 0 }
}

/// 用系统自带的 nettop 取每进程累计流量，自己做差分算速率。
/// nettop 不需要 root，也不需要 Network Extension 权限。
final class PerAppSampler {

    private struct Row {
        var pid: Int32
        var name: String
        var rx: UInt64
        var tx: UInt64
    }

    private var previousCounters: [Int32: (rx: UInt64, tx: UInt64)] = [:]
    private var names: [Int32: String] = [:]
    private var smoothed: [Int32: (down: Double, up: Double)] = [:]
    private var lastAt: Date?
    private var missingTicks: [Int32: Int] = [:]
    /// 规范化进程名 -> pid，用于给代理侧独有的进程补 pid
    private var pidByName: [String: Int32] = [:]
    /// 最近一轮的进程累计字节（nettop 的计数即进程启动以来的累计）
    private var latestCounters: [Int32: (rx: UInt64, tx: UInt64)] = [:]

    /// 进程启动以来的累计收发字节
    func cumulativeBytes(for pid: Int32) -> (down: Int64, up: Int64)? {
        guard let counters = latestCounters[pid] else { return nil }
        return (Int64(counters.rx), Int64(counters.tx))
    }

    /// 指数滑动平均系数，越小越平稳
    private let alpha = 0.45
    /// 进程某轮消失后仍保留的轮数
    private let graceTicks = 3

    func reset() {
        previousCounters.removeAll()
        names.removeAll()
        smoothed.removeAll()
        missingTicks.removeAll()
        lastAt = nil
    }

    /// 用进程名反查 pid。代理侧只给名字，没有 pid，
    /// 但 nettop 的完整进程表里有（哪怕是 0 流量的行）。
    func pid(matching name: String) -> Int32? {
        let key = Self.normalize(name)
        guard key.count >= 3 else { return nil }
        if let direct = pidByName[key] { return direct }
        for (candidate, pid) in pidByName where candidate.count >= 4 {
            if candidate.hasPrefix(key) || key.hasPrefix(candidate) {
                return pid
            }
        }
        return nil
    }

    private static func normalize(_ name: String) -> String {
        name.lowercased()
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: ".", with: "")
    }

    /// 同步采样一次。调用方应放在后台队列。
    func sample(topN: Int) -> [AppRate] {
        let now = Date()
        let rows = runNettop()
        guard !rows.isEmpty else { return ranked(topN: topN) }

        let dt = lastAt.map { max(now.timeIntervalSince($0), 0.2) } ?? 1.0
        lastAt = now
        let baseline = previousCounters

        var current: [Int32: (rx: UInt64, tx: UInt64)] = [:]
        for row in rows {
            current[row.pid] = (row.rx, row.tx)
            if !row.name.isEmpty {
                names[row.pid] = row.name
                pidByName[Self.normalize(row.name)] = row.pid
            }
        }
        if pidByName.count > 400 { pidByName.removeAll(keepingCapacity: true) }

        for (pid, cur) in current {
            missingTicks[pid] = nil
            guard let prev = baseline[pid] else { continue }
            // 计数器可能因进程重启而回退，此时丢弃这一轮，不能用 &- 算出差值
            let deltaDown = cur.rx >= prev.rx ? cur.rx - prev.rx : 0
            let deltaUp = cur.tx >= prev.tx ? cur.tx - prev.tx : 0
            var instantDown = Double(deltaDown) / dt
            var instantUp = Double(deltaUp) / dt
            // 单进程 1 秒内跑出 2GB 以上不可能是真实流量，视为异常值
            let cap: Double = 2_000_000_000
            if instantDown > cap { instantDown = 0 }
            if instantUp > cap { instantUp = 0 }

            if let old = smoothed[pid] {
                smoothed[pid] = (
                    old.down + alpha * (instantDown - old.down),
                    old.up + alpha * (instantUp - old.up)
                )
            } else {
                smoothed[pid] = (instantDown, instantUp)
            }
        }

        // 本轮没出现的进程：先衰减，连续多轮缺席才移除，避免列表闪烁
        // 注意：必须先把 key 快照出来，不能在遍历 keys 视图时改字典
        let staleKeys = Array(smoothed.keys)
        for pid in staleKeys where current[pid] == nil {
            let miss = (missingTicks[pid] ?? 0) + 1
            missingTicks[pid] = miss
            if miss > graceTicks {
                smoothed[pid] = nil
                previousCounters[pid] = nil
                missingTicks[pid] = nil
            } else if let old = smoothed[pid] {
                smoothed[pid] = (old.down * 0.5, old.up * 0.5)
            }
        }

        previousCounters = current
        latestCounters = current
        return ranked(topN: topN)
    }

    private func ranked(topN: Int) -> [AppRate] {
        smoothed.compactMap { pid, value -> AppRate? in
            let total = value.down + value.up
            guard total >= 1 else { return nil }
            return AppRate(pid: pid, name: names[pid] ?? "pid \(pid)", down: value.down, up: value.up)
        }
        .sorted { $0.total > $1.total }
        .prefix(topN)
        .map { $0 }
    }

    private func runNettop() -> [Row] {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/nettop")
        // -t external 只看非 loopback 网卡，避免本机代理把同一份流量算两次
        process.arguments = ["-P", "-L", "1", "-n", "-x", "-t", "external",
                             "-J", "bytes_in,bytes_out"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice

        do {
            try process.run()
        } catch {
            return []
        }

        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()

        guard let text = String(data: data, encoding: .utf8) else { return [] }
        var rows: [Row] = []
        rows.reserveCapacity(64)

        for line in text.split(separator: "\n") {
            let parts = line.split(separator: ",", omittingEmptySubsequences: false)
            guard parts.count >= 3 else { continue }
            let head = String(parts[0])
            guard !head.isEmpty, let dot = head.lastIndex(of: ".") else { continue }
            guard let pid = Int32(head[head.index(after: dot)...]) else { continue }
            guard let rx = UInt64(parts[1]), let tx = UInt64(parts[2]) else { continue }
            rows.append(Row(pid: pid, name: String(head[..<dot]), rx: rx, tx: tx))
        }
        return rows
    }
}

import Foundation
import Combine
import AppKit

/// 每秒采样一次：总速率始终更新（状态栏要用），
/// per-app 列表只在面板打开时采样，省 CPU。
final class SpeedMonitor: ObservableObject {

    @Published var downRate: Double = 0
    @Published var upRate: Double = 0
    @Published var sessionDown: Double = 0
    @Published var sessionUp: Double = 0
    /// 最近 10 分钟有过网络活动的进程，按当前速率降序；速率为 0 的也保留
    @Published var recentApps: [AppRate] = []
    /// 累计流量排行（进程启动以来的收发字节）
    @Published var totalApps: [AppRate] = []
    @Published var perAppActive = false

    /// 状态栏文字更新回调（避免 SwiftUI 每秒驱动 NSStatusItem）
    var onTotals: ((Double, Double) -> Void)?

    /// 活跃记录保留时长
    static let activityWindow: TimeInterval = 600

    private var activity: [String: (app: AppRate, at: Date)] = [:]
    /// 上一轮的排名，用来做顺序滞回：同一档内保持原顺序，不让数字抖动把列表抖乱
    private var orderRanks: [String: Int] = [:]
    /// 排序用的慢速 EMA，和显示值分开
    private var rankScores: [String: Double] = [:]

    private let interface = InterfaceSampler()
    private let perApp = PerAppSampler()
    private let clash = ClashClient()
    private let queue = DispatchQueue(label: "com.kangkang.netspeed.sampler", qos: .utility)
    private let stateLock = NSLock()
    private var activeFlag = false
    private var timer: DispatchSourceTimer?
    private var lastCounters: (rx: UInt64, tx: UInt64)?
    private var lastAt: Date?

    func start() {
        guard timer == nil else { return }
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + 0.3, repeating: 1.0, leeway: .milliseconds(100))
        t.setEventHandler { [weak self] in self?.tick() }
        t.resume()
        timer = t
    }

    func stop() {
        timer?.cancel()
        timer = nil
    }

    func setPerAppActive(_ active: Bool) {
        stateLock.lock()
        let changed = activeFlag != active
        activeFlag = active
        stateLock.unlock()

        guard changed else { return }

        queue.async { [weak self] in
            self?.perApp.reset()
            self?.clash.reset()
            // 重新打开面板时速率基线归零，旧的顺序滞回也一起丢掉
            self?.orderRanks.removeAll()
            self?.rankScores.removeAll()
        }
        perAppActive = active
    }

    private func isPerAppActive() -> Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return activeFlag
    }

    private func tick() {
        let now = Date()
        let counters = interface.counters()

        var down: Double = 0
        var up: Double = 0
        if let prev = lastCounters, let prevAt = lastAt {
            let dt = now.timeIntervalSince(prevAt)
            if dt > 0.05 {
                // 接口重连时计数器会归零，直接做差会出现天文数字
                let deltaDown = counters.rx >= prev.rx ? counters.rx - prev.rx : 0
                let deltaUp = counters.tx >= prev.tx ? counters.tx - prev.tx : 0
                down = Double(deltaDown) / dt
                up = Double(deltaUp) / dt
                // 100 Gbps 以上不可能，判定为异常
                let cap: Double = 12_500_000_000
                if down > cap { down = 0 }
                if up > cap { up = 0 }
            }
        }
        lastCounters = counters
        lastAt = now

        let wantsApps = isPerAppActive()
        var live: [AppRate] = []
        var recent: [AppRate] = []
        var totals: [AppRate] = []
        if wantsApps {
            let direct = perApp.sample(topN: 32)
            let proxied = clash.sample()
            live = merge(direct: direct, proxied: proxied, limit: 80)
            recent = trackActivity(live: live, now: now)
            totals = live
                .filter { $0.totalBytes > 0 }
                .sorted { $0.totalBytes > $1.totalBytes }
        }

        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.downRate = down
            self.upRate = up
            self.sessionDown += down
            self.sessionUp += up
            if wantsApps {
                self.recentApps = recent
                self.totalApps = totals
            }
            self.onTotals?(down, up)
        }
    }

    /// 记录每个进程最后一次有流量的时刻，10 分钟内出现过的都留下来。
    /// 当前还有流量的取实时值，已经停下来的速率显示 0。
    private func trackActivity(live: [AppRate], now: Date) -> [AppRate] {
        for app in live where app.total >= 1 {
            activity[app.id] = (app, now)
        }

        let cutoff = now.addingTimeInterval(-Self.activityWindow)
        activity = activity.filter { $0.value.at > cutoff }

        var liveMap: [String: AppRate] = [:]
        for app in live { liveMap[app.id] = app }

        var merged: [(app: AppRate, at: Date)] = []
        var stale: [String] = []
        for (key, entry) in activity {
            if let current = liveMap[key] {
                merged.append((current, entry.at))
            } else if Self.isProxyProcess(entry.app.name) {
                // 代理内核在 merge() 里已被判定为「纯转发」而过滤掉，
                // 不能让它在 10 分钟活动窗口里以 0/0 的僵尸行复活
                stale.append(key)
            } else {
                // 已经停下来的进程：速率归零，但累计字节沿用最后一次快照，
                // 否则置顶/总量 tab 里静止的进程会显示 0 累计
                let idle = AppRate(pid: entry.app.pid, name: entry.app.name, down: 0, up: 0,
                                   totalDown: entry.app.totalDown, totalUp: entry.app.totalUp)
                merged.append((idle, entry.at))
            }
        }
        for key in stale { activity[key] = nil }

        return stableOrder(merged)
    }

    /// 速率按 2 的幂分档：只有跨档才允许换位。
    /// 34K 和 32K 同档，顺序不动；从 34K 掉到 20K 才换档。
    private static func bucket(_ rate: Double) -> Int {
        guard rate > 1 else { return 0 }
        return Int(log2(rate))
    }

    /// 排序不吃瞬时值，吃一条约 8 秒半衰的慢速 EMA：
    /// 短暂尖峰不会把行挪位置，持续的变化才换档。显示值仍用快速 EMA，读数照样跟得上。
    private func rankScore(for app: AppRate) -> Double {
        let key = app.id
        let old = rankScores[key] ?? app.total
        let next = old + Self.rankAlpha * (app.total - old)
        rankScores[key] = next
        return next
    }

    private static let rankAlpha = 0.12

    /// 同一档内沿用上一轮的名次，新出现的进程排在同档末尾
    private func stableOrder(_ merged: [(app: AppRate, at: Date)]) -> [AppRate] {
        let previous = orderRanks
        var scores: [String: Double] = [:]
        for entry in merged {
            scores[entry.app.id] = rankScore(for: entry.app)
        }

        let sorted = merged.sorted { lhs, rhs in
            let lBucket = Self.bucket(scores[lhs.app.id] ?? 0)
            let rBucket = Self.bucket(scores[rhs.app.id] ?? 0)
            if lBucket != rBucket { return lBucket > rBucket }
            let lRank = previous[lhs.app.id] ?? Int.max
            let rRank = previous[rhs.app.id] ?? Int.max
            if lRank != rRank { return lRank < rRank }
            return lhs.at > rhs.at
        }
        // 顺手清掉已经消失的进程，避免字典无限增长
        let alive = Set(sorted.map(\.app.id))
        orderRanks = Dictionary(uniqueKeysWithValues:
            sorted.enumerated().map { ($0.element.app.id, $0.offset) })
        rankScores = rankScores.filter { alive.contains($0.key) }
        return sorted.map { $0.app }
    }

    // MARK: - 把代理内核的流量还给发起应用

    /// nettop 的 external 视角只统计真实网卡：走代理的应用其 loopback 部分被排除，
    /// 全部记在代理内核名下。Clash 的 connections 接口补上「哪个应用」这层信息，
    /// 两边相加才是该应用的真实速率。
    private func merge(direct: [AppRate], proxied: ClashTraffic, limit: Int) -> [AppRate] {
        guard proxied.available, !proxied.isEmpty else {
            return direct.compactMap { app -> AppRate? in
                let cum = perApp.cumulativeBytes(for: app.pid) ?? (0, 0)
                let rate = AppRate(pid: app.pid, name: app.name, down: app.down, up: app.up,
                                   totalDown: cum.down, totalUp: cum.up)
                // 自己的响应探测流量不上榜
                if Self.isSelf(app) { return nil }
                // 累计为 0 且当前没流量：没有显示价值
                if rate.total < 1 && rate.totalBytes == 0 { return nil }
                // Clash 接口读不到时无法拆分，代理内核自身没流量就不该占一行
                if Self.isProxyProcess(app.name) && rate.total < 1 { return nil }
                return rate
            }
        }

        // 1. 把代理侧的 per-process 速率匹配到 nettop 的进程上
        var buckets: [Int32: (down: Double, up: Double)] = [:]
        for app in direct { buckets[app.pid] = (app.down, app.up) }

        var unmatched: [ClashProcessRate] = []
        for (_, rate) in proxied.perProcess {
            let key = Self.normalize(rate.name)
            if let hit = direct.first(where: { Self.namesMatch(Self.normalize($0.name), key) }) {
                buckets[hit.pid]?.down += rate.down
                buckets[hit.pid]?.up += rate.up
            } else {
                unmatched.append(rate)
            }
        }

        // 2. 代理内核行只保留它自己的直连流量（网卡总量减去它替别人转发的量）
        let forwarded = proxied.totalDown + proxied.totalUp
        var merged: [AppRate] = []

        for app in direct {
            if Self.isSelf(app) { continue }
            var rate = buckets[app.pid] ?? (0, 0)
            if Self.isProxyProcess(app.name) {
                let own = max(0, app.total - forwarded)
                // 加密开销会让「网卡 - 明文」残留几个百分点，低于这个量级说明它只是纯转发
                if own < max(50_000, forwarded * 0.1) { continue }
                let ratio = app.total > 0 ? min(1, own / app.total) : 0
                rate = (app.down * ratio, app.up * ratio)
            }

            let cum = perApp.cumulativeBytes(for: app.pid) ?? (0, 0)
            if rate.down + rate.up < 1 && cum.down + cum.up == 0 { continue }
            merged.append(AppRate(pid: app.pid, name: app.name,
                                  down: rate.down, up: rate.up,
                                  totalDown: cum.down, totalUp: cum.up))
        }

        // 3. 只在代理侧出现的进程：先用可执行文件路径、再用进程名反查 pid，好拿到图标和 pid
        for item in unmatched {
            if Self.normalize(item.name) == "netspeed" { continue }
            let cum = proxied.cumulative[item.name] ?? (0, 0)
            if item.down + item.up < 1 && cum.down + cum.up == 0 { continue }
            let pid = Self.pidForExecutable(item.path)
                ?? perApp.pid(matching: item.name)
                ?? ProcessIndex.pid(matching: item.name)
                ?? Int32(-1 - merged.count)
            merged.append(AppRate(pid: pid, name: item.name,
                                  down: item.down, up: item.up,
                                  totalDown: cum.down, totalUp: cum.up))
        }

        return merged
            .sorted { $0.total > $1.total }
            .prefix(limit)
            .map { $0 }
    }

    private static var executablePidCache: [String: Int32] = [:]

    private static func pidForExecutable(_ path: String) -> Int32? {
        guard !path.isEmpty else { return nil }
        if let cached = executablePidCache[path] { return cached }
        guard executablePidCache.count < 200 else { return nil }
        let hit = NSWorkspace.shared.runningApplications
            .first { $0.executableURL?.path == path }?
            .processIdentifier
        if let hit { executablePidCache[path] = hit }
        return hit
    }

    private static let proxyNames = [
        "mihomo", "clash", "verge", "sing-box", "singbox",
        "v2ray", "xray", "hysteria", "surge", "shadowsocks", "trojan"
    ]

    private static func isProxyProcess(_ name: String) -> Bool {
        let key = normalize(name)
        return proxyNames.contains { key.contains($0) }
    }

    /// NetSpeed 自己每 5 秒一次的响应探测会产生几 KB 流量，不该出现在自己的榜单里
    private static func isSelf(_ app: AppRate) -> Bool {
        app.pid == getpid() || normalize(app.name) == "netspeed"
    }

    private static func normalize(_ name: String) -> String {
        name.lowercased()
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: ".", with: "")
    }

    /// nettop 的进程名会被截断到 16 字符，clash 给的是完整名，用前缀互相匹配。
    /// 长名（≥5 字符）不限制长度差，否则 "Google Chrome H" 配不上
    /// "Google Chrome Helper (Aperitif)"。
    private static func namesMatch(_ lhs: String, _ rhs: String) -> Bool {
        if lhs == rhs { return true }
        let (short, long) = lhs.count <= rhs.count ? (lhs, rhs) : (rhs, lhs)
        guard short.count >= 4, long.hasPrefix(short) else { return false }
        return short.count >= 5 || long.count - short.count <= 8
    }
}

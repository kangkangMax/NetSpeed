import Foundation
import Combine

/// 轻量响应探测：定时发两个 HEAD 请求，取最快的一次往返耗时。
/// 只看「响应快不快」，不看吞吐；用来决定状态栏图标要不要变黄 / 变红。
final class NetworkHealth: ObservableObject {

    enum Level {
        case good   // 正常
        case slow   // 偏慢 → 黄
        case bad    // 很慢 / 连续失败 → 红
    }

    @Published private(set) var level: Level = .good
    /// 最近一次平滑后的往返耗时（毫秒）；探测失败时为 nil
    @Published private(set) var latencyMs: Double?

    /// AppDelegate 用来重画状态栏图标
    var onUpdate: ((Level, Double?) -> Void)?

    /// 两个目标取最快：单个站点被墙 / 抽风不会误报整机没网
    private let probeURLs: [URL] = [
        URL(string: "https://www.apple.com/library/test/success.html")!,
        URL(string: "https://www.baidu.com/")!
    ]

    private let interval: TimeInterval = 5
    private let timeout: TimeInterval = 4

    private let session: URLSession
    private var timer: DispatchSourceTimer?
    private var smoothed: Double?
    private var failures = 0
    private var inFlight = false

    init() {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = timeout
        cfg.timeoutIntervalForResource = timeout + 1
        cfg.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        cfg.waitsForConnectivity = false
        cfg.httpMaximumConnectionsPerHost = 2
        session = URLSession(configuration: cfg)
    }

    deinit {
        timer?.cancel()
        session.invalidateAndCancel()
    }

    func start() {
        guard timer == nil else { return }
        let t = DispatchSource.makeTimerSource(queue: .main)
        t.schedule(deadline: .now() + 1.2, repeating: interval, leeway: .milliseconds(300))
        t.setEventHandler { [weak self] in self?.probe() }
        t.resume()
        timer = t
    }

    func stop() {
        timer?.cancel()
        timer = nil
    }

    // MARK: - 探测

    private func probe() {
        guard !inFlight else { return }
        inFlight = true

        let group = DispatchGroup()
        let lock = NSLock()
        var fastest: Double?
        var successCount = 0

        for url in probeURLs {
            group.enter()
            var request = URLRequest(url: url)
            request.httpMethod = "HEAD"
            request.timeoutInterval = timeout
            let started = Date()
            session.dataTask(with: request) { _, response, error in
                defer { group.leave() }
                guard error == nil,
                      let http = response as? HTTPURLResponse,
                      (200..<500).contains(http.statusCode) else { return }
                let ms = Date().timeIntervalSince(started) * 1000
                lock.lock()
                successCount += 1
                if fastest == nil || ms < fastest! { fastest = ms }
                lock.unlock()
            }.resume()
        }

        group.notify(queue: .main) { [weak self] in
            self?.finish(latency: fastest, successes: successCount)
        }
    }

    private func finish(latency: Double?, successes: Int) {
        inFlight = false
        if successes > 0, let latency {
            failures = 0
            // 单次尖峰不做数，读数走 EMA
            smoothed = smoothed.map { $0 + 0.55 * (latency - $0) } ?? latency
            latencyMs = smoothed
        } else {
            failures += 1
            latencyMs = nil
        }
        let next = classify()
        level = next
        onUpdate?(next, latencyMs)
    }

    /// 带滞回，避免在阈值附近来回闪色
    private func classify() -> Level {
        if failures >= 2 { return .bad }
        if failures == 1 { return level == .bad ? .bad : .slow }
        guard let ms = latencyMs else { return level }

        switch level {
        case .good:
            if ms > 1500 { return .bad }
            return ms > 400 ? .slow : .good
        case .slow:
            if ms > 1200 { return .bad }
            return ms < 280 ? .good : .slow
        case .bad:
            if ms < 900 { return ms > 300 ? .slow : .good }
            return .bad
        }
    }
}

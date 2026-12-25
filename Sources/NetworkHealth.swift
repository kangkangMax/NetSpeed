import Foundation
import Combine

/// 轻量响应探测：定时发一个 HEAD 请求，用往返耗时判断「响应快不快」，
/// 决定状态栏图标要不要变黄 / 变红。探测目标可在面板里切换（百度 / Google）。
final class NetworkHealth: ObservableObject {

    enum Level {
        case good   // 正常
        case slow   // 偏慢 → 黄
        case bad    // 很慢 / 连续失败 → 红
    }

    enum Target: String, CaseIterable {
        case baidu, google

        var title: String {
            switch self {
            case .baidu: return "百度"
            case .google: return "Google"
            }
        }

        var url: URL {
            switch self {
            case .baidu: return URL(string: "https://www.baidu.com/")!
            case .google: return URL(string: "https://www.google.com/generate_204")!
            }
        }

        /// 超过这个耗时算偏慢（黄）
        var goodMs: Double {
            switch self {
            case .baidu: return 400
            case .google: return 2500
            }
        }

        /// 超过这个耗时算很慢（红）
        var slowMs: Double {
            switch self {
            case .baidu: return 1500
            case .google: return 4500
            }
        }
    }

    @Published private(set) var level: Level = .good
    /// 最近一次平滑后的往返耗时（毫秒）；探测失败时为 nil
    @Published private(set) var latencyMs: Double?
    @Published private(set) var target: Target = .baidu

    /// AppDelegate 用来重画状态栏图标
    var onUpdate: ((Level, Double?) -> Void)?

    private let interval: TimeInterval = 5
    private let timeout: TimeInterval = 6
    private static let targetKey = "probeTarget"

    private let defaults: UserDefaults
    private let session: URLSession
    private var timer: DispatchSourceTimer?
    private var smoothed: Double?
    private var failures = 0
    private var inFlight = false

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let raw = defaults.string(forKey: Self.targetKey), let saved = Target(rawValue: raw) {
            target = saved
        }
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = timeout
        cfg.timeoutIntervalForResource = timeout + 1
        cfg.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        cfg.waitsForConnectivity = false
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

    /// 切换探测目标：丢掉旧目标的基线，立刻探测一次
    func select(_ next: Target) {
        guard next != target else { return }
        target = next
        defaults.set(next.rawValue, forKey: Self.targetKey)

        smoothed = nil
        failures = 0
        latencyMs = nil
        level = .good
        onUpdate?(level, nil)
        probe()
    }

    // MARK: - 探测

    private func probe() {
        guard !inFlight else { return }
        inFlight = true

        let url = target.url
        var request = URLRequest(url: url)
        request.httpMethod = "HEAD"
        request.timeoutInterval = timeout
        let started = Date()

        session.dataTask(with: request) { [weak self] _, response, error in
            let ms = Date().timeIntervalSince(started) * 1000
            let ok = error == nil
                && (response as? HTTPURLResponse).map { (200..<500).contains($0.statusCode) } == true
            DispatchQueue.main.async {
                guard let self else { return }
                // 请求发出后用户可能已经切了目标，旧结果直接丢掉
                guard url == self.target.url else {
                    self.inFlight = false
                    return
                }
                self.finish(latency: ok ? ms : nil)
            }
        }.resume()
    }

    private func finish(latency: Double?) {
        inFlight = false
        if let latency {
            failures = 0
            // 单次尖峰不做数，读数走 EMA
            smoothed = smoothed.map { $0 + 0.55 * (latency - $0) } ?? latency
            latencyMs = smoothed
        } else {
            failures += 1
            latencyMs = nil
        }
        level = classify()
        onUpdate?(level, latencyMs)
    }

    /// 带滞回，避免在阈值附近来回闪色
    private func classify() -> Level {
        let good = target.goodMs
        let slow = target.slowMs

        if failures >= 2 { return .bad }
        if failures == 1 { return level == .bad ? .bad : .slow }
        guard let ms = latencyMs else { return level }

        switch level {
        case .good:
            if ms > slow { return .bad }
            return ms > good ? .slow : .good
        case .slow:
            if ms > slow { return .bad }
            return ms < good * 0.7 ? .good : .slow
        case .bad:
            if ms < slow * 0.75 { return ms > good * 0.75 ? .slow : .good }
            return .bad
        }
    }
}

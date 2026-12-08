import Foundation

/// 代理内核的 per-process 流量。Clash / Mihomo / Sing-box 的 connections 接口
/// 是唯一能回答「哪条连接属于哪个应用」的数据源。
struct ClashProcessRate {
    let name: String
    var path: String
    var down: Double
    var up: Double
}

struct ClashTraffic {
    /// 进程名 -> 每秒速率
    var perProcess: [String: ClashProcessRate] = [:]
    /// 进程名 -> 累计字节（跨采样累加，连接关闭也不丢）
    var cumulative: [String: (down: Int64, up: Int64)] = [:]
    var totalDown: Double = 0
    var totalUp: Double = 0
    var available = false

    var isEmpty: Bool { perProcess.isEmpty }
}

final class ClashClient {

    private struct Connection: Decodable {
        let id: String
        let upload: Int64
        let download: Int64
        let metadata: Metadata

        struct Metadata: Decodable {
            let process: String?
            let processPath: String?
        }
    }

    private struct Response: Decodable {
        let connections: [Connection]?
    }

    private var endpoint: URL?
    private var secret: String?
    private var previous: [String: (down: Int64, up: Int64)] = [:]
    /// 进程名 -> 累计字节，跨面板开关保留
    private var cumulative: [String: (down: Int64, up: Int64)] = [:]
    private var lastAt: Date?
    private var lastFailure: Date?
    private var consecutiveFailures = 0

    /// 关掉时不做任何网络请求。累计值故意保留，重新打开面板还能看到总量
    func reset() {
        previous.removeAll()
        lastAt = nil
    }

    func sample() -> ClashTraffic {
        if endpoint == nil {
            // 探测失败后 30 秒内不重复探测，避免每秒都去读磁盘
            if let failed = lastFailure, Date().timeIntervalSince(failed) < 30 {
                return ClashTraffic()
            }
            guard discover() else {
                lastFailure = Date()
                return ClashTraffic()
            }
        }

        guard let data = get("/connections"),
              let response = try? JSONDecoder().decode(Response.self, from: data) else {
            // 连续失败说明内核重启或 API 关了，断开并进入冷却，避免每秒卡在超时上
            consecutiveFailures += 1
            if consecutiveFailures >= 3 {
                endpoint = nil
                secret = nil
                lastFailure = Date()
                consecutiveFailures = 0
                previous.removeAll()
            }
            return ClashTraffic()
        }
        consecutiveFailures = 0

        let now = Date()
        let dt = lastAt.map { max(now.timeIntervalSince($0), 0.2) } ?? 1.0
        lastAt = now

        var current: [String: (down: Int64, up: Int64)] = [:]
        var per: [String: ClashProcessRate] = [:]

        for connection in response.connections ?? [] {
            let id = connection.id
            current[id] = (connection.download, connection.upload)
            guard let prev = previous[id] else { continue }   // 首次出现只做基线

            let deltaDown = max(0, connection.download - prev.down)
            let deltaUp = max(0, connection.upload - prev.up)
            guard deltaDown > 0 || deltaUp > 0 else { continue }

            let name = processName(connection.metadata)
            var entry = per[name] ?? ClashProcessRate(
                name: name,
                path: connection.metadata.processPath ?? "",
                down: 0,
                up: 0
            )
            if entry.path.isEmpty { entry.path = connection.metadata.processPath ?? "" }
            entry.down += Double(deltaDown) / dt
            entry.up += Double(deltaUp) / dt
            per[name] = entry

            let running = cumulative[name] ?? (0, 0)
            cumulative[name] = (running.down + deltaDown, running.up + deltaUp)
        }

        previous = current

        var traffic = ClashTraffic()
        traffic.available = true
        traffic.perProcess = per
        traffic.cumulative = cumulative
        for (_, value) in per {
            traffic.totalDown += value.down
            traffic.totalUp += value.up
        }
        return traffic
    }

    private func processName(_ metadata: Connection.Metadata) -> String {
        if let process = metadata.process, !process.isEmpty {
            let trimmed = process.contains("/")
                ? (process as NSString).lastPathComponent
                : process
            if !trimmed.isEmpty { return trimmed }
        }
        if let path = metadata.processPath, !path.isEmpty {
            let base = (path as NSString).lastPathComponent
            if !base.isEmpty { return base }
        }
        return "未知进程"
    }

    // MARK: - 发现控制接口

    private func discover() -> Bool {
        let home = NSHomeDirectory()
        let candidates = [
            "\(home)/Library/Application Support/io.github.clash-verge-rev.clash-verge-rev/config.yaml",
            "\(home)/Library/Application Support/clash-verge/config.yaml",
            "\(home)/.config/clash/config.yaml",
            "\(home)/.config/mihomo/config.yaml"
        ]

        for path in candidates {
            guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { continue }
            let parsed = parseConfig(text)
            guard let host = parsed.controller, !host.isEmpty else { continue }
            guard let url = makeURL(host) else { continue }
            endpoint = url
            secret = parsed.secret
            if get("/version") != nil { return true }
            endpoint = nil
            secret = nil
        }

        // 配置文件读不到时退回常见端口
        for port in [9097, 9090, 9091] {
            guard let url = URL(string: "http://127.0.0.1:\(port)") else { continue }
            endpoint = url
            secret = nil
            if get("/version") != nil { return true }
            endpoint = nil
        }
        return false
    }

    private func parseConfig(_ text: String) -> (controller: String?, secret: String?) {
        var controller: String?
        var secret: String?
        for line in text.split(separator: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("external-controller:") {
                controller = clean(trimmed, key: "external-controller:")
            } else if trimmed.hasPrefix("secret:") {
                secret = clean(trimmed, key: "secret:")
            }
        }
        return (controller, secret)
    }

    private func clean(_ line: String, key: String) -> String {
        var value = String(line.dropFirst(key.count)).trimmingCharacters(in: .whitespaces)
        if value.count >= 2,
           (value.hasPrefix("'") && value.hasSuffix("'")) || (value.hasPrefix("\"") && value.hasSuffix("\"")) {
            value = String(value.dropFirst().dropLast())
        }
        return value
    }

    private func makeURL(_ host: String) -> URL? {
        if host.hasPrefix("http://") || host.hasPrefix("https://") {
            return URL(string: host)
        }
        // 0.0.0.0 监听地址要换成回环才能连
        let normalized = host
            .replacingOccurrences(of: "0.0.0.0", with: "127.0.0.1")
            .replacingOccurrences(of: "[::]", with: "127.0.0.1")
        return URL(string: "http://\(normalized)")
    }

    private func get(_ path: String) -> Data? {
        guard let endpoint, let url = URL(string: path, relativeTo: endpoint) else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = 1.0
        if let secret, !secret.isEmpty {
            request.setValue("Bearer \(secret)", forHTTPHeaderField: "Authorization")
        }

        let semaphore = DispatchSemaphore(value: 0)
        var payload: Data?
        URLSession.shared.dataTask(with: request) { data, response, _ in
            if let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) {
                payload = data
            }
            semaphore.signal()
        }.resume()
        _ = semaphore.wait(timeout: .now() + 1.2)
        return payload
    }
}

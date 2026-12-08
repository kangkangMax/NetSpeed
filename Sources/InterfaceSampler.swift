import Foundation
import Darwin

/// 通过 getifaddrs 读取物理网卡的累计收发字节数。
/// 只统计真实出口网卡，排除 loopback / utun / awdl 等虚拟接口，
/// 这样即使挂了 VPN 或本地代理，显示的仍是网卡上的真实吞吐。
final class InterfaceSampler {

    private static let countedPrefixes = ["en", "pdp_ip", "bridge", "ax"]

    func counters() -> (rx: UInt64, tx: UInt64) {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let first = head else { return (0, 0) }
        defer { freeifaddrs(head) }

        var rx: UInt64 = 0
        var tx: UInt64 = 0
        var cursor: UnsafeMutablePointer<ifaddrs>? = first

        while let ptr = cursor {
            let ifa = ptr.pointee
            if let namePtr = ifa.ifa_name,
               let addr = ifa.ifa_addr,
               addr.pointee.sa_family == UInt8(AF_LINK),
               let data = ifa.ifa_data,
               Self.shouldCount(String(cString: namePtr)) {
                let d = data.assumingMemoryBound(to: if_data.self).pointee
                // ifi_ibytes / ifi_obytes 是 32 位，会回绕；求差值时用 &- 天然正确
                rx &+= UInt64(d.ifi_ibytes)
                tx &+= UInt64(d.ifi_obytes)
            }
            cursor = ifa.ifa_next
        }
        return (rx, tx)
    }

    private static func shouldCount(_ name: String) -> Bool {
        countedPrefixes.contains { name.hasPrefix($0) }
    }
}

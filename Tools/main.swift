import SwiftUI
import AppKit

// 离线渲染 PopoverView 为 PNG，用于视觉校验（不属于 app 本体）

@MainActor
func buildPreview(scheme: ColorScheme) -> NSImage? {
    let monitor = SpeedMonitor()
    let health = NetworkHealth()
    monitor.downRate = 12_480_000
    monitor.upRate = 1_184_000
    monitor.sessionDown = 3_420_000_000
    monitor.sessionUp = 248_000_000
    monitor.perAppActive = true

    let guiApps = NSWorkspace.shared.runningApplications
        .filter { $0.activationPolicy == .regular && $0.localizedName != nil }
        .prefix(3)
    var pids = guiApps.map(\.processIdentifier)
    while pids.count < 5 { pids.append(pids.last ?? 1) }

    monitor.recentApps = [
        AppRate(pid: pids[0], name: "Google Chrome", down: 8_640_000, up: 320_000),
        AppRate(pid: pids[1], name: "微信输入法", down: 2_180_000, up: 148_000),
        AppRate(pid: pids[2], name: "Warp", down: 1_120_000, up: 2_640_000),
        AppRate(pid: pids[3], name: "verge-mihomo", down: 420_000, up: 96_000),
        AppRate(pid: pids[4], name: "node", down: 48_000, up: 12_000)
    ]

    let content = PopoverView(monitor: monitor, health: health)
        .background(scheme == .dark ? Color(red: 0.13, green: 0.13, blue: 0.14)
                                    : Color(red: 0.97, green: 0.97, blue: 0.98))
        .environment(\.colorScheme, scheme)

    let renderer = ImageRenderer(content: content)
    renderer.scale = 2
    return renderer.nsImage
}

@MainActor
func main() {
    for (scheme, path) in [(ColorScheme.light, "/tmp/popover_light.png"),
                           (ColorScheme.dark, "/tmp/popover_dark.png")] {
        guard let image = buildPreview(scheme: scheme),
              let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else {
            print("render failed: \(scheme)")
            continue
        }
        try? png.write(to: URL(fileURLWithPath: path))
        print("rendered \(scheme) \(image.size) -> \(path)")
    }
    exit(0)
}

MainActor.assumeIsolated { main() }

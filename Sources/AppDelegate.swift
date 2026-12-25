import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {

    private var statusItem: NSStatusItem?
    private var popover: NSPopover?
    private let monitor = SpeedMonitor()
    private let health = NetworkHealth()
    private var level: NetworkHealth.Level = .good
    private var lastDown: Double = 0
    private var lastUp: Double = 0

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        // 多屏时状态栏项默认落到「当前活跃屏幕」，先激活一次让它回到主屏
        NSApp.activate(ignoringOtherApps: true)
        setupStatusItem()
        setupPopover()
        monitor.onTotals = { [weak self] down, up in
            self?.updateTitle(down: down, up: up)
        }
        health.onUpdate = { [weak self] level, _ in
            self?.applyHealth(level)
        }
        monitor.start()
        health.start()
        updateTitle(down: 0, up: 0)
    }

    func applicationWillTerminate(_ notification: Notification) {
        monitor.stop()
        health.stop()
    }

    private func applyHealth(_ level: NetworkHealth.Level) {
        self.level = level
        updateTitle(down: lastDown, up: lastUp)
    }

    // MARK: - 状态栏

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            button.target = self
            button.action = #selector(statusButtonClicked)
            button.sendAction(on: [.leftMouseUp])
            button.toolTip = "NetSpeed · 实时网速"
        }
        statusItem = item
    }

    private func updateTitle(down: Double, up: Double) {
        lastDown = down
        lastUp = up
        guard let button = statusItem?.button else { return }
        button.attributedTitle = NSAttributedString(string: "")
        button.image = makeStatusImage(down: down, up: up, level: level)
        button.imagePosition = .imageOnly
        button.toolTip = tooltip(latency: health.latencyMs, level: level)
    }

    private static let slowTint = NSColor(srgbRed: 0.95, green: 0.62, blue: 0.04, alpha: 1)
    private static let badTint = NSColor(srgbRed: 0.92, green: 0.22, blue: 0.16, alpha: 1)

    private func tooltip(latency: Double?, level: NetworkHealth.Level) -> String {
        switch level {
        case .good:
            if let latency { return "NetSpeed · 实时网速 · 响应 \(Int(latency.rounded())) ms" }
            return "NetSpeed · 实时网速"
        case .slow:
            if let latency { return "NetSpeed · 响应偏慢（\(Int(latency.rounded())) ms）" }
            return "NetSpeed · 响应偏慢"
        case .bad:
            if let latency { return "NetSpeed · 响应很慢（\(Int(latency.rounded())) ms）" }
            return "NetSpeed · 网络无响应"
        }
    }

    /// 菜单栏空间紧张，用双行自绘图标把宽度压到约 50pt。
    /// 正常时是模板图（跟随系统深浅色）；异常时改成黄 / 红实体色提示。
    private func makeStatusImage(down: Double, up: Double,
                                 level: NetworkHealth.Level) -> NSImage? {
        let font = NSFont.monospacedDigitSystemFont(ofSize: 9, weight: .medium)
        let tint: NSColor?
        switch level {
        case .good: tint = nil
        case .slow: tint = Self.slowTint
        case .bad: tint = Self.badTint
        }
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: tint ?? NSColor.black
        ]
        let upText = "↑" + Fmt.bare(up)
        let downText = "↓" + Fmt.bare(down)
        let pointWidth = ceil(max(upText.size(withAttributes: attrs).width,
                                  downText.size(withAttributes: attrs).width)) + 1
        let pointHeight: CGFloat = 19

        let scale: CGFloat = 2
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int(ceil(pointWidth * scale)),
            pixelsHigh: Int(ceil(pointHeight * scale)),
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else { return nil }

        // rep.size 与像素数的差异会让 context 自动按 scale 缩放，无需手动 scaleBy
        rep.size = NSSize(width: pointWidth, height: pointHeight)

        NSGraphicsContext.saveGraphicsState()
        guard let ctx = NSGraphicsContext(bitmapImageRep: rep) else {
            NSGraphicsContext.restoreGraphicsState()
            return nil
        }
        NSGraphicsContext.current = ctx
        ctx.cgContext.setShouldSmoothFonts(false)
        downText.draw(at: NSPoint(x: 0, y: 0), withAttributes: attrs)
        upText.draw(at: NSPoint(x: 0, y: 9.5), withAttributes: attrs)
        NSGraphicsContext.restoreGraphicsState()

        let image = NSImage(size: NSSize(width: pointWidth, height: pointHeight))
        image.addRepresentation(rep)
        // 彩色图必须关掉模板模式，否则系统会把颜色抹成单色
        image.isTemplate = (tint == nil)
        return image
    }

    // MARK: - 面板

    private func setupPopover() {
        let popover = NSPopover()
        popover.behavior = .transient
        popover.animates = true
        popover.delegate = self

        let controller = NSHostingController(rootView: PopoverView(monitor: monitor, health: health))
        // 让 popover 高度跟随 SwiftUI 内容，避免底部留白
        controller.sizingOptions = [.preferredContentSize]
        popover.contentViewController = controller
        self.popover = popover
    }

    @objc private func statusButtonClicked() {
        guard let popover, let button = statusItem?.button else { return }
        if popover.isShown {
            popover.performClose(nil)
            return
        }
        NSApp.activate(ignoringOtherApps: true)
        monitor.setPerAppActive(true)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
    }

    func popoverDidClose(_ notification: Notification) {
        monitor.setPerAppActive(false)
    }
}

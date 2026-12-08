import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {

    private var statusItem: NSStatusItem?
    private var popover: NSPopover?
    private let monitor = SpeedMonitor()

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        // 多屏时状态栏项默认落到「当前活跃屏幕」，先激活一次让它回到主屏
        NSApp.activate(ignoringOtherApps: true)
        setupStatusItem()
        setupPopover()
        monitor.onTotals = { [weak self] down, up in
            self?.updateTitle(down: down, up: up)
        }
        monitor.start()
        updateTitle(down: 0, up: 0)
    }

    func applicationWillTerminate(_ notification: Notification) {
        monitor.stop()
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
        guard let button = statusItem?.button else { return }
        button.attributedTitle = NSAttributedString(string: "")
        button.image = makeStatusImage(down: down, up: up)
        button.imagePosition = .imageOnly
    }

    /// 菜单栏空间紧张，用双行自绘图标把宽度压到约 50pt
    private func makeStatusImage(down: Double, up: Double) -> NSImage? {
        let font = NSFont.monospacedDigitSystemFont(ofSize: 9, weight: .medium)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: NSColor.black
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
        image.isTemplate = true
        return image
    }

    // MARK: - 面板

    private func setupPopover() {
        let popover = NSPopover()
        popover.behavior = .transient
        popover.animates = true
        popover.delegate = self

        let controller = NSHostingController(rootView: PopoverView(monitor: monitor))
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

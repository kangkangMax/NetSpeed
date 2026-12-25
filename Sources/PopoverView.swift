import SwiftUI

enum Theme {
    static let down = Color(red: 0.06, green: 0.53, blue: 0.42)
    static let up = Color(red: 0.90, green: 0.47, blue: 0.08)
    static let pin = Color(red: 0.85, green: 0.45, blue: 0.10)
    static let warn = Color(red: 0.85, green: 0.55, blue: 0.04)
    static let bad = Color(red: 0.82, green: 0.20, blue: 0.15)
    static let dim = Color.primary.opacity(0.5)
    static let hairline = Color.primary.opacity(0.08)
}

enum ListMode: String {
    case all, total

    var title: String {
        switch self {
        case .all: return "全部"
        case .total: return "总量"
        }
    }
}

struct PopoverView: View {
    @ObservedObject var monitor: SpeedMonitor
    @ObservedObject var health: NetworkHealth
    // 换了 key：老版本存过 "top5"，沿用旧 key 会把默认值钉在已经不存在的 tab 上
    @AppStorage("listMode2") private var modeRaw = ListMode.all.rawValue
    @StateObject private var pins = PinStore()
    @State private var hoverKey: String?

    private let rowHeight: CGFloat = 36
    /// 列表最多显示几行，超出后滚动
    private let maxSlots = 6

    private var mode: ListMode { ListMode(rawValue: modeRaw) ?? .all }

    /// 当前 tab 的数据来源
    private var modeApps: [AppRate] {
        switch mode {
        case .all: return monitor.recentApps
        case .total: return monitor.totalApps
        }
    }

    /// 进程名 → 行数据。累计视角只收录有流量的进程，用速率视角兜底
    private var indexByName: [String: AppRate] {
        var map: [String: AppRate] = [:]
        for app in modeApps where map[PinStore.key(for: app.name)] == nil {
            map[PinStore.key(for: app.name)] = app
        }
        for app in monitor.recentApps where map[PinStore.key(for: app.name)] == nil {
            map[PinStore.key(for: app.name)] = app
        }
        return map
    }

    /// 置顶行：进程已退出的用占位行，列表位置不会跳
    private var pinnedRows: [AppRate] {
        let map = indexByName
        return pins.items.map { item in
            if let live = map[item.key] { return live }
            return AppRate(pid: -1, name: item.name, down: 0, up: 0)
        }
    }

    private var unpinnedRows: [AppRate] {
        modeApps.filter { !pins.containsKey(PinStore.key(for: $0.name)) }
    }

    private var pinnedCount: Int { pins.items.count }

    /// 置顶永远在最上面，其余按当前 tab 的排序跟在后面
    private var rows: [AppRate] {
        pinnedRows + unpinnedRows
    }

    private var sectionTitle: String {
        switch mode {
        case .all: return "网络活动（\(monitor.recentApps.count)）"
        case .total: return "累计流量（\(monitor.totalApps.count)）"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            divider
            appSection
            divider
            footer
        }
        .frame(width: 336)
        .background(Color(nsColor: .windowBackgroundColor).opacity(0.001))
    }

    private var divider: some View {
        Rectangle()
            .fill(Theme.hairline)
            .frame(height: 1)
    }

    // MARK: 顶部实时速率

    private var header: some View {
        HStack(alignment: .top, spacing: 8) {
            speedBlock(arrow: "arrow.down", title: "下载", value: monitor.downRate,
                       color: Theme.down, alignment: .leading)
            Spacer(minLength: 0)
            latencyBlock
            Spacer(minLength: 0)
            speedBlock(arrow: "arrow.up", title: "上传", value: monitor.upRate,
                       color: Theme.up, alignment: .trailing)
        }
        .padding(.horizontal, 16)
        .padding(.top, 13)
        .padding(.bottom, 12)
    }

    /// 响应耗时：探测目标和读数放一起，颜色与状态栏图标同一口径（正常 / 偏慢黄 / 异常红）
    private var latencyBlock: some View {
        VStack(spacing: 4) {
            targetSwitch
            HStack(spacing: 3) {
                Text("响应")
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(Theme.dim)
                Text(latencyText)
                    .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(latencyColor)
            }
        }
        .padding(.top, 1)
        .help("响应延迟，点上面切换探测目标")
    }

    private var latencyText: String {
        if let ms = health.latencyMs {
            if ms >= 1000 { return String(format: "%.1f s", ms / 1000) }
            return "\(Int(ms.rounded())) ms"
        }
        return health.level == .bad ? "超时" : "—"
    }

    private var latencyColor: Color {
        switch health.level {
        case .good: return Color.primary.opacity(0.7)
        case .slow: return Theme.warn
        case .bad: return Theme.bad
        }
    }

    private func speedBlock(arrow: String, title: String, value: Double,
                            color: Color, alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment, spacing: 4) {
            HStack(spacing: 4) {
                Image(systemName: arrow)
                    .font(.system(size: 9, weight: .bold))
                Text(title)
                    .font(.system(size: 10.5, weight: .medium))
            }
            .foregroundStyle(color)

            Text(Fmt.human(value))
                .font(.system(size: 20, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.primary)
        }
    }

    // MARK: 应用列表

    private var appSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                // 固定宽度，避免切换模式时计数变宽把分段按钮推走
                Text(sectionTitle)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(Theme.dim)
                    .lineLimit(1)
                    .frame(width: 108, alignment: .leading)
                modeSwitch
                Spacer(minLength: 4)
                Text("↓\(mode == .total ? "累计" : "下载")")
                    .font(.system(size: 9.5))
                    .foregroundStyle(Theme.down.opacity(0.85))
                Text("↑\(mode == .total ? "发送" : "上传")")
                    .font(.system(size: 9.5))
                    .foregroundStyle(Theme.up.opacity(0.85))
            }
            .padding(.horizontal, 16)
            .padding(.top, 9)
            .padding(.bottom, 3)

            list
                .padding(.horizontal, 10)
                .padding(.bottom, 8)
        }
    }

    /// 用分段切换而不是 NSMenu：popover 弹出 NSMenu 时会被系统判成「点击外部」而关闭
    private var modeSwitch: some View {
        HStack(spacing: 2) {
            segment(.all, title: ListMode.all.title)
            segment(.total, title: ListMode.total.title)
        }
        .padding(2)
        .background(
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(Theme.hairline)
        )
        .fixedSize()
    }

    private func segment(_ target: ListMode, title: String) -> some View {
        let active = mode == target
        return Button {
            modeRaw = target.rawValue
        } label: {
            Text(title)
                .font(.system(size: 9.5, weight: active ? .semibold : .regular))
                .foregroundStyle(active ? Color.primary : Theme.dim)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(
                    RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                        .fill(active ? Color(nsColor: .controlBackgroundColor) : Color.clear)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// 行数决定列表高度，最多 maxSlots 行；没有数据时留两行骨架
    private var visibleRowCount: Int {
        rows.isEmpty ? 2 : min(rows.count, maxSlots)
    }

    private var list: some View {
        ScrollView(.vertical, showsIndicators: rows.count > maxSlots) {
            LazyVStack(spacing: 0) {
                if rows.isEmpty {
                    emptyRow
                    emptyRow
                } else {
                    ForEach(Array(rows.enumerated()), id: \.element.id) { index, app in
                        appRow(app, pinned: index < pinnedCount)
                            .overlay(alignment: .bottom) {
                                // 置顶组和其余部分之间画一条分隔线，不影响行高
                                if pinnedCount > 0,
                                   index == pinnedCount - 1,
                                   rows.count > pinnedCount {
                                    Rectangle()
                                        .fill(Theme.hairline)
                                        .frame(height: 1)
                                }
                            }
                    }
                }
            }
        }
        .frame(height: rowHeight * CGFloat(visibleRowCount))
    }

    private var peak: Double {
        if mode == .total {
            return max(Double(rows.map(\.totalBytes).max() ?? 1), 1)
        }
        return max(rows.map(\.total).max() ?? 1, 1)
    }

    private func appRow(_ app: AppRate, pinned: Bool) -> some View {
        let info = AppIcons.info(for: app.pid, fallback: app.name)
        let value = mode == .total ? Double(app.totalBytes) : app.total
        let ratio = min(max(value / peak, 0), 1)
        // 置顶行常显图钉，其余行悬停才显形
        let pinVisible = pinned || hoverKey == app.id

        return HStack(spacing: 8) {
            iconView(info)
                .frame(width: 22, height: 22)

            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 4) {
                    Text(info.name)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    if app.hasPid {
                        Text("\(app.pid)")
                            .font(.system(size: 9, design: .monospaced))
                            .foregroundStyle(Theme.dim.opacity(0.65))
                    }
                    Spacer(minLength: 6)
                    rateText(app)
                }
                bar(ratio: ratio)
            }

            pinButton(app, pinned: pinned, visible: pinVisible)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: rowHeight)
        .contentShape(Rectangle())
        .onHover { inside in
            if inside {
                hoverKey = app.id
            } else if hoverKey == app.id {
                hoverKey = nil
            }
        }
    }

    private func pinButton(_ app: AppRate, pinned: Bool, visible: Bool) -> some View {
        Button {
            pins.toggle(name: app.name)
            hoverKey = nil
        } label: {
            Image(systemName: pinned ? "pin.fill" : "pin")
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(pinned ? Theme.pin : Theme.dim.opacity(0.85))
                .frame(width: 14, height: 14)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(visible ? 1 : 0)
        .allowsHitTesting(visible)
        .animation(.easeOut(duration: 0.12), value: visible)
        .help(pinned ? "取消置顶" : "置顶该进程")
    }

    @ViewBuilder
    private func rateText(_ app: AppRate) -> some View {
        if mode == .total {
            HStack(spacing: 0) {
                Text("↓\(Fmt.short(Double(app.totalDown)))")
                    .foregroundStyle(app.totalDown > 0 ? Theme.down : Theme.dim.opacity(0.55))
                Text("  ↑\(Fmt.short(Double(app.totalUp)))")
                    .foregroundStyle(app.totalUp > 0 ? Theme.up : Theme.dim.opacity(0.55))
            }
            .font(.system(size: 9.5, weight: .medium, design: .monospaced))
            .fixedSize()
        } else {
            HStack(spacing: 0) {
                Text("↓\(Fmt.short(app.down))")
                    .foregroundStyle(app.down >= 1 ? Theme.down : Theme.dim.opacity(0.55))
                Text("  ↑\(Fmt.short(app.up))")
                    .foregroundStyle(app.up >= 1 ? Theme.up : Theme.dim.opacity(0.55))
            }
            .font(.system(size: 9.5, weight: .medium, design: .monospaced))
            .fixedSize()
        }
    }

    private func iconView(_ info: AppIcons.Info) -> some View {
        Group {
            if let icon = info.icon {
                Image(nsImage: icon)
                    .renderingMode(.original)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
            } else {
                initialBadge(info.name)
            }
        }
    }

    /// 系统守护进程没有 app 图标，用首字母色块代替
    private func initialBadge(_ name: String) -> some View {
        let palette: [Color] = [.blue, .purple, .teal, .indigo, .orange, .pink, .green]
        var hash = 0
        for scalar in name.unicodeScalars {
            hash = (hash &* 31 &+ Int(scalar.value)) & 0xFFFF
        }
        return Text(String(name.prefix(1)).uppercased())
            .font(.system(size: 10, weight: .bold, design: .rounded))
            .foregroundStyle(.white)
            .frame(width: 22, height: 22)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(palette[hash % palette.count].opacity(0.85))
            )
    }

    private func bar(ratio: Double) -> some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Theme.hairline)
                Capsule()
                    .fill(
                        LinearGradient(
                            colors: [Theme.down, Theme.down.opacity(0.45)],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(width: ratio > 0 ? max(2, geo.size.width * ratio) : 0)
            }
        }
        .frame(height: 3)
    }

    private var emptyRow: some View {
        HStack(spacing: 9) {
            RoundedRectangle(cornerRadius: 5)
                .fill(Theme.hairline)
                .frame(width: 22, height: 22)
            VStack(alignment: .leading, spacing: 5) {
                RoundedRectangle(cornerRadius: 3)
                    .fill(Theme.hairline)
                    .frame(height: 8)
                    .frame(maxWidth: 90, alignment: .leading)
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(Theme.hairline)
                    .frame(height: 3)
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 5)
        .frame(height: rowHeight)
        .opacity(monitor.perAppActive ? 0.9 : 0.6)
    }

    // MARK: 底部

    private var footer: some View {
        HStack(spacing: 8) {
            Text("本次 ↓\(Fmt.bytes(monitor.sessionDown))  ↑\(Fmt.bytes(monitor.sessionUp))")
                .font(.system(size: 9.5, design: .monospaced))
                .foregroundStyle(Theme.dim)
            Spacer(minLength: 0)
            if pins.items.isEmpty {
                Text("悬停行可置顶")
                    .font(.system(size: 9.5))
                    .foregroundStyle(Theme.dim.opacity(0.8))
                Spacer(minLength: 0)
            }
            Button {
                NSApp.terminate(nil)
            } label: {
                Text("退出")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(Theme.dim)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }

    /// 探测目标：百度（国内直连）/ Google（国际线路）
    private var targetSwitch: some View {
        HStack(spacing: 2) {
            targetSegment(.baidu, title: NetworkHealth.Target.baidu.title)
            targetSegment(.google, title: NetworkHealth.Target.google.title)
        }
        .padding(2)
        .background(
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(Theme.hairline)
        )
        .fixedSize()
    }

    private func targetSegment(_ target: NetworkHealth.Target, title: String) -> some View {
        let active = health.target == target
        return Button {
            health.select(target)
        } label: {
            Text(title)
                .font(.system(size: 9, weight: active ? .semibold : .regular))
                .foregroundStyle(active ? Color.primary : Theme.dim)
                .padding(.horizontal, 4)
                .padding(.vertical, 1)
                .background(
                    RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                        .fill(active ? Color(nsColor: .controlBackgroundColor) : Color.clear)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("用\(title)测响应延迟")
    }
}

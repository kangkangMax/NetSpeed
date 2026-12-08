import SwiftUI

enum Theme {
    static let down = Color(red: 0.06, green: 0.53, blue: 0.42)
    static let up = Color(red: 0.90, green: 0.47, blue: 0.08)
    static let dim = Color.primary.opacity(0.5)
    static let hairline = Color.primary.opacity(0.08)
}

enum ListMode: String {
    case top5, all, total

    var title: String {
        switch self {
        case .top5: return "前 5"
        case .all: return "全部"
        case .total: return "总量"
        }
    }
}

struct PopoverView: View {
    @ObservedObject var monitor: SpeedMonitor
    @AppStorage("listMode") private var modeRaw = ListMode.top5.rawValue

    private let rowHeight: CGFloat = 36
    private let visibleSlots = 5

    private var mode: ListMode { ListMode(rawValue: modeRaw) ?? .top5 }

    private var rows: [AppRate] {
        switch mode {
        case .top5: return Array(monitor.recentApps.prefix(visibleSlots))
        case .all: return monitor.recentApps
        case .total: return monitor.totalApps
        }
    }

    private var sectionTitle: String {
        switch mode {
        case .top5: return "网络活动"
        case .all: return "网络活动（\(monitor.recentApps.count)）"
        case .total: return "累计流量"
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
        HStack(alignment: .top, spacing: 12) {
            speedBlock(arrow: "arrow.down", title: "下载", value: monitor.downRate,
                       color: Theme.down, alignment: .leading)
            Spacer(minLength: 0)
            speedBlock(arrow: "arrow.up", title: "上传", value: monitor.upRate,
                       color: Theme.up, alignment: .trailing)
        }
        .padding(.horizontal, 16)
        .padding(.top, 13)
        .padding(.bottom, 12)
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
            segment(.top5, title: ListMode.top5.title)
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

    private var list: some View {
        ScrollView(.vertical, showsIndicators: false) {
            LazyVStack(spacing: 0) {
                if rows.isEmpty {
                    emptyRow
                } else {
                    ForEach(rows) { app in
                        appRow(app)
                    }
                    if mode == .top5 {
                        let filler = max(0, visibleSlots - rows.count)
                        ForEach(0..<filler, id: \.self) { _ in
                            emptyRow
                        }
                    }
                }
            }
        }
        .frame(height: rowHeight * CGFloat(visibleSlots))
    }

    private var peak: Double {
        if mode == .total {
            return max(Double(rows.map(\.totalBytes).max() ?? 1), 1)
        }
        return max(rows.map(\.total).max() ?? 1, 1)
    }

    private func appRow(_ app: AppRate) -> some View {
        let info = AppIcons.info(for: app.pid, fallback: app.name)
        let value = mode == .total ? Double(app.totalBytes) : app.total
        let ratio = min(max(value / peak, 0), 1)

        return HStack(spacing: 9) {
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
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 5)
        .frame(height: rowHeight)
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
}

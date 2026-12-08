import SwiftUI

enum Theme {
    static let down = Color(red: 0.06, green: 0.53, blue: 0.42)
    static let up = Color(red: 0.90, green: 0.47, blue: 0.08)
    static let dim = Color.primary.opacity(0.5)
    static let hairline = Color.primary.opacity(0.08)
}

struct PopoverView: View {
    @ObservedObject var monitor: SpeedMonitor

    private let rowSlots = 5

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            divider
            appSection
            divider
            footer
        }
        .frame(width: 330)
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

    // MARK: 应用排行

    private var appSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Text("网络使用最高的应用")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(Theme.dim)
                Spacer(minLength: 4)
                Text("↓下载")
                    .font(.system(size: 9.5))
                    .foregroundStyle(Theme.down.opacity(0.85))
                Text("↑上传")
                    .font(.system(size: 9.5))
                    .foregroundStyle(Theme.up.opacity(0.85))
            }
            .padding(.horizontal, 16)
            .padding(.top, 10)
            .padding(.bottom, 4)

            VStack(spacing: 0) {
                ForEach(0..<rowSlots, id: \.self) { index in
                    if index < rows.count {
                        appRow(rows[index])
                    } else {
                        emptyRow
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 8)
        }
    }

    private var rows: [AppRate] {
        Array(monitor.topApps.prefix(rowSlots))
    }

    private var peak: Double {
        max(rows.map(\.total).max() ?? 1, 1)
    }

    private func appRow(_ app: AppRate) -> some View {
        let info = AppIcons.info(for: app.pid, fallback: app.name)
        let ratio = min(max(app.total / peak, 0), 1)

        return HStack(spacing: 9) {
            iconView(info)
                .frame(width: 22, height: 22)

            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 0) {
                    Text(info.name)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: 6)
                    Text("↓\(Fmt.short(app.down))")
                        .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(Theme.down)
                    Text("  ↑\(Fmt.short(app.up))")
                        .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(Theme.up)
                }
                bar(ratio: ratio)
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 5)
        .frame(height: 36)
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
                    .frame(width: max(2, geo.size.width * ratio))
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
        .frame(height: 36)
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

import Foundation
import Combine

/// 置顶进程。按「归一化进程名」持久化而不是 pid —— pid 每次启动都会变，
/// 进程名对同一个可执行文件是稳定的。
final class PinStore: ObservableObject {

    struct Item: Codable, Equatable, Identifiable {
        /// 匹配键（归一化后的进程名）
        let key: String
        /// 展示名，进程退出后用它占位
        var name: String
        var id: String { key }
    }

    private static let defaultsKey = "pinnedApps"

    /// 按用户置顶的先后顺序保存
    @Published private(set) var items: [Item] = []

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        load()
    }

    /// nettop 会给 "Google Chrome H" 这类截断名，去空格和点后仍能稳定匹配
    static func key(for name: String) -> String {
        name.lowercased()
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: ".", with: "")
    }

    func containsKey(_ key: String) -> Bool {
        items.contains { $0.key == key }
    }

    func contains(_ name: String) -> Bool {
        containsKey(Self.key(for: name))
    }

    /// 置顶顺序，未置顶返回 nil
    func rank(ofKey key: String) -> Int? {
        items.firstIndex { $0.key == key }
    }

    func toggle(name: String) {
        let k = Self.key(for: name)
        if let idx = items.firstIndex(where: { $0.key == k }) {
            items.remove(at: idx)
        } else {
            guard items.count < 8 else { return }
            items.append(Item(key: k, name: name))
        }
        save()
    }

    private func load() {
        guard let data = defaults.data(forKey: Self.defaultsKey),
              let decoded = try? JSONDecoder().decode([Item].self, from: data)
        else { return }
        items = decoded
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(items) else { return }
        defaults.set(data, forKey: Self.defaultsKey)
    }
}

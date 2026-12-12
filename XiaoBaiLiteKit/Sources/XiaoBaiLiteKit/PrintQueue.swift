import Foundation

/// 串行打印队列。
///
/// 打印机一次只吃一个任务，并发提交只会让固件返回 `server-error-busy`，
/// 所以这里做成 actor：入队随便入，真正下发由 `drain` 一个个来。
///
/// 故意不碰网络——具体怎么打由调用方给的 handler 决定，这样单元测试能
/// 用假 handler 把「顺序、失败继续、取消」三件事测干净。
public actor PrintQueue {

    public struct Item: Identifiable, Sendable {
        public let id: UUID
        public let name: String
        public let data: Data
        public let mimeType: String
        public let settings: PrintSettings
        /// 原始文件路径，只用来写历史，不参与传输。
        public let sourcePath: String?

        public init(
            id: UUID = UUID(),
            name: String,
            data: Data,
            mimeType: String,
            settings: PrintSettings,
            sourcePath: String? = nil
        ) {
            self.id = id
            self.name = name
            self.data = data
            self.mimeType = mimeType
            self.settings = settings
            self.sourcePath = sourcePath
        }
    }

    public enum Result: Sendable {
        case ok(String)
        case failed(String)

        public var isOK: Bool {
            if case .ok = self { return true }
            return false
        }

        public var text: String {
            switch self {
            case .ok(let s), .failed(let s): return s
            }
        }
    }

    private var pending: [Item] = []
    private var canceled = false

    public init() {}

    public func enqueue(_ item: Item) {
        pending.append(item)
    }

    public func enqueue(contentsOf items: [Item]) {
        pending.append(contentsOf: items)
    }

    public func pendingCount() -> Int { pending.count }

    public func cancelAll() {
        canceled = true
        pending.removeAll()
    }

    /// 清掉取消标记，允许下一次 drain。
    public func reset() {
        canceled = false
    }

    /// 依次处理队列里的任务，返回每个任务的结果。
    ///
    /// 单个任务失败**不中断**队列——批量打十张照片，第三张坏了不该把后面七张扔掉。
    public func drain(using handler: @Sendable (Item) async -> Result) async -> [(id: UUID, name: String, result: Result)] {
        var results: [(id: UUID, name: String, result: Result)] = []

        while !pending.isEmpty {
            if canceled {
                pending.removeAll()
                break
            }
            let item = pending.removeFirst()
            let result = await handler(item)
            results.append((id: item.id, name: item.name, result: result))
        }

        return results
    }
}

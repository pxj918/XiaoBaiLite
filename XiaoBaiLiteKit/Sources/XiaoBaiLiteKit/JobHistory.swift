import Foundation

/// 一条打印记录。
///
/// 只存元数据，不存文件本体——历史里攒几十份 PDF 会把沙盒撑爆。
/// 「重打」时按 `filePath` 回去找原文件，找不到就提示重新选。
public struct PrintJobRecord: Identifiable, Hashable, Codable, Sendable {

    public enum Outcome: String, Codable, Sendable, CaseIterable {
        case queued = "排队中"
        case sent = "已下发"
        case completed = "已完成"
        case failed = "失败"
        case canceled = "已取消"

        public var isTerminal: Bool {
            switch self {
            case .completed, .failed, .canceled: return true
            case .queued, .sent: return false
            }
        }
    }

    public enum Channel: String, Codable, Sendable, CaseIterable {
        case ipp = "IPP"
        case raw = "RAW 9100"
    }

    public let id: UUID
    public var printerName: String
    public var printerHost: String
    public var fileName: String
    public var filePath: String?
    public var byteCount: Int
    public var mimeType: String
    public var channel: Channel
    /// 打印机返回的单号，RAW 通道永远没有。
    public var jobID: Int?
    public var outcome: Outcome
    public var message: String
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        id: UUID = UUID(),
        printerName: String,
        printerHost: String,
        fileName: String,
        filePath: String? = nil,
        byteCount: Int,
        mimeType: String,
        channel: Channel,
        jobID: Int? = nil,
        outcome: Outcome = .queued,
        message: String = "",
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.printerName = printerName
        self.printerHost = printerHost
        self.fileName = fileName
        self.filePath = filePath
        self.byteCount = byteCount
        self.mimeType = mimeType
        self.channel = channel
        self.jobID = jobID
        self.outcome = outcome
        self.message = message
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    public var sizeText: String {
        ByteCountFormatter.string(fromByteCount: Int64(byteCount), countStyle: .file)
    }

    public var summary: String {
        var parts: [String] = []
        if let jobID { parts.append("#\(jobID)") }
        parts.append(channel.rawValue)
        parts.append(sizeText)
        parts.append(outcome.rawValue)
        return parts.joined(separator: " · ")
    }
}

/// 历史仓库。纯值类型，好存好测。
public struct JobHistoryStore: Codable, Sendable {

    public private(set) var records: [PrintJobRecord]
    /// 最多留多少条，超了从最老的开始丢。
    public var capacity: Int

    public init(capacity: Int = 300, records: [PrintJobRecord] = []) {
        self.capacity = capacity
        self.records = Array(records.prefix(capacity))
    }

    /// 新记录插到最前面，返回它的 id。
    @discardableResult
    public mutating func insert(_ record: PrintJobRecord) -> UUID {
        records.insert(record, at: 0)
        trim()
        return record.id
    }

    public mutating func update(id: UUID, _ body: (inout PrintJobRecord) -> Void) {
        guard let index = records.firstIndex(where: { $0.id == id }) else { return }
        body(&records[index])
        records[index].updatedAt = Date()
    }

    public mutating func remove(id: UUID) {
        records.removeAll { $0.id == id }
    }

    public mutating func clear() {
        records.removeAll()
    }

    public func recent(_ count: Int) -> [PrintJobRecord] {
        Array(records.prefix(max(0, count)))
    }

    public var unfinishedCount: Int {
        records.filter { !$0.outcome.isTerminal }.count
    }

    private mutating func trim() {
        if records.count > capacity {
            records.removeLast(records.count - capacity)
        }
    }

    // MARK: - 序列化

    public func encoded() throws -> Data {
        try JSONEncoder().encode(self)
    }

    public static func decoded(from data: Data) throws -> JobHistoryStore {
        try JSONDecoder().decode(JobHistoryStore.self, from: data)
    }
}

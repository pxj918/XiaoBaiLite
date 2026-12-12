import Foundation

/// 打印链路里能出错的所有环节。
public struct PrintError: Error, LocalizedError, CustomStringConvertible, Sendable {

    public enum Kind: String, Sendable {
        case badURL = "地址不合法"
        case transport = "网络请求失败"
        case http = "HTTP 状态异常"
        case notIPP = "响应不是 IPP"
        case ipp = "打印机返回错误"
        case decoding = "响应解析失败"
        case localFile = "读取文件失败"
        case precondition = "前置条件不满足"
        case raw = "RAW 9100 发送失败"
        case scan = "扫描失败"
    }

    public let kind: Kind
    public let message: String
    public let underlying: String?

    public init(_ kind: Kind, _ message: String, underlying: Error? = nil) {
        self.kind = kind
        self.message = message
        self.underlying = underlying?.localizedDescription
    }

    public var errorDescription: String? { description }

    public var description: String {
        var s = "[\(kind.rawValue)] \(message)"
        if let underlying { s += " —— \(underlying)" }
        return s
    }

    // MARK: - 从 HTTP 响应构造

    public static func fromHTTP(status: Int, data: Data) -> PrintError {
        let preview = String(decoding: data.prefix(160), as: UTF8.self)
            .replacingOccurrences(of: "\n", with: " ")
        return PrintError(.http, "HTTP \(status)：\(preview.isEmpty ? "（空响应）" : preview)")
    }

    public static func fromIPP(_ response: IPPResponse) -> PrintError {
        PrintError(.ipp, "\(response.status.displayName)（0x\(String(format: "%04X", response.status.code))）：\(response.statusMessage)")
    }
}

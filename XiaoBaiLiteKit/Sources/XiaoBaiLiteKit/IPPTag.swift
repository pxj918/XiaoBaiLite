import Foundation

/// IPP/1.1 的标签、操作码与状态码。
///
/// 数值全部来自 RFC 8010（编码）与 RFC 8011（语义）。注释里的十六进制是抓包时
/// 实际看到的字节，改代码时对着核对，别凭记忆。
public enum IPPTag {

    // MARK: - 分隔标签（< 0x10）
    //
    // 一个 IPP 报文由若干「属性组」串成，每组以一个分隔标签开头。
    // 0x03 之后剩余的全部字节是文档数据本身。

    public static let operationAttributes: UInt8 = 0x01
    public static let jobAttributes: UInt8 = 0x02
    public static let endOfAttributes: UInt8 = 0x03
    public static let printerAttributes: UInt8 = 0x04
    public static let unsupportedAttributes: UInt8 = 0x05
    public static let subscriptionAttributes: UInt8 = 0x06
    public static let eventNotificationAttributes: UInt8 = 0x07
    public static let resourceAttributes: UInt8 = 0x08
    public static let documentAttributes: UInt8 = 0x09
    public static let systemAttributes: UInt8 = 0x0A

    // MARK: - 值标签（>= 0x10）

    public static let unsupported: UInt8 = 0x10
    public static let defaultValue: UInt8 = 0x11
    public static let unknown: UInt8 = 0x12
    public static let noValue: UInt8 = 0x13

    public static let integer: UInt8 = 0x21
    public static let boolean: UInt8 = 0x22
    public static let enumeration: UInt8 = 0x23

    public static let octetString: UInt8 = 0x30
    public static let dateTime: UInt8 = 0x31
    public static let resolution: UInt8 = 0x32
    public static let rangeOfInteger: UInt8 = 0x33
    public static let begCollection: UInt8 = 0x34
    public static let textWithLanguage: UInt8 = 0x35
    public static let nameWithLanguage: UInt8 = 0x36
    public static let endCollection: UInt8 = 0x37

    public static let textWithoutLanguage: UInt8 = 0x41
    public static let nameWithoutLanguage: UInt8 = 0x42
    public static let keyword: UInt8 = 0x44
    public static let uri: UInt8 = 0x45
    public static let uriScheme: UInt8 = 0x46
    public static let charset: UInt8 = 0x47
    public static let naturalLanguage: UInt8 = 0x48
    public static let mimeMediaType: UInt8 = 0x49
    public static let memberAttrName: UInt8 = 0x4A

    /// 分隔标签判定：小于 0x10 的是组分隔符，不是值。
    public static func isDelimiter(_ tag: UInt8) -> Bool { tag < 0x10 }
}

/// IPP 操作码。只列本工程用得到的。
public enum IPPOperation: UInt16, Sendable {
    case printJob = 0x0002
    case validateJob = 0x0004
    case createJob = 0x0005
    case sendDocument = 0x0006
    case cancelJob = 0x0008
    case getJobAttributes = 0x0009
    case getJobs = 0x000A
    case getPrinterAttributes = 0x000B
}

/// IPP 状态码。`< 0x0100` 即成功。
public struct IPPStatus: Equatable, Sendable {

    public let code: UInt16

    public init(code: UInt16) {
        self.code = code
    }

    public var isSuccess: Bool { code < 0x0100 }

    /// 服务端返回的 `status-message` 更具体，但常常是空的，所以这里给个兜底名字。
    public var displayName: String {
        switch code {
        case 0x0000: return "successful-ok"
        case 0x0001: return "successful-ok-ignored-or-substituted-attributes"
        case 0x0002: return "successful-ok-conflicting-attributes"
        case 0x0400: return "client-error-bad-request"
        case 0x0401: return "client-error-forbidden"
        case 0x0402: return "client-error-not-authenticated"
        case 0x0403: return "client-error-not-authorized"
        case 0x0404: return "client-error-not-possible"
        case 0x0405: return "client-error-timeout"
        case 0x0406: return "client-error-not-found"
        case 0x0407: return "client-error-gone"
        case 0x0408: return "client-error-request-entity-too-large"
        case 0x0409: return "client-error-request-value-too-long"
        case 0x040A: return "client-error-document-format-not-supported"
        case 0x040B: return "client-error-attributes-or-values-not-supported"
        case 0x040C: return "client-error-uri-scheme-not-supported"
        case 0x040D: return "client-error-charset-not-supported"
        case 0x040E: return "client-error-conflicting-attributes"
        case 0x040F: return "client-error-compression-not-supported"
        case 0x0410: return "client-error-compression-error"
        case 0x0411: return "client-error-document-format-error"
        case 0x0412: return "client-error-document-access-error"
        case 0x0500: return "server-error-internal-error"
        case 0x0501: return "server-error-operation-not-supported"
        case 0x0502: return "server-error-service-unavailable"
        case 0x0503: return "server-error-version-not-supported"
        case 0x0504: return "server-error-device-error"
        case 0x0505: return "server-error-temporary-error"
        case 0x0506: return "server-error-not-accepting-jobs"
        case 0x0507: return "server-error-busy"
        case 0x0508: return "server-error-job-canceled"
        case 0x0509: return "server-error-multiple-document-jobs-not-supported"
        default: return String(format: "ipp-status-0x%04X", code)
        }
    }
}

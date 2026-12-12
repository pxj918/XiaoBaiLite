import Foundation

/// 一台可打印设备。既可以从 Bonjour 发现来，也可以手输 IP 加进来。
public struct Printer: Identifiable, Hashable, Codable, Sendable {

    public enum Source: String, Codable, Sendable {
        case bonjour = "Bonjour"
        case manual = "手动添加"
    }

    public let id: String
    public var name: String
    public var host: String
    public var port: Int
    /// IPP 资源路径，Bonjour 的 TXT 里 `rp` 字段给的就是它，通常是 `ipp/print`。
    public var resourcePath: String
    public var useTLS: Bool
    public var source: Source
    /// Bonjour 实例名，TXT 里 `ty` 字段常带型号。
    public var model: String
    /// 从 Get-Printer-Attributes 拿到的能力集，没查过就是 nil。
    public var capabilities: PrinterCapabilities?

    public init(
        id: String,
        name: String,
        host: String,
        port: Int = 631,
        resourcePath: String = "ipp/print",
        useTLS: Bool = false,
        source: Source = .manual,
        model: String = "",
        capabilities: PrinterCapabilities? = nil
    ) {
        self.id = id
        self.name = name
        self.host = host
        self.port = port
        self.resourcePath = resourcePath
        self.useTLS = useTLS
        self.source = source
        self.model = model
        self.capabilities = capabilities
    }

    /// 规范化后的 IPP URI，`printer-uri` 操作属性就用它。
    public var ippURI: String {
        let scheme = useTLS ? "ipps" : "ipp"
        let path = resourcePath.hasPrefix("/") ? resourcePath : "/" + resourcePath
        return "\(scheme)://\(host):\(port)\(path)"
    }

    /// 实际发 HTTP 请求用的 URL。
    public var httpURL: URL? {
        let scheme = useTLS ? "https" : "http"
        let path = resourcePath.hasPrefix("/") ? resourcePath : "/" + resourcePath
        return URL(string: "\(scheme)://\(host):\(port)\(path)")
    }

    public var displayTarget: String {
        host.contains(":") ? "[\(host)]:\(port)" : "\(host):\(port)"
    }
}

/// 打印机自报的能力集。全部字段都可能缺，缺了就用兜底。
public struct PrinterCapabilities: Hashable, Codable, Sendable {

    public var makeAndModel: String?
    /// 0=idle 3=idle, 4=processing, 5=stopped
    public var state: Int?
    public var stateReasons: [String]
    public var documentFormats: [String]
    public var mediaSupported: [String]
    public var mediaDefault: String?
    public var sidesSupported: [String]
    public var colorModesSupported: [String]
    public var printQualitySupported: [String]
    public var copiesSupported: ClosedRange<Int>?
    public var acceptJobs: Bool
    /// 墨盒 / 硒鼓余量。取不到就是空数组。
    public var supplies: [PrinterSupply]

    public init(
        makeAndModel: String? = nil,
        state: Int? = nil,
        stateReasons: [String] = [],
        documentFormats: [String] = [],
        mediaSupported: [String] = [],
        mediaDefault: String? = nil,
        sidesSupported: [String] = [],
        colorModesSupported: [String] = [],
        printQualitySupported: [String] = [],
        copiesSupported: ClosedRange<Int>? = nil,
        acceptJobs: Bool = true,
        supplies: [PrinterSupply] = []
    ) {
        self.makeAndModel = makeAndModel
        self.state = state
        self.stateReasons = stateReasons
        self.documentFormats = documentFormats
        self.mediaSupported = mediaSupported
        self.mediaDefault = mediaDefault
        self.sidesSupported = sidesSupported
        self.colorModesSupported = colorModesSupported
        self.printQualitySupported = printQualitySupported
        self.copiesSupported = copiesSupported
        self.acceptJobs = acceptJobs
        self.supplies = supplies
    }

    public var stateText: String {
        switch state {
        case 3: return "空闲"
        case 4: return "打印中"
        case 5: return "已停止"
        default: return "未知"
        }
    }

    public var supportsPDF: Bool {
        documentFormats.contains { $0 == "application/pdf" }
    }

    /// 从 Get-Printer-Attributes 的响应解析。
    public init(response: IPPResponse) {
        let g = response.printerGroup ?? IPPGroup(delimiter: IPPTag.printerAttributes, attributes: [])

        self.makeAndModel = g.value("printer-make-and-model")?.values.first?.stringValue
        self.state = g.value("printer-state")?.values.first?.intValue
        self.stateReasons = g.value("printer-state-reasons")?.values.compactMap(\.stringValue) ?? []
        self.documentFormats = g.value("document-format-supported")?.values.compactMap(\.stringValue) ?? []
        self.mediaSupported = g.value("media-supported")?.values.compactMap(\.stringValue) ?? []
        self.mediaDefault = g.value("media-default")?.values.first?.stringValue
        self.sidesSupported = g.value("sides-supported")?.values.compactMap(\.stringValue) ?? []
        self.colorModesSupported = g.value("print-color-mode-supported")?.values.compactMap(\.stringValue) ?? []
        self.printQualitySupported = g.value("print-quality-supported")?.values.compactMap(\.stringValue) ?? []

        if let range = g.value("copies-supported")?.values.first {
            // 范围值解码器没实现，退化成「至少支持 1 份」
            _ = range
            self.copiesSupported = 1...99
        } else {
            self.copiesSupported = 1...99
        }

        if let accepting = g.value("printer-is-accepting-jobs")?.values.first?.boolValue {
            self.acceptJobs = accepting
        } else {
            self.acceptJobs = true
        }

        self.supplies = PrinterSupply.list(from: response)
    }
}

/// 打印任务的结果。
public struct PrintJobResult: Sendable {
    public let jobID: Int?
    public let jobURI: String?
    public let jobName: String?
    public let jobState: Int?
    public let raw: IPPResponse?

    public init(response: IPPResponse) {
        self.jobID = response.jobGroup?.value("job-id")?.values.first?.intValue
            ?? response.int("job-id")
        self.jobURI = response.jobGroup?.value("job-uri")?.values.first?.stringValue
            ?? response.string("job-uri")
        self.jobName = response.jobGroup?.value("job-name")?.values.first?.stringValue
            ?? response.string("job-name")
        self.jobState = response.jobGroup?.value("job-state")?.values.first?.intValue
            ?? response.int("job-state")
        self.raw = response
    }

    /// 从 Get-Jobs 返回的某一个 job-attributes 组构造。
    public init(group: IPPGroup) {
        self.jobID = group.value("job-id")?.values.first?.intValue
        self.jobURI = group.value("job-uri")?.values.first?.stringValue
        self.jobName = group.value("job-name")?.values.first?.stringValue
        self.jobState = group.value("job-state")?.values.first?.intValue
        self.raw = nil
    }

    public var jobStateText: String {
        switch jobState {
        case 3: return "pending（排队中）"
        case 4: return "pending-held（挂起）"
        case 5: return "processing（处理中）"
        case 6: return "processing-stopped"
        case 7: return "canceled（已取消）"
        case 8: return "aborted（异常中止）"
        case 9: return "completed（已完成）"
        default: return jobState.map { "state-\($0)" } ?? "未知"
        }
    }
}

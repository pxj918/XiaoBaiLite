import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// IPP 客户端。
///
/// 用 `actor` 是为了让 `requestID` 自增在并发下安全——同时点两次打印不能拿到同一个 ID。
public actor IPPClient {

    private let session: URLSession
    private var nextRequestID: Int32 = 1

    public init(session: URLSession = .shared) {
        self.session = session
    }

    private func takeRequestID() -> Int32 {
        let id = nextRequestID
        nextRequestID = nextRequestID &+ 1
        if nextRequestID <= 0 { nextRequestID = 1 }
        return id
    }

    // MARK: - 查询能力

    /// Get-Printer-Attributes（操作码 0x000B）。
    ///
    /// `requested-attributes` 显式列出要什么，不然有的打印机会返回几百条属性、
    /// 响应几十 KB，手机上解析起来很慢。
    public func fetchCapabilities(for printer: Printer) async throws -> PrinterCapabilities {
        let operationAttributes: [IPPAttribute] = [
            .charset("attributes-charset", "utf-8"),
            .language("attributes-natural-language", "zh-cn"),
            .uri("printer-uri", printer.ippURI),
            .keywords("requested-attributes", [
                "printer-make-and-model",
                "printer-state",
                "printer-state-reasons",
                "printer-is-accepting-jobs",
                "document-format-supported",
                "document-format-default",
                "media-supported",
                "media-default",
                "sides-supported",
                "print-color-mode-supported",
                "print-quality-supported",
                "copies-supported"
            ])
        ]

        let request = IPPRequest(
            operation: .getPrinterAttributes,
            requestID: takeRequestID(),
            groups: [.operation(operationAttributes)]
        )

        let response = try await send(request, to: printer)
        try Self.ensureSuccess(response)
        return PrinterCapabilities(response: response)
    }

    // MARK: - 提交打印任务

    /// Print-Job（操作码 0x0002）。
    ///
    /// 文档字节直接拼在报文尾部，一次 HTTP POST 完成「建单 + 传文件 + 下发」。
    /// 打印机支持 `application/pdf` 就直接发 PDF，这是最稳的格式。
    public func printJob(
        data: Data,
        mimeType: String,
        settings: PrintSettings,
        jobName: String,
        on printer: Printer
    ) async throws -> PrintJobResult {

        guard !data.isEmpty else {
            throw PrintError(.precondition, "文档内容为空")
        }
        guard printer.capabilities?.acceptJobs ?? true else {
            throw PrintError(.precondition, "打印机当前不接受任务")
        }

        var operationAttributes: [IPPAttribute] = [
            .charset("attributes-charset", "utf-8"),
            .language("attributes-natural-language", "zh-cn"),
            .uri("printer-uri", printer.ippURI),
            .nameValue("requesting-user-name", "XiaoBaiLite"),
            .nameValue("job-name", jobName),
            .mime("document-format", mimeType)
        ]

        // 打印机自报支持哪些格式，就挑一个双方都认的。
        // 如果自报里没有 PDF，但仍声明了 octet-stream，退回 octet-stream。
        if let caps = printer.capabilities, !caps.documentFormats.isEmpty {
            let supported = Set(caps.documentFormats)
            if !supported.contains(mimeType) {
                if supported.contains("application/octet-stream") {
                    operationAttributes.removeAll { $0.name == "document-format" }
                    operationAttributes.append(.mime("document-format", "application/octet-stream"))
                } else if !supported.contains("application/pdf") && !supported.contains("*/*") {
                    throw PrintError(
                        .precondition,
                        "打印机不支持 \(mimeType)，它支持：\(caps.documentFormats.joined(separator: ", "))"
                    )
                }
            }
        }

        let request = IPPRequest(
            operation: .printJob,
            requestID: takeRequestID(),
            groups: [
                .operation(operationAttributes),
                .job(settings.jobAttributes())
            ],
            data: data
        )

        let response = try await send(request, to: printer)
        try Self.ensureSuccess(response)
        return PrintJobResult(response: response)
    }

    /// Get-Job-Attributes（0x0009），查单号状态。
    public func jobStatus(jobID: Int, on printer: Printer) async throws -> IPPResponse {
        let operationAttributes: [IPPAttribute] = [
            .charset("attributes-charset", "utf-8"),
            .language("attributes-natural-language", "zh-cn"),
            .uri("printer-uri", printer.ippURI),
            .integer("job-id", Int32(jobID)),
            .keywords("requested-attributes", ["job-state", "job-state-reasons", "job-impressions-completed"])
        ]

        let request = IPPRequest(
            operation: .getJobAttributes,
            requestID: takeRequestID(),
            groups: [.operation(operationAttributes)]
        )

        let response = try await send(request, to: printer)
        try Self.ensureSuccess(response)
        return response
    }

    // MARK: - 队列操作

    /// Get-Jobs（0x000A）。`whichJobs` 取 `not-completed` 只拿还在队列里的。
    public func getJobs(
        on printer: Printer,
        whichJobs: String = "not-completed",
        limit: Int = 20
    ) async throws -> [PrintJobResult] {

        let operationAttributes: [IPPAttribute] = [
            .charset("attributes-charset", "utf-8"),
            .language("attributes-natural-language", "zh-cn"),
            .uri("printer-uri", printer.ippURI),
            .nameValue("requesting-user-name", "XiaoBaiLite"),
            .keywords("which-jobs", [whichJobs]),
            .integer("limit", Int32(max(1, limit))),
            .keywords("requested-attributes", [
                "job-id", "job-uri", "job-name", "job-state", "job-state-reasons",
                "job-impressions-completed", "time-at-creation"
            ])
        ]

        let request = IPPRequest(
            operation: .getJobs,
            requestID: takeRequestID(),
            groups: [.operation(operationAttributes)]
        )

        let response = try await send(request, to: printer)
        try Self.ensureSuccess(response)
        return response.jobGroups.map { PrintJobResult(group: $0) }
    }

    /// Cancel-Job（0x0008）。只能取消还排在队列里的，已经开始出纸的取消不掉。
    public func cancelJob(jobID: Int, on printer: Printer) async throws -> IPPResponse {
        let operationAttributes: [IPPAttribute] = [
            .charset("attributes-charset", "utf-8"),
            .language("attributes-natural-language", "zh-cn"),
            .uri("printer-uri", printer.ippURI),
            .nameValue("requesting-user-name", "XiaoBaiLite"),
            .integer("job-id", Int32(jobID))
        ]

        let request = IPPRequest(
            operation: .cancelJob,
            requestID: takeRequestID(),
            groups: [.operation(operationAttributes)]
        )

        let response = try await send(request, to: printer)
        try Self.ensureSuccess(response)
        return response
    }

    // MARK: - 传输

    private func send(_ request: IPPRequest, to printer: Printer) async throws -> IPPResponse {
        guard let url = printer.httpURL else {
            throw PrintError(.badURL, "无法构造 URL：\(printer.displayTarget) \(printer.resourcePath)")
        }

        var urlRequest = URLRequest(url: url)
        urlRequest.httpMethod = "POST"
        urlRequest.setValue("application/ipp", forHTTPHeaderField: "Content-Type")
        urlRequest.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        urlRequest.setValue("close", forHTTPHeaderField: "Connection")
        urlRequest.httpBody = request.encode()
        urlRequest.timeoutInterval = 60

        let (data, response) = try await perform(urlRequest)

        guard let http = response as? HTTPURLResponse else {
            throw PrintError(.http, "响应不是 HTTPURLResponse")
        }
        guard (200..<300).contains(http.statusCode) else {
            throw PrintError.fromHTTP(status: http.statusCode, data: data)
        }
        guard !data.isEmpty else {
            throw PrintError(.notIPP, "打印机返回空响应体")
        }

        do {
            return try IPPResponse.decode(data)
        } catch {
            throw PrintError(.decoding, "IPP 响应解析失败：\(error)")
        }
    }

    private func perform(_ request: URLRequest) async throws -> (Data, URLResponse) {
        #if canImport(FoundationNetworking)
        do {
            return try await withCheckedThrowingContinuation {
                (cont: CheckedContinuation<(Data, URLResponse), Error>) in
                let task = session.dataTask(with: request) { data, response, error in
                    if let error {
                        cont.resume(throwing: error)
                        return
                    }
                    guard let response else {
                        cont.resume(throwing: PrintError(.transport, "没有收到响应"))
                        return
                    }
                    cont.resume(returning: (data ?? Data(), response))
                }
                task.resume()
            }
        } catch let e as PrintError {
            throw e
        } catch {
            throw PrintError(.transport, "连不上 \(request.url?.absoluteString ?? "?")", underlying: error)
        }
        #else
        do {
            return try await session.data(for: request)
        } catch let e as PrintError {
            throw e
        } catch {
            throw PrintError(.transport, "连不上 \(request.url?.absoluteString ?? "?")", underlying: error)
        }
        #endif
    }

    private static func ensureSuccess(_ response: IPPResponse) throws {
        guard response.status.isSuccess else {
            throw PrintError.fromIPP(response)
        }
    }
}

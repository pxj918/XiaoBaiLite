import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// eSCL（AirScan）扫描客户端。
///
/// 这套协议是打印机的「反向 IPP」：三步走完一张纸。
///
///     1. GET  {root}/eSCL/ScannerCapabilities   → XML，看支持什么
///     2. POST {root}/eSCL/ScanJobs             → 201 + Location 头，拿到作业地址
///     3. GET  {job}/NextDocument               → 图像字节
///
/// 第 3 步在送稿器多页时是可以反复调的，每调一次出下一页，直到 404。
/// 平板扫描只有一页，第二次调必然 404，所以这里按「一次一页」处理。
public actor ESCLClient {

    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    // MARK: - 能力

    public func capabilities(root: URL) async throws -> ScannerCapabilities {
        guard let url = URL(string: root.absoluteString.trimmedTrailingSlash + "/eSCL/ScannerCapabilities") else {
            throw PrintError(.badURL, "扫描仪地址不合法：\(root.absoluteString)")
        }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 20
        request.setValue("text/xml, application/xml", forHTTPHeaderField: "Accept")

        let (data, response) = try await perform(request)
        try Self.ensureOK(response, data: data, what: "取扫描仪能力")

        let xml = String(decoding: data, as: UTF8.self)
        guard !xml.isEmpty else {
            throw PrintError(.scan, "扫描仪返回了空的 capabilities")
        }
        return ScannerCapabilities(xml: xml)
    }

    // MARK: - 扫描

    /// 扫一页，返回图像（或 PDF）字节。
    public func scan(_ settings: ScanSettings, root: URL) async throws -> Data {
        let base = root.absoluteString.trimmedTrailingSlash
        guard let jobsURL = URL(string: base + "/eSCL/ScanJobs") else {
            throw PrintError(.badURL, "扫描仪地址不合法：\(base)")
        }

        var create = URLRequest(url: jobsURL)
        create.httpMethod = "POST"
        create.timeoutInterval = 30
        create.setValue("text/xml; charset=utf-8", forHTTPHeaderField: "Content-Type")
        create.httpBody = Data(settings.requestXML().utf8)

        let (createData, createResponse) = try await perform(create)
        guard let http = createResponse as? HTTPURLResponse else {
            throw PrintError(.scan, "创建扫描作业时响应不是 HTTP")
        }
        guard (200..<300).contains(http.statusCode) else {
            throw PrintError.fromHTTP(status: http.statusCode, data: createData)
        }

        // 作业地址只在 Location 头里，没有就得自己拼，但自己拼基本都不对。
        guard let location = http.value(forHTTPHeaderField: "Location"),
              let jobURL = URL(string: location, relativeTo: jobsURL) else {
            throw PrintError(.scan, "扫描仪没有返回 Location 头，拿不到作业地址")
        }

        defer { Task { await self.deleteJob(jobURL) } }

        guard let documentURL = URL(string: jobURL.absoluteString.trimmedTrailingSlash + "/NextDocument") else {
            throw PrintError(.scan, "作业地址不合法：\(jobURL.absoluteString)")
        }

        var next = URLRequest(url: documentURL)
        next.httpMethod = "GET"
        // 600dpi A4 彩页 JPEG 能到几 MB，给足时间
        next.timeoutInterval = 120
        next.setValue("*/*", forHTTPHeaderField: "Accept")

        let (image, imageResponse) = try await perform(next)
        try Self.ensureOK(imageResponse, data: image, what: "取扫描结果")

        guard !image.isEmpty else {
            throw PrintError(.scan, "扫描仪返回了空图像")
        }
        return image
    }

    /// 扫完把作业删掉，不然打印机会一直挂着一个 ScanJob 占内存。
    private func deleteJob(_ url: URL) async {
        var request = URLRequest(url: url)
        request.httpMethod = "DELETE"
        request.timeoutInterval = 10
        _ = try? await perform(request)
    }

    // MARK: - 传输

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
                        cont.resume(throwing: PrintError(.scan, "没有收到响应"))
                        return
                    }
                    cont.resume(returning: (data ?? Data(), response))
                }
                task.resume()
            }
        } catch let e as PrintError {
            throw e
        } catch {
            throw PrintError(.scan, "连不上 \(request.url?.absoluteString ?? "?")", underlying: error)
        }
        #else
        do {
            return try await session.data(for: request)
        } catch let e as PrintError {
            throw e
        } catch {
            throw PrintError(.scan, "连不上 \(request.url?.absoluteString ?? "?")", underlying: error)
        }
        #endif
    }

    private static func ensureOK(_ response: URLResponse, data: Data, what: String) throws {
        guard let http = response as? HTTPURLResponse else {
            throw PrintError(.scan, "\(what)时响应不是 HTTP")
        }
        guard (200..<300).contains(http.statusCode) else {
            throw PrintError.fromHTTP(status: http.statusCode, data: data)
        }
    }
}

extension String {
    /// 去掉尾部斜杠，拼 URL 时不会出现 `//eSCL`。
    var trimmedTrailingSlash: String {
        var s = self
        while s.hasSuffix("/") { s.removeLast() }
        return s
    }
}

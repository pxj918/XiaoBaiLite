import Foundation
import XiaoBaiLiteKit

/// Bonjour 打印机发现。
///
/// 只认三条服务类型，跟小白自己声明的 `NSBonjourServices` 对齐：
///   `_ipp._tcp`            明文 IPP
///   `_ipps._tcp`           TLS IPP
///   `_pdl-datastream._tcp` 9100 RAW
///
/// 解析完从 TXT 里拿 `rp`（资源路径）和 `ty`（型号）——这两个字段决定了
/// 后续请求打到 `/ipp/print` 还是 `/`，拿错就是 404。
@MainActor
final class PrinterDiscovery: NSObject, ObservableObject {

    @Published var discovered: [Printer] = []
    @Published private(set) var isSearching = false
    @Published var lastError: String?

    private var browsers: [NetServiceBrowser] = []
    /// 正在解析的服务，必须持有引用，否则会被提前释放导致回调不来。
    private var pending: [NetService] = []
    private var seenKeys: Set<String> = []

    private static let serviceTypes = [
        "_ipp._tcp.",
        "_ipps._tcp.",
        "_pdl-datastream._tcp."
    ]

    func start() {
        guard !isSearching else { return }
        stop()

        discovered = []
        seenKeys = []
        lastError = nil
        isSearching = true

        for type in Self.serviceTypes {
            let browser = NetServiceBrowser()
            browser.delegate = self
            browser.searchForServices(ofType: type, inDomain: "local.")
            browsers.append(browser)
        }
    }

    func stop() {
        for browser in browsers { browser.stop() }
        browsers = []
        for service in pending { service.stop() }
        pending = []
        isSearching = false
    }

    func restart() {
        stop()
        start()
    }

    // MARK: - TXT 解析

    private func txtDictionary(_ data: Data?) -> [String: String] {
        guard let data, !data.isEmpty else { return [:] }
        var result: [String: String] = [:]
        let bytes = [UInt8](data)
        var i = 0
        while i < bytes.count {
            let len = Int(bytes[i])
            i += 1
            guard len > 0 else { continue }
            guard i + len <= bytes.count else { break }
            let entry = String(decoding: bytes[i..<(i + len)], as: UTF8.self)
            i += len
            if let eq = entry.firstIndex(of: "=") {
                let key = String(entry[entry.startIndex..<eq]).lowercased()
                let value = String(entry[entry.index(after: eq)...])
                result[key] = value
            } else {
                result[entry.lowercased()] = ""
            }
        }
        return result
    }

    /// 从 `NetService.addresses` 里捞第一个 IPv4。
    /// `hostName` 有时候是 nil 或者是个解不出来的 mDNS 名，这时只能靠它。
    private func firstIPv4(_ service: NetService) -> String? {
        guard let addresses = service.addresses else { return nil }
        for data in addresses {
            let ip = data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> String? in
                guard let base = raw.baseAddress else { return nil }
                let family = base.assumingMemoryBound(to: sockaddr.self).pointee.sa_family
                guard family == sa_family_t(AF_INET) else { return nil }
                var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                let result = getnameinfo(
                    base.assumingMemoryBound(to: sockaddr.self),
                    socklen_t(data.count),
                    &host, socklen_t(host.count),
                    nil, 0,
                    NI_NUMERICHOST
                )
                guard result == 0 else { return nil }
                return String(cString: host)
            }
            if let ip { return ip }
        }
        return nil
    }

    private func serviceType(from service: NetService) -> String {
        service.type
    }
}

// MARK: - NetServiceBrowserDelegate

extension PrinterDiscovery: NetServiceBrowserDelegate {

    nonisolated func netServiceBrowser(
        _ browser: NetServiceBrowser,
        didFind service: NetService,
        moreComing: Bool
    ) {
        Task { @MainActor in
            service.delegate = self
            // 5 秒解析超时：局域网内正常几十毫秒就回来了，
            // 超时的基本是设备已离线但缓存还在。
            service.resolve(withTimeout: 5)
            self.pending.append(service)
        }
    }

    nonisolated func netServiceBrowser(
        _ browser: NetServiceBrowser,
        didRemove service: NetService,
        moreComing: Bool
    ) {
        Task { @MainActor in
            self.discovered.removeAll { $0.name == service.name && $0.port == service.port }
        }
    }

    nonisolated func netServiceBrowser(
        _ browser: NetServiceBrowser,
        didNotSearch errorDict: [String: NSNumber]
    ) {
        Task { @MainActor in
            self.lastError = "搜索失败：\(errorDict)"
            self.isSearching = false
        }
    }

    nonisolated func netServiceBrowserDidStopSearch(_ browser: NetServiceBrowser) {
        Task { @MainActor in
            if self.browsers.isEmpty { self.isSearching = false }
        }
    }
}

// MARK: - NetServiceDelegate

extension PrinterDiscovery: NetServiceDelegate {

    nonisolated func netServiceDidResolveAddress(_ sender: NetService) {
        Task { @MainActor in
            self.pending.removeAll { $0 === sender }

            let txt = self.txtDictionary(sender.txtRecordData())
            let type = self.serviceType(from: sender)

            // `_pdl-datastream` 是 RAW 通道，端口一般 9100，没有 IPP 路径。
            // 也把它记成 Printer，但资源路径留空，打印时走 RAW 分支。
            let isRaw = type.contains("_pdl-datastream")

            let host = sender.hostName.map { name -> String in
                var h = name
                if h.hasSuffix(".") { h.removeLast() }
                return h
            } ?? self.firstIPv4(sender)

            guard let host, !host.isEmpty else {
                self.lastError = "「\(sender.name)」解析不到地址"
                return
            }

            let key = "\(host):\(sender.port):\(sender.name)"
            guard !self.seenKeys.contains(key) else { return }
            self.seenKeys.insert(key)

            let resourcePath = txt["rp"].flatMap { $0.isEmpty ? nil : $0 }
                ?? (isRaw ? "" : "ipp/print")

            let model = txt["ty"] ?? txt["product"] ?? ""
            let useTLS = type.contains("_ipps") || txt["tls"] == "1"

            let printer = Printer(
                id: key,
                name: sender.name,
                host: host,
                port: sender.port > 0 ? sender.port : (isRaw ? 9100 : 631),
                resourcePath: resourcePath,
                useTLS: useTLS,
                source: .bonjour,
                model: model
            )

            if !self.discovered.contains(where: { $0.id == printer.id }) {
                self.discovered.append(printer)
            }
            self.discovered.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }
    }

    nonisolated func netService(_ sender: NetService, didNotResolve errorDict: [String: NSNumber]) {
        Task { @MainActor in
            self.pending.removeAll { $0 === sender }
            self.lastError = "「\(sender.name)」解析失败（错误码 \(errorDict[NetService.errorCode] ?? 0)）"
        }
    }
}

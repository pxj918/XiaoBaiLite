import Foundation

/// 扫描仪发现。走 `_uscan._tcp` / `_uscans._tcp`，这两个是 eSCL 的标准服务类型。
///
/// 打印机和扫描仪在 Bonjour 里是两条独立记录：同一台 L4160 会同时广播
/// `_ipp._tcp`（打印）和 `_uscan._tcp`（扫描），端口还不一样（631 vs 80）。
@MainActor
final class ScannerDiscovery: NSObject, ObservableObject {

    @Published var scanners: [NetworkScanner] = []
    @Published private(set) var isSearching = false
    @Published var lastError: String?

    private var browsers: [NetServiceBrowser] = []
    private var pending: [NetService] = []
    private var seenKeys: Set<String> = []

    private static let serviceTypes = ["_uscan._tcp.", "_uscans._tcp."]

    func start() {
        guard !isSearching else { return }
        stop()

        scanners = []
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
                result[key] = String(entry[entry.index(after: eq)...])
            } else {
                result[entry.lowercased()] = ""
            }
        }
        return result
    }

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
}

extension ScannerDiscovery: NetServiceBrowserDelegate {

    nonisolated func netServiceBrowser(
        _ browser: NetServiceBrowser,
        didFind service: NetService,
        moreComing: Bool
    ) {
        Task { @MainActor in
            service.delegate = self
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
            self.scanners.removeAll { $0.name == service.name }
        }
    }

    nonisolated func netServiceBrowser(
        _ browser: NetServiceBrowser,
        didNotSearch errorDict: [String: NSNumber]
    ) {
        Task { @MainActor in
            self.lastError = "扫描仪搜索失败：\(errorDict)"
            self.isSearching = false
        }
    }

    nonisolated func netServiceBrowserDidStopSearch(_ browser: NetServiceBrowser) {
        Task { @MainActor in
            if self.browsers.isEmpty { self.isSearching = false }
        }
    }
}

extension ScannerDiscovery: NetServiceDelegate {

    nonisolated func netServiceDidResolveAddress(_ sender: NetService) {
        Task { @MainActor in
            self.pending.removeAll { $0 === sender }

            let txt = self.txtDictionary(sender.txtRecordData())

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

            let isTLS = sender.type.contains("_uscans") || txt["tls"] == "1"
            let model = txt["ty"] ?? txt["mdl"] ?? ""

            let scanner = NetworkScanner(
                id: key,
                name: sender.name,
                host: host,
                port: sender.port > 0 ? sender.port : (isTLS ? 443 : 80),
                useTLS: isTLS,
                model: model
            )

            if !self.scanners.contains(where: { $0.id == scanner.id }) {
                self.scanners.append(scanner)
            }
            self.scanners.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }
    }

    nonisolated func netService(_ sender: NetService, didNotResolve errorDict: [String: NSNumber]) {
        Task { @MainActor in
            self.pending.removeAll { $0 === sender }
            self.lastError = "「\(sender.name)」解析失败（\(errorDict[NetService.errorCode] ?? 0)）"
        }
    }
}

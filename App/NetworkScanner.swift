import Foundation

/// 一台网络扫描仪。eSCL 走 HTTP，和打印机的 IPP 是两个独立服务，
/// 所以设备和扫描仪要分开发现——虽然物理上常常是同一台机器。
struct NetworkScanner: Identifiable, Hashable, Codable, Sendable {

    let id: String
    var name: String
    var host: String
    var port: Int
    var useTLS: Bool
    var model: String
    var source: String

    init(
        id: String,
        name: String,
        host: String,
        port: Int = 80,
        useTLS: Bool = false,
        model: String = "",
        source: String = "Bonjour"
    ) {
        self.id = id
        self.name = name
        self.host = host
        self.port = port
        self.useTLS = useTLS
        self.model = model
        self.source = source
    }

    /// eSCL 的根地址，不带路径。真正的接口是 `{root}/eSCL/ScannerCapabilities`。
    var rootURL: URL? {
        let scheme = useTLS ? "https" : "http"
        return URL(string: "\(scheme)://\(host):\(port)")
    }

    var displayTarget: String {
        port == 80 || port == 443 ? host : "\(host):\(port)"
    }
}

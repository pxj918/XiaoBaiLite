import Foundation
#if canImport(Network)
import Network
#endif

/// RAW 9100 直打。
///
/// 这条通道**不带任何语义**：把字节原样灌进打印机的 9100 端口，打印机自己解释。
/// 所以只有两种情况能成：
///   1. 打印机认得 PDF（少数支持，多数不认）
///   2. 送的是 PCL / ESC-PL 这类打印机语言
///
/// 「简易版」把它作为 IPP 失败时的兜底，界面上会明确提示这一点，
/// 不要指望它对所有机器都有效。
public actor RawPrintClient {

    public init() {}

    /// 把 `data` 推到 `host:9100`。
    ///
    /// - Returns: 实际写出的字节数。
    public func send(_ data: Data, to host: String, port: Int = 9100, timeout: TimeInterval = 30) async throws -> Int {
        #if canImport(Network)
        guard !data.isEmpty else {
            throw PrintError(.precondition, "文档内容为空")
        }
        guard let nwPort = NWEndpoint.Port(rawValue: UInt16(port)) else {
            throw PrintError(.badURL, "端口不合法：\(port)")
        }

        let hostName = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !hostName.isEmpty else {
            throw PrintError(.badURL, "主机地址为空")
        }

        let queue = DispatchQueue(label: "xiaobai.lite.raw9100")
        let connection = NWConnection(host: NWEndpoint.Host(hostName), port: nwPort, using: .tcp)

        return try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Int, Error>) in
            // 用一把锁保证 resume 只发生一次；NWConnection 的回调可能在多个线程上并发来。
            let done = CompletionLatch()

            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    connection.send(
                        content: data,
                        contentContext: .finalMessage,
                        isComplete: true,
                        completion: .contentProcessed { error in
                            if let error {
                                guard done.claim() else { return }
                                connection.cancel()
                                cont.resume(throwing: PrintError(.raw, "写入 \(hostName):\(port) 失败", underlying: error))
                                return
                            }
                            guard done.claim() else { return }
                            // 给打印机一点时间把数据收完再断开
                            queue.asyncAfter(deadline: .now() + 1.0) {
                                connection.cancel()
                                cont.resume(returning: data.count)
                            }
                        }
                    )
                case .failed(let error):
                    guard done.claim() else { return }
                    connection.cancel()
                    cont.resume(throwing: PrintError(.raw, "连不上 \(hostName):\(port)", underlying: error))
                case .waiting(let error):
                    // .waiting 常见于端口没开或网络不可达；等超时再报，别立刻失败
                    queue.asyncAfter(deadline: .now() + timeout) {
                        guard done.claim() else { return }
                        connection.cancel()
                        cont.resume(throwing: PrintError(.raw, "\(hostName):\(port) 无响应（\(timeout) 秒）", underlying: error))
                    }
                case .cancelled:
                    guard done.claim() else { return }
                    cont.resume(throwing: PrintError(.raw, "连接被取消"))
                default:
                    break
                }
            }

            connection.start(queue: queue)
        }
        #else
        throw PrintError(.raw, "当前平台不支持 Network 框架，RAW 9100 不可用")
        #endif
    }
}

/// 保证 continuation 只 resume 一次的闸门。
private final class CompletionLatch: @unchecked Sendable {
    private let lock = NSLock()
    private var used = false

    func claim() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if used { return false }
        used = true
        return true
    }
}

import Foundation
import UIKit
import Combine
import UniformTypeIdentifiers
import XiaoBaiLiteKit

struct LogEntry: Identifiable, Hashable {
    enum Level: String {
        case info = "信息"
        case ok = "成功"
        case warn = "警告"
        case error = "错误"
    }

    let id = UUID()
    let date = Date()
    let level: Level
    let text: String
}

/// 打印机队列里的一个任务（来自 Get-Jobs），给界面用。
struct RemoteJob: Identifiable, Hashable {
    let id: Int
    let name: String
    let state: Int
    let stateText: String
}

@MainActor
final class AppState: ObservableObject {

    // MARK: - 状态

    @Published private(set) var discovered: [Printer] = []
    @Published private(set) var isSearching = false
    @Published var saved: [Printer] = []
    @Published var selectedPrinterID: String?
    @Published var settings = PrintSettings()
    @Published private(set) var log: [LogEntry] = []
    @Published private(set) var busyText: String?
    @Published var useRawChannel = false
    @Published private(set) var lastJobSummary: String?

    /// 待打印的文件，支持多个排队。
    @Published var pendingFiles: [URL] = []
    /// 打印历史，最多留 300 条。
    @Published private(set) var history = JobHistoryStore()
    /// 打印机队列（Get-Jobs 的结果）。
    @Published private(set) var remoteJobs: [RemoteJob] = []
    @Published private(set) var isLoadingJobs = false

    let discovery = PrinterDiscovery()
    private let client = IPPClient()
    private let rawClient = RawPrintClient()
    private let queue = PrintQueue()
    private var cancellables = Set<AnyCancellable>()

    private static let savedKey = "xiaobai.lite.saved.printers"
    private static let settingsKey = "xiaobai.lite.settings"
    private static let historyKey = "xiaobai.lite.history"
    private static let logLimit = 400

    init() {
        load()
        appendLog(.info, "XiaoBaiLite 启动，\(saved.count) 台手动设备，\(history.records.count) 条历史")
        observeDiscovery()
    }

    /// 把 `PrinterDiscovery` 的变化转发到 `AppState`。
    ///
    /// 视图只订阅 `AppState` 一个对象，不用同时盯着两个 ObservableObject，
    /// 否则 `.onChange` 挂在外层对象上根本不会触发。
    private func observeDiscovery() {
        discovery.$discovered
            .receive(on: DispatchQueue.main)
            .sink { [weak self] printers in
                guard let self else { return }
                if self.discovered != printers {
                    self.discovered = printers
                }
                if self.selectedPrinterID == nil, let first = self.allPrinters.first {
                    self.selectedPrinterID = first.id
                }
            }
            .store(in: &cancellables)

        discovery.$lastError
            .receive(on: DispatchQueue.main)
            .compactMap { $0 }
            .sink { [weak self] message in
                self?.appendLog(.warn, message)
            }
            .store(in: &cancellables)

        discovery.$isSearching
            .receive(on: DispatchQueue.main)
            .sink { [weak self] searching in
                guard let self else { return }
                if self.isSearching != searching {
                    self.isSearching = searching
                }
                if searching {
                    self.appendLog(.info, "搜索中…")
                }
            }
            .store(in: &cancellables)
    }

    // MARK: - 设备集合

    var allPrinters: [Printer] {
        var merged = discovered
        for item in saved where !merged.contains(where: { $0.host == item.host && $0.port == item.port }) {
            merged.append(item)
        }
        return merged
    }

    var selectedPrinter: Printer? {
        guard let selectedPrinterID else { return nil }
        return allPrinters.first { $0.id == selectedPrinterID }
    }

    func startDiscovery() {
        discovery.start()
        appendLog(.info, "开始搜索局域网打印机（_ipp / _ipps / _pdl-datastream）")
    }

    func stopDiscovery() {
        discovery.stop()
        appendLog(.info, "停止搜索")
    }

    func syncDiscovered() {
        if discovered != discovery.discovered {
            discovered = discovery.discovered
        }
        if selectedPrinterID == nil, let first = allPrinters.first {
            selectedPrinterID = first.id
        }
    }

    // MARK: - 增删

    func addManualPrinter(host: String, port: String, path: String, tls: Bool) {
        let trimmedHost = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedHost.isEmpty else {
            appendLog(.error, "主机地址不能为空")
            return
        }

        let portValue = Int(port.trimmingCharacters(in: .whitespaces)) ?? 631
        guard (1...65535).contains(portValue) else {
            appendLog(.error, "端口 \(port) 不合法")
            return
        }

        let rawPath = path.trimmingCharacters(in: .whitespacesAndNewlines)
        let resourcePath = rawPath.isEmpty ? "ipp/print" : rawPath

        if saved.contains(where: { $0.host == trimmedHost && $0.port == portValue }) {
            appendLog(.warn, "\(trimmedHost):\(portValue) 已经加过了")
            return
        }

        let printer = Printer(
            id: "manual-\(trimmedHost):\(portValue)-\(resourcePath)",
            name: trimmedHost,
            host: trimmedHost,
            port: portValue,
            resourcePath: resourcePath,
            useTLS: tls,
            source: .manual
        )
        saved.append(printer)
        selectedPrinterID = printer.id
        persist()
        appendLog(.ok, "已添加 \(printer.displayTarget) 路径 /\(resourcePath)")
    }

    func removePrinter(_ printer: Printer) {
        saved.removeAll { $0.id == printer.id }
        if selectedPrinterID == printer.id {
            selectedPrinterID = allPrinters.first?.id
        }
        persist()
        appendLog(.info, "已移除 \(printer.name)")
    }

    // MARK: - 查询能力

    func refreshCapabilities(for printer: Printer) async {
        busyText = "查询 \(printer.name) 的能力…"
        defer { busyText = nil }

        do {
            let caps = try await client.fetchCapabilities(for: printer)
            apply(capabilities: caps, to: printer)
            appendLog(.ok, "\(printer.name)：\(caps.makeAndModel ?? "未知型号")，状态 \(caps.stateText)，"
                + "\(caps.mediaSupported.count) 种纸张、\(caps.documentFormats.count) 种格式")
            if !caps.supplies.isEmpty {
                let text = caps.supplies.map { "\($0.name) \($0.levelText)" }.joined(separator: "，")
                appendLog(.info, "耗材：\(text)")
            }
            for supply in caps.supplies where supply.isLow {
                appendLog(.warn, "\(supply.name) 只剩 \(supply.levelText)")
            }
            if !caps.acceptJobs {
                appendLog(.warn, "打印机当前不接受新任务")
            }
            if !caps.supportsPDF {
                appendLog(.warn, "没在 document-format-supported 里看到 application/pdf，"
                    + "打印时可能退回 octet-stream")
            }
        } catch {
            appendLog(.error, "查询能力失败：\(describe(error))")
        }
    }

    private func apply(capabilities: PrinterCapabilities, to printer: Printer) {
        if let index = saved.firstIndex(where: { $0.id == printer.id }) {
            saved[index].capabilities = capabilities
            persist()
        }
        if let index = discovered.firstIndex(where: { $0.id == printer.id }) {
            discovered[index].capabilities = capabilities
        }
        // 顺手把参数对齐到打印机自报的集合
        let supported = PaperSize.supported(from: capabilities.mediaSupported)
        if !supported.contains(settings.paper), let first = supported.first {
            settings.paper = first
        }
        if !capabilities.sidesSupported.isEmpty,
           !capabilities.sidesSupported.contains(settings.duplex.rawValue) {
            settings.duplex = .oneSided
        }
        if !capabilities.colorModesSupported.isEmpty,
           !capabilities.colorModesSupported.contains(settings.color.rawValue) {
            settings.color = .color
        }
        persist()
    }

    // MARK: - 打印机队列

    func refreshRemoteJobs() async {
        guard let printer = selectedPrinter else {
            appendLog(.error, "还没选打印机")
            return
        }
        isLoadingJobs = true
        defer { isLoadingJobs = false }

        do {
            let jobs = try await client.getJobs(on: printer)
            remoteJobs = jobs.compactMap { job in
                guard let id = job.jobID else { return nil }
                return RemoteJob(
                    id: id,
                    name: job.jobName ?? "任务 #\(id)",
                    state: job.jobState ?? 0,
                    stateText: Self.jobStateText(job.jobState ?? 0)
                )
            }
            appendLog(.info, "队列里 \(remoteJobs.count) 个任务")
        } catch {
            appendLog(.error, "读队列失败：\(describe(error))")
        }
    }

    func cancelRemoteJob(_ job: RemoteJob) async {
        guard let printer = selectedPrinter else { return }
        do {
            _ = try await client.cancelJob(jobID: job.id, on: printer)
            appendLog(.ok, "已取消 #\(job.id)")
            await refreshRemoteJobs()
        } catch {
            appendLog(.error, "取消失败：\(describe(error))")
        }
    }

    // MARK: - 待打文件

    /// 外部来的文件统一搬进 `Documents/Import`。
    ///
    /// 选文件 / 相册 / 别的 App 分享进来的 URL 都是临时副本或者带安全作用域的，
    /// 等到用户点「开始打印」（可能是几分钟后）再去读，经常已经失效了。
    /// 先拷一份自己的，后面 prepareDocument、历史里的「重打」都只认这个路径。
    private var importDirectory: URL {
        let fm = FileManager.default
        let base = fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("Import", isDirectory: true)
        if !fm.fileExists(atPath: dir.path) {
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir
    }

    @discardableResult
    func adoptFile(at url: URL) -> URL? {
        let fm = FileManager.default
        let dir = importDirectory
        if url.deletingLastPathComponent().standardizedFileURL == dir.standardizedFileURL {
            return url
        }

        let name = url.lastPathComponent.isEmpty ? "未命名" : url.lastPathComponent
        var dest = dir.appendingPathComponent(name)
        let stem = dest.deletingPathExtension().lastPathComponent
        let ext = dest.pathExtension
        var counter = 1
        while fm.fileExists(atPath: dest.path) && counter < 1000 {
            let candidate = ext.isEmpty ? "\(stem)-\(counter)" : "\(stem)-\(counter).\(ext)"
            dest = dir.appendingPathComponent(candidate)
            counter += 1
        }

        do {
            try fm.copyItem(at: url, to: dest)
            return dest
        } catch {
            appendLog(.warn, "拷贝 \(name) 失败：\(error.localizedDescription)")
            return fm.fileExists(atPath: url.path) ? url : nil
        }
    }

    func addPendingFile(_ url: URL) {
        guard let local = adoptFile(at: url) else {
            appendLog(.error, "这个文件读不到：\(url.lastPathComponent)")
            return
        }
        guard !pendingFiles.contains(local) else { return }
        pendingFiles.append(local)
        appendLog(.info, "加入队列：\(local.lastPathComponent)")
    }

    /// 批量导入（选文件回调直接丢进来）。
    func importFiles(_ urls: [URL]) {
        guard !urls.isEmpty else {
            appendLog(.warn, "没选中任何文件")
            return
        }
        for url in urls {
            addPendingFile(url)
        }
        appendLog(.info, "导入完成，队列里 \(pendingFiles.count) 个文件")
    }

    /// 相册选来的图写进 Import 当普通文件，后面复用同一条 prepareDocument 链路。
    func addPendingImage(_ image: UIImage, name: String? = nil) {
        let stamp = Int(Date().timeIntervalSince1970)
        let fileName = name ?? "照片-\(stamp).jpg"
        guard let data = image.jpegData(compressionQuality: 0.92) else {
            appendLog(.error, "图片编码失败，换一张试试")
            return
        }
        let dest = importDirectory.appendingPathComponent(fileName)
        do {
            try data.write(to: dest, options: .atomic)
        } catch {
            appendLog(.error, "存图片失败：\(error.localizedDescription)")
            return
        }
        guard !pendingFiles.contains(dest) else { return }
        pendingFiles.append(dest)
        let size = ByteCountFormatter.string(fromByteCount: Int64(data.count), countStyle: .file)
        appendLog(.info, "加入队列：\(fileName)（\(size)）")
    }

    func addPendingImages(_ images: [UIImage]) {
        guard !images.isEmpty else {
            appendLog(.warn, "没选中图片")
            return
        }
        for (index, image) in images.enumerated() {
            let stamp = Int(Date().timeIntervalSince1970)
            addPendingImage(image, name: "照片-\(stamp)-\(index).jpg")
        }
    }

    func removePendingFile(_ url: URL) {
        pendingFiles.removeAll { $0 == url }
    }

    func clearPendingFiles() {
        pendingFiles.removeAll()
    }

    // MARK: - 打印

    /// 打印队列里的全部文件。
    func printPendingFiles() async {
        guard let printer = selectedPrinter else {
            appendLog(.error, "还没选打印机")
            return
        }
        guard !pendingFiles.isEmpty else {
            appendLog(.warn, "队列是空的")
            return
        }

        let files = pendingFiles
        pendingFiles.removeAll()

        // 没查过能力就先查一次，否则不知道对方认不认 PDF
        var target = printer
        if target.capabilities == nil {
            do {
                target.capabilities = try await client.fetchCapabilities(for: target)
                apply(capabilities: target.capabilities!, to: target)
            } catch {
                appendLog(.warn, "能力查询失败，按默认参数直接打：\(describe(error))")
            }
        }

        // 1) 准备文档 + 预写历史
        var items: [PrintQueue.Item] = []
        var recordIDs: [UUID] = []

        for url in files {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }

            do {
                let document = try prepareDocument(at: url)
                let item = PrintQueue.Item(
                    name: url.lastPathComponent,
                    data: document.data,
                    mimeType: document.mime,
                    settings: settings,
                    sourcePath: url.path
                )
                items.append(item)

                let channel: PrintJobRecord.Channel = useRawChannel ? .raw : .ipp
                let id = history.insert(PrintJobRecord(
                    printerName: target.name,
                    printerHost: target.displayTarget,
                    fileName: url.lastPathComponent,
                    filePath: url.path,
                    byteCount: document.data.count,
                    mimeType: document.mime,
                    channel: channel,
                    outcome: .queued,
                    message: "等待下发"
                ))
                recordIDs.append(id)
            } catch {
                appendLog(.error, "\(url.lastPathComponent) 准备失败：\(describe(error))")
            }
        }

        guard !items.isEmpty else {
            appendLog(.error, "队列里没有一个文件能读出来")
            persist()
            return
        }

        persist()

        // 2) 串行下发
        busyText = "打印 \(items.count) 个文件…"
        defer { busyText = nil }

        await queue.enqueue(contentsOf: items)

        let clientRef = client
        let rawRef = rawClient
        let useRaw = useRawChannel
        let printerSnapshot = target

        let results = await queue.drain { item in
            if useRaw {
                do {
                    let written = try await rawRef.send(item.data, to: printerSnapshot.host)
                    return .ok("RAW 已发送 \(written) 字节")
                } catch {
                    return .failed(AppState.describe(error))
                }
            }
            do {
                let result = try await clientRef.printJob(
                    data: item.data,
                    mimeType: item.mimeType,
                    settings: item.settings,
                    jobName: item.name,
                    on: printerSnapshot
                )
                let summary = [
                    result.jobID.map { "任务 #\($0)" },
                    result.jobStateText
                ].compactMap { $0 }.joined(separator: " · ")
                return .ok(summary)
            } catch {
                return .failed(AppState.describe(error))
            }
        }

        // 3) 回填历史
        var okCount = 0
        for (offset, entry) in results.enumerated() {
            guard offset < recordIDs.count else { break }
            let ok = entry.result.isOK
            if ok { okCount += 1 }
            history.update(id: recordIDs[offset]) { record in
                record.outcome = ok ? .sent : .failed
                record.message = entry.result.text
            }
            appendLog(ok ? .ok : .error, "\(entry.name)：\(entry.result.text)")
        }

        lastJobSummary = "\(okCount)/\(results.count) 成功"
        appendLog(okCount == results.count ? .ok : .warn,
                  "批量完成：\(okCount)/\(results.count) 成功")

        if okCount < results.count && !useRawChannel {
            appendLog(.info, "失败的可以到「设置」里打开 9100 直打再试")
        }

        persist()
    }

    /// 直接打一段已经在内存里的文档（排版中心、扫描结果都走这里）。
    func printGenerated(data: Data, mimeType: String, name: String) async {
        guard let printer = selectedPrinter else {
            appendLog(.error, "还没选打印机")
            return
        }

        var target = printer
        if target.capabilities == nil {
            do {
                target.capabilities = try await client.fetchCapabilities(for: target)
                apply(capabilities: target.capabilities!, to: target)
            } catch {
                appendLog(.warn, "能力查询失败，按默认参数直接打：\(describe(error))")
            }
        }

        let channel: PrintJobRecord.Channel = useRawChannel ? .raw : .ipp
        let recordID = history.insert(PrintJobRecord(
            printerName: target.name,
            printerHost: target.displayTarget,
            fileName: name,
            byteCount: data.count,
            mimeType: mimeType,
            channel: channel,
            outcome: .queued,
            message: "等待下发"
        ))

        busyText = "提交 \(name)…"
        defer { busyText = nil }

        if useRawChannel {
            do {
                let written = try await rawClient.send(data, to: target.host)
                history.update(id: recordID) { record in
                    record.outcome = .sent
                    record.message = "RAW 已发送 \(written) 字节"
                }
                lastJobSummary = "RAW 已发送 \(byteText(written))"
                appendLog(.ok, "RAW 9100 已发送 \(byteText(written)) 到 \(target.host):9100")
                appendLog(.warn, "RAW 通道没有回执，是否出纸取决于打印机认不认 \(mimeType)")
            } catch {
                history.update(id: recordID) { record in
                    record.outcome = .failed
                    record.message = describe(error)
                }
                appendLog(.error, "RAW 发送失败：\(describe(error))")
            }
            persist()
            return
        }

        do {
            let result = try await client.printJob(
                data: data,
                mimeType: mimeType,
                settings: settings,
                jobName: name,
                on: target
            )
            let summary = [
                result.jobID.map { "任务 #\($0)" },
                result.jobStateText
            ].compactMap { $0 }.joined(separator: " · ")

            history.update(id: recordID) { record in
                record.outcome = .sent
                record.jobID = result.jobID
                record.message = summary
            }
            lastJobSummary = summary
            appendLog(.ok, "已下发 \(name)：\(summary)")

            if let jobID = result.jobID {
                try? await Task.sleep(nanoseconds: 800_000_000)
                if let status = try? await client.jobStatus(jobID: jobID, on: target) {
                    let state = status.int("job-state") ?? -1
                    appendLog(.info, "任务 #\(jobID) 当前状态：\(Self.jobStateText(state))")
                    if state == 9 {
                        history.update(id: recordID) { $0.outcome = .completed }
                    }
                }
            }
        } catch {
            history.update(id: recordID) { record in
                record.outcome = .failed
                record.message = describe(error)
            }
            appendLog(.error, "IPP 打印失败：\(describe(error))")
        }

        persist()
    }

    // MARK: - 文档准备

    /// 把任意文件变成「可以发给打印机的字节 + MIME」。
    func prepareDocument(at url: URL) throws -> (data: Data, mime: String) {
        let ext = url.pathExtension.lowercased()

        if ext == "pdf" {
            let data = try Data(contentsOf: url)
            guard !data.isEmpty else { throw PrintError(.localFile, "PDF 是空文件") }
            return (data, "application/pdf")
        }

        if let type = UTType(filenameExtension: ext), type.conforms(to: .image) {
            guard let image = UIImage(contentsOfFile: url.path) else {
                throw PrintError(.localFile, "解不开这张图片：\(url.lastPathComponent)")
            }
            let data = try PDFRenderer.pdf(
                from: image,
                paper: settings.paper,
                scale: settings.scale,
                landscape: settings.landscape
            )
            return (data, "application/pdf")
        }

        if let type = UTType(filenameExtension: ext), type.conforms(to: .text) {
            let text = try String(contentsOf: url, encoding: .utf8)
            let data = try PDFRenderer.pdf(
                fromPlainText: text,
                paper: settings.paper,
                landscape: settings.landscape
            )
            return (data, "application/pdf")
        }

        // 兜底：原样发，让打印机自己判断
        let data = try Data(contentsOf: url)
        guard !data.isEmpty else { throw PrintError(.localFile, "文件是空的") }
        return (data, "application/octet-stream")
    }

    // MARK: - 历史

    func clearHistory() {
        history.clear()
        persist()
        appendLog(.info, "历史已清空")
    }

    func removeHistory(_ record: PrintJobRecord) {
        history.remove(id: record.id)
        persist()
    }

    /// 历史里重打一条：文件还在就直接排进队列。
    func reprint(_ record: PrintJobRecord) {
        guard let path = record.filePath, FileManager.default.fileExists(atPath: path) else {
            appendLog(.warn, "「\(record.fileName)」原文件已经不在了，重新选一次吧")
            return
        }
        addPendingFile(URL(fileURLWithPath: path))
    }

    // MARK: - 持久化

    private func persist() {
        let encoder = JSONEncoder()
        if let data = try? encoder.encode(saved) {
            UserDefaults.standard.set(data, forKey: Self.savedKey)
        }
        if let data = try? encoder.encode(settings) {
            UserDefaults.standard.set(data, forKey: Self.settingsKey)
        }
        if let data = try? history.encoded() {
            UserDefaults.standard.set(data, forKey: Self.historyKey)
        }
    }

    private func load() {
        let decoder = JSONDecoder()
        if let data = UserDefaults.standard.data(forKey: Self.savedKey),
           let items = try? decoder.decode([Printer].self, from: data) {
            saved = items
        }
        if let data = UserDefaults.standard.data(forKey: Self.settingsKey),
           let value = try? decoder.decode(PrintSettings.self, from: data) {
            settings = value
        }
        if let data = UserDefaults.standard.data(forKey: Self.historyKey),
           let value = try? JobHistoryStore.decoded(from: data) {
            history = value
        }
    }

    // MARK: - 日志

    func appendLog(_ level: LogEntry.Level, _ text: String) {
        log.append(LogEntry(level: level, text: text))
        if log.count > Self.logLimit {
            log.removeFirst(log.count - Self.logLimit)
        }
    }

    func clearLog() {
        log.removeAll()
        appendLog(.info, "日志已清空")
    }

    // MARK: - 文本工具

    private func describe(_ error: Error) -> String {
        Self.describe(error)
    }

    nonisolated static func describe(_ error: Error) -> String {
        if let e = error as? PrintError { return e.description }
        return error.localizedDescription
    }

    private func byteText(_ count: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(count), countStyle: .file)
    }

    nonisolated static func jobStateText(_ state: Int) -> String {
        switch state {
        case 3: return "pending（排队中）"
        case 4: return "pending-held（挂起）"
        case 5: return "processing（处理中）"
        case 6: return "processing-stopped"
        case 7: return "canceled（已取消）"
        case 8: return "aborted（异常中止）"
        case 9: return "completed（已完成）"
        default: return "state-\(state)"
        }
    }
}

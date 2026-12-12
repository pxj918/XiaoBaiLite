import Foundation
import UIKit
import Photos
import Combine
import XiaoBaiLiteKit

/// 扫描页的状态。单独一个 ObservableObject，避免 AppState 继续膨胀。
@MainActor
final class ScannerState: ObservableObject {

    @Published private(set) var scanners: [NetworkScanner] = []
    @Published private(set) var isSearching = false
    @Published var selectedScannerID: String?
    @Published var settings = ScanSettings()
    @Published private(set) var capabilities: ScannerCapabilities?
    @Published private(set) var lastImage: UIImage?
    @Published private(set) var lastData: Data?
    @Published private(set) var busy = false
    @Published private(set) var message: String?

    let discovery = ScannerDiscovery()
    private let client = ESCLClient()
    private var cancellables = Set<AnyCancellable>()

    init() {
        discovery.$scanners
            .receive(on: DispatchQueue.main)
            .sink { [weak self] list in
                guard let self else { return }
                if self.scanners != list {
                    self.scanners = list
                }
                if self.selectedScannerID == nil, let first = list.first {
                    self.selectedScannerID = first.id
                }
            }
            .store(in: &cancellables)

        discovery.$isSearching
            .receive(on: DispatchQueue.main)
            .sink { [weak self] value in
                self?.isSearching = value
            }
            .store(in: &cancellables)

        discovery.$lastError
            .receive(on: DispatchQueue.main)
            .compactMap { $0 }
            .sink { [weak self] text in
                self?.message = text
            }
            .store(in: &cancellables)
    }

    var selectedScanner: NetworkScanner? {
        guard let selectedScannerID else { return nil }
        return scanners.first { $0.id == selectedScannerID }
    }

    func start() {
        discovery.start()
    }

    func stop() {
        discovery.stop()
    }

    // MARK: - 能力

    func loadCapabilities() async {
        guard let scanner = selectedScanner, let root = scanner.rootURL else { return }
        busy = true
        message = "读取扫描仪能力…"
        defer { busy = false }

        do {
            let caps = try await client.capabilities(root: root)
            capabilities = caps
            message = caps.summaryText

            // 把 dpi 收敛到设备支持的档位
            if !caps.resolutions.isEmpty {
                settings.resolution = caps.nearestResolution(to: settings.resolution)
            }
            if !caps.sources.contains(settings.source.rawValue) {
                settings.source = .platen
            }
            if let width = caps.maxWidth, let height = caps.maxHeight {
                // 最大范围按 A4 比例裁一下，免得某些固件返回整幅玻璃尺寸
                settings.widthPixels = width
                settings.heightPixels = height
            }
        } catch {
            message = "读能力失败：\(AppState.describe(error))"
            capabilities = nil
        }
    }

    // MARK: - 扫描

    func scan() async {
        guard let scanner = selectedScanner, let root = scanner.rootURL else {
            message = "先选一台扫描仪"
            return
        }

        busy = true
        message = "扫描中，平板大概 5-15 秒…"
        defer { busy = false }

        do {
            let data = try await client.scan(settings, root: root)
            lastData = data

            if settings.format == .pdf {
                // PDF 没法直接预览成图，交给系统第一页
                lastImage = UIImage(data: data)
            } else {
                lastImage = UIImage(data: data)
            }

            if lastImage == nil && settings.format != .pdf {
                message = "扫到了 \(data.count) 字节，但不是能识别的图片格式"
            } else {
                message = "扫到 \(ByteCountFormatter.string(fromByteCount: Int64(data.count), countStyle: .file))"
            }
        } catch {
            message = "扫描失败：\(AppState.describe(error))"
        }
    }

    // MARK: - 结果处理

    /// 存进相册。PDF 存不了相册，会提示改用分享。
    func saveToPhotos() async {
        guard let data = lastData else { return }
        guard settings.format != .pdf, let image = UIImage(data: data) else {
            message = "PDF 结果不能存相册，用「分享」存到文件 App"
            return
        }

        let status: PHAuthorizationStatus = await withCheckedContinuation { continuation in
            PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
                continuation.resume(returning: status)
            }
        }
        guard status == .authorized || status == .limited else {
            message = "没有相册写入权限，去设置里开一下"
            return
        }

        do {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                PHPhotoLibrary.shared().performChanges {
                    PHAssetChangeRequest.creationRequestForAsset(from: image)
                } completionHandler: { success, error in
                    if let error {
                        continuation.resume(throwing: error)
                    } else if success {
                        continuation.resume()
                    } else {
                        continuation.resume(throwing: PrintError(.scan, "相册写入没有成功"))
                    }
                }
            }
            message = "已存入相册"
        } catch {
            message = "存相册失败：\(error.localizedDescription)"
        }
    }

    /// 把结果落到临时文件，给分享面板用。
    func shareURL() -> URL? {
        guard let data = lastData else { return nil }
        let name = "scan-\(Int(Date().timeIntervalSince1970)).\(settings.format.fileExtension)"
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        do {
            try data.write(to: url, options: .atomic)
            return url
        } catch {
            message = "写临时文件失败：\(error.localizedDescription)"
            return nil
        }
    }

    func clearResult() {
        lastImage = nil
        lastData = nil
        message = nil
    }
}

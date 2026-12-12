import SwiftUI
import UIKit
import UniformTypeIdentifiers
import XiaoBaiLiteKit

struct ScanView: View {
    @EnvironmentObject private var app: AppState
    @EnvironmentObject private var scanner: ScannerState
    @State private var shareURL: URL?
    @State private var showShare = false

    var body: some View {
        NavigationView {
            Form {
                scannerSection
                settingsSection
                actionSection
                if scanner.lastImage != nil || scanner.lastData != nil {
                    resultSection
                }
            }
            .navigationTitle("扫描")
            .navigationBarTitleDisplayMode(.inline)
            .sheet(isPresented: $showShare) {
                if let shareURL {
                    ShareSheet(items: [shareURL])
                }
            }
        }
        .navigationViewStyle(.stack)
        .onAppear {
            if scanner.scanners.isEmpty { scanner.start() }
        }
    }

    // MARK: - 扫描仪

    private var scannerSection: some View {
        Section {
            if scanner.scanners.isEmpty {
                HStack {
                    Text(scanner.isSearching ? "正在搜索扫描仪…" : "没发现扫描仪")
                        .foregroundColor(.secondary)
                    Spacer()
                    Button(scanner.isSearching ? "停止" : "搜索") {
                        scanner.isSearching ? scanner.stop() : scanner.start()
                    }
                    .buttonStyle(.bordered)
                }
            } else {
                Menu {
                    ForEach(scanner.scanners) { item in
                        Button {
                            scanner.selectedScannerID = item.id
                            Task { await scanner.loadCapabilities() }
                        } label: {
                            if scanner.selectedScannerID == item.id {
                                Label(item.name, systemImage: "checkmark")
                            } else {
                                Text(item.name)
                            }
                        }
                    }
                } label: {
                    HStack {
                        Text("扫描仪")
                        Spacer()
                        Text(scanner.selectedScanner?.name ?? "未选择")
                            .foregroundColor(.secondary)
                    }
                }

                if let selected = scanner.selectedScanner {
                    LabeledRow("地址", selected.displayTarget)
                    if !selected.model.isEmpty {
                        LabeledRow("型号", selected.model)
                    }
                }

                Button {
                    Task { await scanner.loadCapabilities() }
                } label: {
                    HStack {
                        Text("读取能力")
                        Spacer()
                        Text(scanner.capabilities?.summaryText ?? "未读取")
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .lineLimit(2)
                            .multilineTextAlignment(.trailing)
                    }
                }
            }
        } header: {
            Text("设备")
        } footer: {
            Text("扫描走 eSCL（AirScan），和打印的 IPP 是两套服务。同一台一体机会同时出现在「打印机」和这里。")
        }
    }

    // MARK: - 参数

    private var settingsSection: some View {
        Section {
            Picker("分辨率", selection: Binding(
                get: { scanner.settings.resolution },
                set: { scanner.settings.resolution = $0 }
            )) {
                ForEach([75, 150, 300, 600], id: \.self) { dpi in
                    Text("\(dpi) dpi").tag(dpi)
                }
            }

            Picker("颜色", selection: $scanner.settings.colorMode) {
                ForEach(ScanSettings.ColorMode.allCases) { mode in
                    Text(mode.displayName).tag(mode)
                }
            }

            Picker("来源", selection: $scanner.settings.source) {
                ForEach(ScanSettings.InputSource.allCases) { source in
                    Text(source.displayName).tag(source)
                }
            }

            Picker("格式", selection: $scanner.settings.format) {
                ForEach(ScanSettings.Format.allCases) { format in
                    Text(format.displayName).tag(format)
                }
            }
        } header: {
            Text("扫描参数")
        } footer: {
            Text("300 dpi 彩色 A4 一页大约 1-3 MB。600 dpi 会明显变慢，普通文档没必要。")
        }
    }

    private var actionSection: some View {
        Section {
            Button {
                Task { await scanner.scan() }
            } label: {
                HStack {
                    Spacer()
                    if scanner.busy {
                        ProgressView().padding(.trailing, 6)
                    }
                    Text(scanner.busy ? "处理中…" : "开始扫描")
                        .fontWeight(.semibold)
                    Spacer()
                }
            }
            .disabled(scanner.selectedScanner == nil || scanner.busy)

            if let message = scanner.message {
                Text(message)
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
        }
    }

    // MARK: - 结果

    private var resultSection: some View {
        Section {
            if let image = scanner.lastImage {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxHeight: 260)
                    .frame(maxWidth: .infinity)
                    .background(Color(white: 0.95))
                    .cornerRadius(8)
            } else if scanner.lastData != nil {
                Text("拿到 PDF 字节，没法内联预览")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }

            HStack(spacing: 12) {
                Button("存相册") {
                    Task { await scanner.saveToPhotos() }
                }
                .buttonStyle(.bordered)

                Button("分享") {
                    if let url = scanner.shareURL() {
                        shareURL = url
                        showShare = true
                    }
                }
                .buttonStyle(.bordered)

                Button("直接打印") {
                    Task { await printScan() }
                }
                .buttonStyle(.borderedProminent)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Button("清空结果", role: .destructive) {
                scanner.clearResult()
            }
        } header: {
            Text("结果")
        } footer: {
            Text("「直接打印」会先把扫描图排成 PDF 再发——打印机几乎都认 PDF，但很少认 image/jpeg。")
        }
    }

    private func printScan() async {
        guard let data = scanner.lastData else { return }

        // PDF 直接发；图片先转 PDF
        if scanner.settings.format == .pdf {
            await app.printGenerated(data: data, mimeType: "application/pdf", name: "扫描件.pdf")
            return
        }

        guard let image = scanner.lastImage ?? UIImage(data: data) else {
            await app.printGenerated(data: data, mimeType: scanner.settings.format.rawValue, name: "扫描件")
            return
        }

        do {
            let pdf = try PDFRenderer.pdf(
                from: image,
                paper: app.settings.paper,
                scale: .fitPage,
                landscape: false
            )
            await app.printGenerated(data: pdf, mimeType: "application/pdf", name: "扫描件.pdf")
        } catch {
            app.appendLog(.error, "扫描件转 PDF 失败：\(AppState.describe(error))")
        }
    }
}

/// UIActivityViewController 的 SwiftUI 壳子。
struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

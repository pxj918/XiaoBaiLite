import SwiftUI
import UIKit
import UniformTypeIdentifiers
import XiaoBaiLiteKit

struct PrintComposerView: View {
    @EnvironmentObject private var app: AppState
    @State private var pick: PickRequest?
    @State private var pageRange = ""

    var body: some View {
        NavigationView {
            Form {
                printerSection
                layoutEntrySection
                fileSection
                paperSection
                qualitySection
                actionSection
            }
            .navigationTitle("打印")
            .navigationBarTitleDisplayMode(.inline)
            .sheet(item: $pick) { kind in
                switch kind {
                case .document:
                    DocumentPicker(
                        contentTypes: [.pdf, .image, .plainText],
                        allowsMultiple: true
                    ) { urls in
                        app.importFiles(urls)
                    } onCancel: {
                        app.appendLog(.info, "取消选文件")
                    }
                case .photo:
                    PhotoPicker(selectionLimit: 9) { images in
                        app.addPendingImages(images)
                    } onCancel: {
                        app.appendLog(.info, "取消选图")
                    }
                }
            }
        }
        .navigationViewStyle(.stack)
    }

    // MARK: - 打印机

    private var printerSection: some View {
        Section {
            if app.allPrinters.isEmpty {
                Text("先在「打印机」页选一台设备")
                    .foregroundColor(.secondary)
            } else {
                Menu {
                    ForEach(app.allPrinters) { printer in
                        Button {
                            app.selectedPrinterID = printer.id
                        } label: {
                            if app.selectedPrinterID == printer.id {
                                Label(printer.name, systemImage: "checkmark")
                            } else {
                                Text(printer.name)
                            }
                        }
                    }
                } label: {
                    HStack {
                        Text("目标设备")
                        Spacer()
                        Text(app.selectedPrinter?.name ?? "未选择")
                            .foregroundColor(.secondary)
                    }
                }

                if let printer = app.selectedPrinter {
                    HStack {
                        Text("地址")
                            .foregroundColor(.secondary)
                        Spacer()
                        Text(printer.displayTarget)
                            .font(.callout)
                    }

                    Button {
                        Task { await app.refreshCapabilities(for: printer) }
                    } label: {
                        HStack {
                            Text("查询能力")
                            Spacer()
                            if let caps = printer.capabilities {
                                Text(caps.stateText)
                                    .foregroundColor(.secondary)
                            } else {
                                Text("未查询")
                                    .foregroundColor(.secondary)
                            }
                        }
                    }

                    if let caps = printer.capabilities, !caps.supplies.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(caps.supplies) { supply in
                                HStack {
                                    Text(supply.name)
                                        .font(.caption)
                                    Spacer()
                                    Text(supply.levelText)
                                        .font(.caption)
                                        .foregroundColor(supply.isLow ? .red : .secondary)
                                }
                            }
                        }
                    }
                }
            }
        } header: {
            Text("设备")
        }
    }

    // MARK: - 排版入口

    private var layoutEntrySection: some View {
        Section {
            NavigationLink(destination: LayoutHubView()) {
                HStack(spacing: 10) {
                    Image(systemName: "square.grid.2x2")
                        .foregroundColor(.accentColor)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("排版中心")
                        Text("照片宫格 / 证件照 / 横线方格田字格")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }
            }
        }
    }

    // MARK: - 文件

    private var fileSection: some View {
        Section {
            Button {
                pick = .photo
            } label: {
                HStack {
                    Image(systemName: "photo.on.rectangle.angled")
                    Text("从相册选图片")
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }

            Button {
                pick = .document
            } label: {
                HStack {
                    Image(systemName: "doc.badge.plus")
                    Text("添加文件（PDF / 图片 / 文本）")
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }

            ForEach(app.pendingFiles, id: \.self) { url in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(url.lastPathComponent)
                            .lineLimit(1)
                        Text(sizeText(url))
                            .font(.caption2)
                            .foregroundColor(.secondary)
                    }
                    Spacer()
                    Button {
                        app.removePendingFile(url)
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundColor(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }

            if !app.pendingFiles.isEmpty {
                Button("清空队列", role: .destructive) {
                    app.clearPendingFiles()
                }
            }
        } header: {
            HStack {
                Text("内容")
                Spacer()
                Text("\(app.pendingFiles.count) 个文件")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
        } footer: {
            Text("可以一次选多个文件，客户端会按顺序一个个下发——打印机同一时刻只吃一个任务。图片和文本会先在本地排成 PDF。")
        }
    }

    private func sizeText(_ url: URL) -> String {
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        return ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)
    }

    // MARK: - 纸张

    private var paperSection: some View {
        Section {
            Picker("纸张", selection: $app.settings.paper) {
                ForEach(availablePapers) { paper in
                    Text(paper.displayName).tag(paper)
                }
            }

            Picker("单双面", selection: $app.settings.duplex) {
                ForEach(availableDuplex) { mode in
                    Text(mode.displayName).tag(mode)
                }
            }

            Picker("缩放", selection: $app.settings.scale) {
                ForEach(ScaleMode.allCases) { mode in
                    Text(mode.displayName).tag(mode)
                }
            }

            Toggle("横向", isOn: $app.settings.landscape)
        } header: {
            Text("版式")
        }
    }

    private var availablePapers: [PaperSize] {
        guard let caps = app.selectedPrinter?.capabilities, !caps.mediaSupported.isEmpty else {
            return PaperSize.allCases
        }
        return PaperSize.supported(from: caps.mediaSupported)
    }

    private var availableDuplex: [DuplexMode] {
        guard let caps = app.selectedPrinter?.capabilities, !caps.sidesSupported.isEmpty else {
            return DuplexMode.allCases
        }
        let set = Set(caps.sidesSupported)
        let hits = DuplexMode.allCases.filter { set.contains($0.rawValue) }
        return hits.isEmpty ? [.oneSided] : hits
    }

    // MARK: - 质量

    private var qualitySection: some View {
        Section {
            Picker("颜色", selection: $app.settings.color) {
                ForEach(ColorMode.allCases) { mode in
                    Text(mode.displayName).tag(mode)
                }
            }

            Picker("质量", selection: $app.settings.quality) {
                ForEach(PrintQuality.allCases) { q in
                    Text(q.displayName).tag(q)
                }
            }

            Stepper(value: $app.settings.copies, in: 1...99) {
                HStack {
                    Text("份数")
                    Spacer()
                    Text("\(app.settings.copies)")
                        .foregroundColor(.secondary)
                }
            }

            TextField("页码，例如 1-3,5（留空=全部）", text: $pageRange)
                .keyboardType(.numbersAndPunctuation)
                .autocapitalization(.none)
                .disableAutocorrection(true)
                .onChange(of: pageRange) { value in
                    let trimmed = value.trimmingCharacters(in: .whitespaces)
                    app.settings.pageRange = trimmed.isEmpty ? nil : trimmed
                }
        } header: {
            Text("输出")
        } footer: {
            Text("页码按 IPP 的 page-ranges 语法；有些打印机不支持，会被忽略。")
        }
    }

    // MARK: - 执行

    private var actionSection: some View {
        Section {
            Button {
                Task { await app.printPendingFiles() }
            } label: {
                HStack {
                    Spacer()
                    if app.busyText != nil {
                        ProgressView()
                            .padding(.trailing, 6)
                    }
                    Text(app.busyText == nil ? "开始打印" : "处理中…")
                        .fontWeight(.semibold)
                    Spacer()
                }
            }
            .disabled(app.pendingFiles.isEmpty || app.selectedPrinter == nil || app.busyText != nil)

            if let summary = app.lastJobSummary {
                VStack(alignment: .leading, spacing: 3) {
                    Text("上一次")
                        .font(.caption)
                        .foregroundColor(.secondary)
                    Text(summary)
                        .font(.caption)
                }
            }
        }
    }

    // MARK: - 选文件

}

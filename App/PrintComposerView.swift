import SwiftUI
import UniformTypeIdentifiers
import XiaoBaiLiteKit

struct PrintComposerView: View {
    @EnvironmentObject private var state: AppState
    @State private var showImporter = false
    @State private var pickedName: String?
    @State private var pickedSize: Int64 = 0
    @State private var pickedURL: URL?
    @State private var pageRange = ""

    var body: some View {
        NavigationView {
            Form {
                printerSection
                fileSection
                paperSection
                qualitySection
                actionSection
            }
            .navigationTitle("打印")
            .navigationBarTitleDisplayMode(.inline)
            .fileImporter(
                isPresented: $showImporter,
                allowedContentTypes: [.pdf, .image, .plainText],
                allowsMultipleSelection: false
            ) { result in
                handleImport(result)
            }
        }
        .navigationViewStyle(.stack)
    }

    // MARK: - 打印机

    private var printerSection: some View {
        Section {
            if state.allPrinters.isEmpty {
                Text("先在「打印机」页选一台设备")
                    .foregroundColor(.secondary)
            } else {
                Menu {
                    ForEach(state.allPrinters) { printer in
                        Button {
                            state.selectedPrinterID = printer.id
                        } label: {
                            if state.selectedPrinterID == printer.id {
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
                        Text(state.selectedPrinter?.name ?? "未选择")
                            .foregroundColor(.secondary)
                    }
                }

                if let printer = state.selectedPrinter {
                    HStack {
                        Text("地址")
                            .foregroundColor(.secondary)
                        Spacer()
                        Text(printer.displayTarget)
                            .font(.callout)
                    }

                    Button {
                        Task { await state.refreshCapabilities(for: printer) }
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
                }
            }
        } header: {
            Text("设备")
        }
    }

    // MARK: - 文件

    private var fileSection: some View {
        Section {
            Button {
                showImporter = true
            } label: {
                HStack {
                    Image(systemName: "doc.badge.plus")
                    Text("选择文件")
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }

            if let pickedName {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(pickedName)
                            .lineLimit(1)
                        Text(ByteCountFormatter.string(fromByteCount: pickedSize, countStyle: .file))
                            .font(.caption2)
                            .foregroundColor(.secondary)
                    }
                    Spacer()
                    Button {
                        self.pickedURL = nil
                        self.pickedName = nil
                        self.pickedSize = 0
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundColor(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
        } header: {
            Text("内容")
        } footer: {
            Text("支持 PDF、图片、纯文本。图片和文本会在本地排成 PDF 再发，因为打印机的 document-format-supported 里 PDF 几乎必有，image/png 基本没有。")
        }
    }

    // MARK: - 纸张

    private var paperSection: some View {
        Section {
            Picker("纸张", selection: $state.settings.paper) {
                ForEach(availablePapers) { paper in
                    Text(paper.displayName).tag(paper)
                }
            }

            Picker("单双面", selection: $state.settings.duplex) {
                ForEach(availableDuplex) { mode in
                    Text(mode.displayName).tag(mode)
                }
            }

            Picker("缩放", selection: $state.settings.scale) {
                ForEach(ScaleMode.allCases) { mode in
                    Text(mode.displayName).tag(mode)
                }
            }

            Toggle("横向", isOn: $state.settings.landscape)
        } header: {
            Text("版式")
        }
    }

    private var availablePapers: [PaperSize] {
        guard let caps = state.selectedPrinter?.capabilities, !caps.mediaSupported.isEmpty else {
            return PaperSize.allCases
        }
        return PaperSize.supported(from: caps.mediaSupported)
    }

    private var availableDuplex: [DuplexMode] {
        guard let caps = state.selectedPrinter?.capabilities, !caps.sidesSupported.isEmpty else {
            return DuplexMode.allCases
        }
        let set = Set(caps.sidesSupported)
        let hits = DuplexMode.allCases.filter { set.contains($0.rawValue) }
        return hits.isEmpty ? [.oneSided] : hits
    }

    // MARK: - 质量

    private var qualitySection: some View {
        Section {
            Picker("颜色", selection: $state.settings.color) {
                ForEach(ColorMode.allCases) { mode in
                    Text(mode.displayName).tag(mode)
                }
            }

            Picker("质量", selection: $state.settings.quality) {
                ForEach(PrintQuality.allCases) { q in
                    Text(q.displayName).tag(q)
                }
            }

            Stepper(value: $state.settings.copies, in: 1...99) {
                HStack {
                    Text("份数")
                    Spacer()
                    Text("\(state.settings.copies)")
                        .foregroundColor(.secondary)
                }
            }

            TextField("页码，例如 1-3,5（留空=全部）", text: $pageRange)
                .keyboardType(.numbersAndPunctuation)
                .autocapitalization(.none)
                .disableAutocorrection(true)
                .onChange(of: pageRange) { value in
                    let trimmed = value.trimmingCharacters(in: .whitespaces)
                    state.settings.pageRange = trimmed.isEmpty ? nil : trimmed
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
                guard let url = pickedURL else { return }
                Task { await state.printFile(at: url) }
            } label: {
                HStack {
                    Spacer()
                    if state.busyText != nil {
                        ProgressView()
                            .padding(.trailing, 6)
                    }
                    Text(state.busyText == nil ? "开始打印" : "处理中…")
                        .fontWeight(.semibold)
                    Spacer()
                }
            }
            .disabled(pickedURL == nil || state.selectedPrinter == nil || state.busyText != nil)

            if let summary = state.lastJobSummary {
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

    private func handleImport(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard let url = urls.first else { return }
            pickedURL = url
            pickedName = url.lastPathComponent
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            pickedSize = Int64(size)
            state.appendLog(.info, "已选文件 \(url.lastPathComponent)")
        case .failure(let error):
            state.appendLog(.error, "选文件失败：\(error.localizedDescription)")
        }
    }
}

import SwiftUI
import XiaoBaiLiteKit

struct PrinterListView: View {
    @EnvironmentObject private var state: AppState
    @State private var showManualSheet = false
    @State private var host = ""
    @State private var port = "631"
    @State private var path = "ipp/print"
    @State private var tls = false

    var body: some View {
        NavigationView {
            List {
                Section {
                    if state.allPrinters.isEmpty {
                        emptyRow
                    } else {
                        ForEach(state.allPrinters) { printer in
                            printerRow(printer)
                        }
                    }
                } header: {
                    HStack {
                        Text("设备")
                        Spacer()
                        Text("\(state.allPrinters.count) 台")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }

                Section {
                    Toggle(isOn: Binding(
                        get: { state.useRawChannel },
                        set: { state.useRawChannel = $0 }
                    )) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("改用 9100 直打")
                            Text("IPP 失败时用；无回执，能不能出纸取决于打印机认不认这份字节")
                                .font(.caption2)
                                .foregroundColor(.secondary)
                        }
                    }
                } header: {
                    Text("打印通道")
                }

                Section {
                    if let selected = state.selectedPrinter {
                        LabeledRow("当前设备", selected.name)
                        LabeledRow("地址", selected.displayTarget)
                        LabeledRow("IPP URI", selected.ippURI)
                        LabeledRow("来源", selected.source.rawValue)
                        if let caps = selected.capabilities {
                            LabeledRow("型号", caps.makeAndModel ?? "未知")
                            LabeledRow("状态", caps.stateText)
                            LabeledRow("纸张", "\(caps.mediaSupported.count) 种")
                            LabeledRow("格式", caps.documentFormats.prefix(3).joined(separator: ", "))
                        }
                    } else {
                        Text("还没选设备")
                            .foregroundColor(.secondary)
                    }
                } header: {
                    Text("详情")
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("小白 Lite")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button {
                        if state.isSearching {
                            state.stopDiscovery()
                        } else {
                            state.startDiscovery()
                        }
                    } label: {
                        Image(systemName: state.isSearching ? "stop.circle" : "arrow.clockwise")
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        showManualSheet = true
                    } label: {
                        Image(systemName: "plus")
                    }
                }
            }
            .sheet(isPresented: $showManualSheet) {
                manualSheet
            }
        }
        .navigationViewStyle(.stack)
    }

    // MARK: - 行

    private var emptyRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(state.isSearching ? "正在搜索…" : "还没发现设备")
                .font(.headline)
            Text("确认 iPhone 和打印机在同一个 WiFi。搜不到就用右上角 + 手动填 IP。")
                .font(.caption)
                .foregroundColor(.secondary)
        }
        .padding(.vertical, 8)
    }

    private func printerRow(_ printer: Printer) -> some View {
        Button {
            state.selectedPrinterID = printer.id
        } label: {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: state.selectedPrinterID == printer.id
                      ? "largecircle.fill.circle" : "circle")
                    .foregroundColor(state.selectedPrinterID == printer.id
                                     ? Color.accentColor : Color.secondary)
                    .padding(.top, 2)

                VStack(alignment: .leading, spacing: 3) {
                    Text(printer.name)
                        .font(.body)
                        .foregroundColor(.primary)
                        .lineLimit(1)

                    Text(printer.displayTarget + " · " + printer.source.rawValue)
                        .font(.caption)
                        .foregroundColor(.secondary)

                    if !printer.model.isEmpty {
                        Text(printer.model)
                            .font(.caption2)
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                    }
                }

                Spacer()

                if let caps = printer.capabilities {
                    statusBadge(caps)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .swipeActions(edge: .trailing) {
            Button(role: .destructive) {
                state.removePrinter(printer)
            } label: {
                Label("移除", systemImage: "trash")
            }

            Button {
                Task { await state.refreshCapabilities(for: printer) }
            } label: {
                Label("查询", systemImage: "magnifyingglass")
            }
            .tint(.blue)
        }
    }

    private func statusBadge(_ caps: PrinterCapabilities) -> some View {
        let color: Color
        switch caps.state {
        case 3: color = .green
        case 4: color = .orange
        case 5: color = .red
        default: color = .gray
        }
        return Text(caps.stateText)
            .font(.caption2)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(color.opacity(0.15), in: Capsule())
            .foregroundColor(color)
    }

    // MARK: - 手动添加

    private var manualSheet: some View {
        NavigationView {
            Form {
                Section {
                    TextField("192.168.110.51", text: $host)
                        .keyboardType(.numbersAndPunctuation)
                        .autocapitalization(.none)
                        .disableAutocorrection(true)
                    TextField("631", text: $port)
                        .keyboardType(.numberPad)
                    TextField("ipp/print", text: $path)
                        .autocapitalization(.none)
                        .disableAutocorrection(true)
                    Toggle("使用 HTTPS（ipps）", isOn: $tls)
                } header: {
                    Text("打印机地址")
                } footer: {
                    Text("路径多数是 ipp/print；有的机器是 ipp 或直接 /。填错了会 404。")
                }
            }
            .navigationTitle("手动添加")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { showManualSheet = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("添加") {
                        state.addManualPrinter(host: host, port: port, path: path, tls: tls)
                        host = ""
                        port = "631"
                        path = "ipp/print"
                        tls = false
                        showManualSheet = false
                    }
                    .disabled(host.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
        .navigationViewStyle(.stack)
    }
}

struct LabeledRow: View {
    let title: String
    let value: String

    init(_ title: String, _ value: String) {
        self.title = title
        self.value = value
    }

    var body: some View {
        HStack(alignment: .top) {
            Text(title)
                .foregroundColor(.secondary)
            Spacer(minLength: 12)
            Text(value)
                .multilineTextAlignment(.trailing)
                .lineLimit(2)
                .font(.callout)
        }
    }
}

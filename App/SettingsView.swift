import SwiftUI
import XiaoBaiLiteKit

struct SettingsView: View {
    @EnvironmentObject private var app: AppState
    @State private var showClearHistory = false

    var body: some View {
        NavigationView {
            Form {
                printDefaultsSection
                channelSection
                queueSection
                dataSection
                aboutSection
            }
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.inline)
        }
        .navigationViewStyle(.stack)
        .alert("清空历史？", isPresented: $showClearHistory) {
            Button("取消", role: .cancel) {}
            Button("清空", role: .destructive) { app.clearHistory() }
        } message: {
            Text("只删记录，不删原文件。")
        }
    }

    // MARK: - 默认参数

    private var printDefaultsSection: some View {
        Section {
            Picker("纸张", selection: $app.settings.paper) {
                ForEach(PaperSize.allCases) { size in
                    Text(size.displayName).tag(size)
                }
            }

            Picker("单双面", selection: $app.settings.duplex) {
                ForEach(DuplexMode.allCases) { mode in
                    Text(mode.displayName).tag(mode)
                }
            }

            Picker("颜色", selection: $app.settings.color) {
                ForEach(ColorMode.allCases) { mode in
                    Text(mode.displayName).tag(mode)
                }
            }

            Picker("质量", selection: $app.settings.quality) {
                ForEach(PrintQuality.allCases) { item in
                    Text(item.displayName).tag(item)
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

            Toggle("横向", isOn: $app.settings.landscape)
        } header: {
            Text("默认打印参数")
        } footer: {
            Text("这里改的是全局默认值。打印页和排版中心都读这一份，改一次处处生效。")
        }
    }

    // MARK: - 通道

    private var channelSection: some View {
        Section {
            Toggle(isOn: $app.useRawChannel) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("改用 9100 直打")
                    Text("IPP 失败时用。无回执，能否出纸取决于打印机认不认这份字节")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                }
            }
        } header: {
            Text("打印通道")
        }
    }

    // MARK: - 打印机队列

    private var queueSection: some View {
        Section {
            Button {
                Task { await app.refreshRemoteJobs() }
            } label: {
                HStack {
                    Text("刷新打印机队列")
                    Spacer()
                    if app.isLoadingJobs {
                        ProgressView()
                    } else {
                        Text("\(app.remoteJobs.count) 个")
                            .foregroundColor(.secondary)
                    }
                }
            }
            .disabled(app.selectedPrinter == nil || app.isLoadingJobs)

            ForEach(app.remoteJobs) { job in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(job.name)
                            .lineLimit(1)
                        Text(job.stateText)
                            .font(.caption2)
                            .foregroundColor(.secondary)
                    }
                    Spacer()
                    Button("取消") {
                        Task { await app.cancelRemoteJob(job) }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
        } header: {
            Text("打印机队列")
        } footer: {
            Text("来自 IPP 的 Get-Jobs。只能取消还在排队的任务，已经开始出纸的取消不掉。")
        }
    }

    // MARK: - 数据

    private var dataSection: some View {
        Section {
            HStack {
                Text("历史记录")
                Spacer()
                Text("\(app.history.records.count) 条")
                    .foregroundColor(.secondary)
            }

            Button("清空历史", role: .destructive) {
                showClearHistory = true
            }

            Button("清空日志", role: .destructive) {
                app.clearLog()
            }

            Button("清空待打队列", role: .destructive) {
                app.clearPendingFiles()
            }
        } header: {
            Text("数据")
        } footer: {
            Text("历史只存文件名、大小、状态这些元数据，不存文件本体。")
        }
    }

    // MARK: - 关于

    private var aboutSection: some View {
        Section {
            HStack {
                Text("版本")
                Spacer()
                Text(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0")
                    .foregroundColor(.secondary)
            }
            HStack {
                Text("Bundle")
                Spacer()
                Text(Bundle.main.bundleIdentifier ?? "-")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            HStack {
                Text("协议")
                Spacer()
                Text("IPP/1.1 · eSCL · RAW 9100")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
        } header: {
            Text("关于")
        } footer: {
            Text("只走局域网，不连任何服务器。云打印、远程打印这类功能需要服务端，这个 App 故意不做。")
        }
    }
}

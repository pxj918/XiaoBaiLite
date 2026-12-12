import SwiftUI
import XiaoBaiLiteKit

struct HistoryView: View {
    @EnvironmentObject private var app: AppState
    @State private var showClearConfirm = false

    var body: some View {
        NavigationView {
            List {
                if app.history.records.isEmpty {
                    Section {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("还没有打印记录")
                                .font(.headline)
                            Text("打过的任务会记在这里，点一下可以重新排进队列。")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                        .padding(.vertical, 6)
                    }
                } else {
                    Section {
                        ForEach(app.history.records) { record in
                            row(record)
                        }
                    } header: {
                        HStack {
                            Text("最近 \(app.history.records.count) 条")
                            Spacer()
                            Text("未完成 \(app.history.unfinishedCount)")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("记录")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("清空") {
                        showClearConfirm = true
                    }
                    .disabled(app.history.records.isEmpty)
                }
            }
            .alert("清空全部记录？", isPresented: $showClearConfirm) {
                Button("取消", role: .cancel) {}
                Button("清空", role: .destructive) {
                    app.clearHistory()
                }
            } message: {
                Text("只删记录，不删原文件。")
            }
        }
        .navigationViewStyle(.stack)
    }

    private func row(_ record: PrintJobRecord) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline) {
                Text(record.fileName)
                    .font(.body)
                    .lineLimit(1)
                Spacer()
                Text(record.outcome.rawValue)
                    .font(.caption2)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(color(record.outcome).opacity(0.15), in: Capsule())
                    .foregroundColor(color(record.outcome))
            }

            Text("\(record.printerName) · \(record.summary)")
                .font(.caption)
                .foregroundColor(.secondary)

            Text(timeText(record.createdAt))
                .font(.caption2)
                .foregroundColor(.secondary)

            if !record.message.isEmpty {
                Text(record.message)
                    .font(.caption2)
                    .foregroundColor(.secondary)
                    .lineLimit(2)
            }

            HStack(spacing: 12) {
                Button("重打") {
                    app.reprint(record)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button("删除", role: .destructive) {
                    app.removeHistory(record)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Spacer()
            }
            .padding(.top, 2)
        }
        .padding(.vertical, 4)
    }

    private func color(_ outcome: PrintJobRecord.Outcome) -> Color {
        switch outcome {
        case .queued: return .secondary
        case .sent: return .blue
        case .completed: return .green
        case .failed: return .red
        case .canceled: return .orange
        }
    }

    private func timeText(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "MM-dd HH:mm:ss"
        return formatter.string(from: date)
    }
}

import SwiftUI

struct LogView: View {
    @EnvironmentObject private var state: AppState

    var body: some View {
        NavigationView {
            List {
                ForEach(state.log.reversed()) { entry in
                    LogRow(entry: entry)
                }
            }
            .listStyle(.plain)
            .navigationTitle("日志")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("清空") {
                        state.clearLog()
                    }
                    .disabled(state.log.isEmpty)
                }
            }
        }
        .navigationViewStyle(.stack)
    }
}

struct LogRow: View {
    let entry: LogEntry

    private var color: Color {
        switch entry.level {
        case .info: return .secondary
        case .ok: return .green
        case .warn: return .orange
        case .error: return .red
        }
    }

    private var timeText: String {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter.string(from: entry.date)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(entry.level.rawValue)
                    .font(.caption2)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(color.opacity(0.15), in: Capsule())
                    .foregroundColor(color)
                Text(timeText)
                    .font(.caption2)
                    .foregroundColor(.secondary)
                Spacer()
            }
            Text(entry.text)
                .font(.caption)
                .foregroundColor(.primary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 3)
    }
}

import SwiftUI
import XiaoBaiLiteKit

@main
struct XiaoBaiLiteApp: App {
    @StateObject private var state = AppState()
    @StateObject private var scanner = ScannerState()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(state)
                .environmentObject(scanner)
                .onOpenURL { url in
                    // 从别的 App「拷贝到小白 Lite」进来的文件，直接排进打印队列
                    guard url.isFileURL else { return }
                    state.addPendingFile(url)
                }
        }
    }
}

struct RootView: View {
    @EnvironmentObject private var state: AppState
    @State private var tab = 0

    var body: some View {
        TabView(selection: $tab) {
            PrinterListView()
                .tabItem { Label("打印机", systemImage: "printer") }
                .tag(0)

            PrintComposerView()
                .tabItem { Label("打印", systemImage: "doc.text") }
                .tag(1)

            ScanView()
                .tabItem { Label("扫描", systemImage: "scanner") }
                .tag(2)

            HistoryView()
                .tabItem { Label("记录", systemImage: "clock.arrow.circlepath") }
                .tag(3)

            SettingsView()
                .tabItem { Label("设置", systemImage: "gearshape") }
                .tag(4)
        }
        .overlay(alignment: .top) {
            if let busy = state.busyText {
                BusyBanner(text: busy)
                    .padding(.top, 8)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.2), value: state.busyText)
        .onAppear {
            state.startDiscovery()
        }
    }
}

struct BusyBanner: View {
    let text: String

    var body: some View {
        HStack(spacing: 10) {
            ProgressView()
                .progressViewStyle(.circular)
            Text(text)
                .font(.footnote)
                .lineLimit(2)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().stroke(Color.secondary.opacity(0.25), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.08), radius: 6, y: 2)
    }
}

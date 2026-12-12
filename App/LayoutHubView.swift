import SwiftUI
import UIKit
import UniformTypeIdentifiers
import XiaoBaiLiteKit

/// 排版中心入口。三块：图片宫格、证件照、纸张模板。
struct LayoutHubView: View {
    var body: some View {
        List {
            Section {
                NavigationLink(destination: PhotoGridView()) {
                    hubRow(icon: "square.grid.3x3", title: "照片排版",
                           detail: "一张图在相纸上排 1/2/4/6/9 份")
                }
                NavigationLink(destination: IDPhotoView()) {
                    hubRow(icon: "person.crop.square", title: "证件照",
                           detail: "一寸/二寸/护照/签证，自动裁切排满")
                }
            } header: {
                Text("图片")
            }

            Section {
                NavigationLink(destination: TemplateView()) {
                    hubRow(icon: "doc.plaintext", title: "纸张模板",
                           detail: "横线、方格、田字格、五线谱、待办、错题")
                }
            } header: {
                Text("空白纸")
            } footer: {
                Text("所有排版都在手机上画成 PDF 再发出去，打印机只负责把 PDF 印出来。")
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("排版中心")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func hubRow(icon: String, title: String, detail: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .frame(width: 28)
                .foregroundColor(.accentColor)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(detail)
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
        }
    }
}

// MARK: - 照片宫格

struct PhotoGridView: View {
    @EnvironmentObject private var app: AppState
    @State private var image: UIImage?
    @State private var pick: PickRequest?
    @State private var columns = 2
    @State private var rows = 3
    @State private var cutLines = true
    @State private var working = false

    private struct GridPreset: Identifiable {
        let id: String
        let columns: Int
        let rows: Int
    }

    private var presets: [GridPreset] {
        [
            GridPreset(id: "1x1", columns: 1, rows: 1),
            GridPreset(id: "1x2", columns: 1, rows: 2),
            GridPreset(id: "2x2", columns: 2, rows: 2),
            GridPreset(id: "2x3", columns: 2, rows: 3),
            GridPreset(id: "3x3", columns: 3, rows: 3)
        ]
    }

    private var presetTitles: [String: String] {
        ["1x1": "1 张", "1x2": "2 张", "2x2": "4 张", "2x3": "6 张", "3x3": "9 张"]
    }

    var body: some View {
        Form {
            Section {
                Button {
                    pick = .photo
                } label: {
                    HStack {
                        Image(systemName: "photo.on.rectangle")
                        Text(image == nil ? "从相册选图片" : "重新选（相册）")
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
                        Image(systemName: "folder")
                        Text("从「文件」里选")
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }

                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .frame(maxHeight: 200)
                        .frame(maxWidth: .infinity)
                        .background(Color(white: 0.95))
                        .cornerRadius(8)
                }
            } header: {
                Text("图片")
            }

            Section {
                Picker("张数", selection: Binding(
                    get: { "\(columns)x\(rows)" },
                    set: { value in
                        if let preset = presets.first(where: { $0.id == value }) {
                            columns = preset.columns
                            rows = preset.rows
                        }
                    }
                )) {
                    ForEach(presets) { preset in
                        Text(presetTitles[preset.id] ?? preset.id).tag(preset.id)
                    }
                }

                Toggle("画裁切虚线", isOn: $cutLines)
            } header: {
                Text("排版")
            } footer: {
                Text("纸张沿用「设置」里的默认纸张。相纸建议先在设置里改成 4×6 英寸。")
            }

            Section {
                Button {
                    Task { await printSheet() }
                } label: {
                    HStack {
                        Spacer()
                        if working { ProgressView().padding(.trailing, 6) }
                        Text(working ? "生成中…" : "生成并打印").fontWeight(.semibold)
                        Spacer()
                    }
                }
                .disabled(image == nil || working)
            }
        }
        .navigationTitle("照片排版")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $pick) { kind in
            switch kind {
            case .photo:
                PhotoPicker(selectionLimit: 1) { images in
                    guard let first = images.first else {
                        app.appendLog(.warn, "这张图没取到，换个格式再试")
                        return
                    }
                    image = first
                    app.appendLog(.info, "已选图 \(Int(first.size.width))×\(Int(first.size.height))")
                }
            case .document:
                DocumentPicker(contentTypes: [.image], allowsMultiple: false) { urls in
                    guard let url = urls.first else { return }
                    loadImage(at: url)
                }
            }
        }
    }

    private func loadImage(at url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let picked = UIImage(contentsOfFile: url.path) else {
            app.appendLog(.error, "这张图读不出来：\(url.lastPathComponent)")
            return
        }
        image = picked
        app.appendLog(.info, "已选图 \(Int(picked.size.width))×\(Int(picked.size.height))")
    }

    private func printSheet() async {
        guard let image else { return }
        working = true
        defer { working = false }

        do {
            let pdf = try LayoutEngine.repeatSheet(
                image: image,
                paper: app.settings.paper,
                columns: columns,
                rows: rows,
                drawCutLines: cutLines
            )
            await app.printGenerated(
                data: pdf,
                mimeType: "application/pdf",
                name: "照片排版-\(columns)x\(rows).pdf"
            )
        } catch {
            app.appendLog(.error, "排版失败：\(AppState.describe(error))")
        }
    }
}

// MARK: - 证件照

struct IDPhotoView: View {
    @EnvironmentObject private var app: AppState
    @State private var image: UIImage?
    @State private var pick: PickRequest?
    @State private var spec: IDPhotoSpec = .oneInch
    @State private var cutLines = true
    @State private var working = false

    var body: some View {
        Form {
            Section {
                Button {
                    pick = .photo
                } label: {
                    HStack {
                        Image(systemName: "person.crop.rectangle")
                        Text(image == nil ? "从相册选人像" : "重新选（相册）")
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
                        Image(systemName: "folder")
                        Text("从「文件」里选")
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }

                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .frame(maxHeight: 200)
                        .frame(maxWidth: .infinity)
                        .background(Color(white: 0.95))
                        .cornerRadius(8)
                }
            } header: {
                Text("原图")
            } footer: {
                Text("脸大致在中间就行，客户端会按规格等比放大后居中裁切，不会把人拉变形。")
            }

            Section {
                Picker("规格", selection: $spec) {
                    ForEach(IDPhotoSpec.allCases) { item in
                        Text(item.displayName).tag(item)
                    }
                }

                Toggle("画裁切虚线", isOn: $cutLines)

                HStack {
                    Text("一张 6 寸纸能排")
                    Spacer()
                    Text(capacityText)
                        .foregroundColor(.secondary)
                }
            } header: {
                Text("规格")
            } footer: {
                Text("按 4×6 英寸相纸、3mm 边距、2mm 间距计算。")
            }

            Section {
                Button {
                    Task { await printSheet() }
                } label: {
                    HStack {
                        Spacer()
                        if working { ProgressView().padding(.trailing, 6) }
                        Text(working ? "生成中…" : "生成并打印").fontWeight(.semibold)
                        Spacer()
                    }
                }
                .disabled(image == nil || working)
            }
        }
        .navigationTitle("证件照")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $pick) { kind in
            switch kind {
            case .photo:
                PhotoPicker(selectionLimit: 1) { images in
                    guard let first = images.first else {
                        app.appendLog(.warn, "这张图没取到，换个格式再试")
                        return
                    }
                    image = first
                    app.appendLog(.info, "已选图 \(Int(first.size.width))×\(Int(first.size.height))")
                }
            case .document:
                DocumentPicker(contentTypes: [.image], allowsMultiple: false) { urls in
                    guard let url = urls.first else { return }
                    loadImage(at: url)
                }
            }
        }
    }

    private var capacityText: String {
        let capacity = LayoutEngine.idPhotoCapacity(spec: spec)
        return "\(capacity.columns) × \(capacity.rows) = \(capacity.columns * capacity.rows) 张"
    }

    private func loadImage(at url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let picked = UIImage(contentsOfFile: url.path) else {
            app.appendLog(.error, "这张图读不出来：\(url.lastPathComponent)")
            return
        }
        image = picked
        app.appendLog(.info, "已选图 \(Int(picked.size.width))×\(Int(picked.size.height))")
    }

    private func printSheet() async {
        guard let image else { return }
        working = true
        defer { working = false }

        do {
            let pdf = try LayoutEngine.idPhotoSheet(
                image: image,
                spec: spec,
                paper: .photo4x6,
                drawCutLines: cutLines
            )
            await app.printGenerated(
                data: pdf,
                mimeType: "application/pdf",
                name: "证件照-\(spec.displayName).pdf"
            )
        } catch {
            app.appendLog(.error, "排版失败：\(AppState.describe(error))")
        }
    }
}

// MARK: - 纸张模板

struct TemplateView: View {
    @EnvironmentObject private var app: AppState
    @State private var template: PaperTemplate = .lined
    @State private var paper: PaperSize = .a4
    @State private var landscape = false
    @State private var working = false

    var body: some View {
        Form {
            Section {
                ForEach(PaperTemplate.allCases) { item in
                    Button {
                        template = item
                    } label: {
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: template == item ? "largecircle.fill.circle" : "circle")
                                .foregroundColor(template == item ? .accentColor : .secondary)
                                .padding(.top, 1)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.displayName)
                                    .foregroundColor(.primary)
                                Text(item.detail)
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                            Spacer()
                        }
                    }
                    .buttonStyle(.plain)
                }
            } header: {
                Text("模板")
            }

            Section {
                Picker("纸张", selection: $paper) {
                    ForEach(PaperSize.allCases) { size in
                        Text(size.displayName).tag(size)
                    }
                }
                Toggle("横向", isOn: $landscape)
            } header: {
                Text("纸张")
            }

            Section {
                Button {
                    Task { await printTemplate() }
                } label: {
                    HStack {
                        Spacer()
                        if working { ProgressView().padding(.trailing, 6) }
                        Text(working ? "生成中…" : "生成并打印").fontWeight(.semibold)
                        Spacer()
                    }
                }
                .disabled(working)
            }
        }
        .navigationTitle("纸张模板")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func printTemplate() async {
        working = true
        defer { working = false }

        do {
            let pdf = try TemplateRenderer.pdf(
                template: template,
                paper: paper,
                landscape: landscape
            )
            await app.printGenerated(
                data: pdf,
                mimeType: "application/pdf",
                name: "\(template.displayName).pdf"
            )
        } catch {
            app.appendLog(.error, "模板生成失败：\(AppState.describe(error))")
        }
    }
}

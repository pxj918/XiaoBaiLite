import SwiftUI
import UIKit
import PhotosUI
import UniformTypeIdentifiers

/// 选文件 / 选图 的 UIKit 包装。
///
/// 为什么不用 SwiftUI 的 `.fileImporter`：
/// 它挂在 `Form` / `List` 里的 `Button` 上时，点一下会把行重建，
/// 展示请求在 iOS 15 上直接被吞掉——表现就是「点了没反应」。
/// 另外 `.fileImporter` 给的是 security-scoped URL，延迟到打印时才去读，
/// 很容易 scope 已过期导致「文件读不出来」。
/// 这里统一改成 `UIDocumentPickerViewController(asCopy: true)`，
/// 拿到的是 app 自己 tmp 里的普通文件，随手就能读。
struct DocumentPicker: UIViewControllerRepresentable {
    var contentTypes: [UTType] = [.pdf, .image, .plainText]
    var allowsMultiple = true
    var onPick: ([URL]) -> Void
    var onCancel: () -> Void = {}

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(
            forOpeningContentTypes: contentTypes,
            asCopy: true
        )
        picker.allowsMultipleSelection = allowsMultiple
        picker.shouldShowFileExtensions = true
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        private let parent: DocumentPicker
        init(_ parent: DocumentPicker) { self.parent = parent }

        func documentPicker(_ controller: UIDocumentPickerViewController,
                            didPickDocumentsAt urls: [URL]) {
            parent.onPick(urls)
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            parent.onCancel()
        }
    }
}

/// 相册选图。走 PHPicker，不需要相册读取权限（系统只把选中的那张交给 app）。
/// 比「从文件里翻照片」好用得多，也不会出现 iCloud 原图没下载导致的灰格。
struct PhotoPicker: UIViewControllerRepresentable {
    var selectionLimit = 1
    var onPick: ([UIImage]) -> Void
    var onCancel: () -> Void = {}

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIViewController(context: Context) -> PHPickerViewController {
        var config = PHPickerConfiguration(photoLibrary: .shared())
        config.filter = .images
        config.selectionLimit = selectionLimit
        config.preferredAssetRepresentationMode = .current
        let picker = PHPickerViewController(configuration: config)
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: PHPickerViewController, context: Context) {}

    final class Coordinator: NSObject, PHPickerViewControllerDelegate {
        private let parent: PhotoPicker
        init(_ parent: PhotoPicker) { self.parent = parent }

        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            guard !results.isEmpty else {
                parent.onCancel()
                return
            }

            // 保持用户勾选的顺序：先占位，回调里按 index 填回去。
            var slots = [UIImage?](repeating: nil, count: results.count)
            let lock = NSLock()
            let group = DispatchGroup()
            var pending = 0

            for (index, result) in results.enumerated() {
                let provider = result.itemProvider
                guard provider.canLoadObject(ofClass: UIImage.self) else { continue }
                pending += 1
                group.enter()
                provider.loadObject(ofClass: UIImage.self) { object, _ in
                    defer { group.leave() }
                    guard let image = object as? UIImage else { return }
                    lock.lock()
                    slots[index] = image
                    lock.unlock()
                }
            }

            guard pending > 0 else {
                parent.onPick([])
                return
            }

            group.notify(queue: .main) {
                self.parent.onPick(slots.compactMap { $0 })
            }
        }
    }
}

/// 一个界面同时需要「选文件」和「选图」时，用这个枚举驱动 `.sheet(item:)`。
/// 两个 `.fileImporter` / 两个 `.sheet(isPresented:)` 挂在同一个视图上会互相顶掉，
/// 必须收敛成一个 item 状态。
enum PickRequest: String, Identifiable {
    case document
    case photo

    var id: String { rawValue }
}

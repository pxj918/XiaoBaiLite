import SwiftUI
import UIKit
import PhotosUI
import UniformTypeIdentifiers

/// 选文件 / 选图，统一走「真·modal present」。
///
/// 踩过的两个坑，都记在这里：
///
/// 1. 不能用 SwiftUI 的 `.fileImporter`。它挂在 `Form` 里的 `Button` 上时，
///    点一下行会重建，展示请求在 iOS 15 上直接被吞掉，表现是「点了没反应」。
///
/// 2. 更不能用 `.sheet { PHPickerViewController 的包装 }`。
///    `PHPickerViewController` 和 `UIDocumentPickerViewController` 都是
///    远程视图服务（PhotosPicker / DocumentManagerUICore），必须由系统以
///    modal 方式 present。当成子控制器塞进 SwiftUI 的 sheet 容器里，
///    界面会正常画出来，但触摸事件进不去——「取消」「添加」全点不动，
///    sheet 还会顶到状态栏上。
///
/// 所以这里不用任何 SwiftUI 展示修饰符，直接找到当前最顶层的
/// UIViewController 去 present。delegate 是 weak 的，必须自己持有。
enum PickerLauncher {

    // 持有正在展示的 picker 和它的 delegate（delegate 是 weak，不持有就会被释放）
    private static var activePicker: UIViewController?
    private static var activeDelegate: AnyObject?

    /// 是否已经有一个 picker 正在屏幕上。
    ///
    /// 注意不能用 `activePicker != nil` 判断：PHPicker 允许下拉关闭，
    /// 那种情况下 `didFinishPicking` 根本不会回调，句柄会一直挂着，
    /// 之后所有选择请求都会被误判成「已经在展示了」而直接吞掉。
    private static var isPresenting: Bool {
        guard let picker = activePicker else { return false }
        return picker.presentingViewController != nil || picker.view.window != nil
    }

    // MARK: - 找宿主

    static func topViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        guard let window = scene?.windows.first(where: { $0.isKeyWindow }) ?? scene?.windows.first else {
            return nil
        }

        var top = window.rootViewController
        while let presented = top?.presentedViewController {
            if let nav = presented as? UINavigationController {
                top = nav.visibleViewController ?? nav
            } else if let tab = presented as? UITabBarController {
                top = tab.selectedViewController ?? tab
            } else {
                top = presented
            }
        }
        return top
    }

    // MARK: - 选文件

    static func presentDocument(
        contentTypes: [UTType] = [.pdf, .image, .plainText],
        allowsMultiple: Bool = true,
        onPick: @escaping ([URL]) -> Void,
        onCancel: @escaping () -> Void = {}
    ) {
        guard !isPresenting else { return }
        release()
        guard let host = topViewController() else {
            onCancel()
            return
        }

        // asCopy: true —— 拿到的是 app 自己 tmp 里的普通副本，
        // 不用再跟 security-scoped URL 的过期时间赛跑。
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: contentTypes, asCopy: true)
        picker.allowsMultipleSelection = allowsMultiple
        picker.shouldShowFileExtensions = true

        let delegate = DocumentDelegate(onPick: onPick, onCancel: onCancel)
        picker.delegate = delegate

        activePicker = picker
        activeDelegate = delegate

        picker.modalPresentationStyle = .formSheet
        host.present(picker, animated: true)
    }

    // MARK: - 选图

    static func presentPhoto(
        selectionLimit: Int = 1,
        onPick: @escaping ([UIImage]) -> Void,
        onCancel: @escaping () -> Void = {}
    ) {
        guard !isPresenting else { return }
        release()
        guard let host = topViewController() else {
            onCancel()
            return
        }

        var config = PHPickerConfiguration(photoLibrary: .shared())
        config.filter = .images
        config.selectionLimit = max(1, selectionLimit)
        config.preferredAssetRepresentationMode = .current
        let picker = PHPickerViewController(configuration: config)

        let delegate = PhotoDelegate(onPick: onPick, onCancel: onCancel)
        picker.delegate = delegate

        activePicker = picker
        activeDelegate = delegate

        host.present(picker, animated: true)
    }

    fileprivate static func release() {
        activePicker = nil
        activeDelegate = nil
    }

    // MARK: - Delegates

    private final class DocumentDelegate: NSObject, UIDocumentPickerDelegate {
        private let onPick: ([URL]) -> Void
        private let onCancel: () -> Void

        init(onPick: @escaping ([URL]) -> Void, onCancel: @escaping () -> Void) {
            self.onPick = onPick
            self.onCancel = onCancel
        }

        func documentPicker(_ controller: UIDocumentPickerViewController,
                            didPickDocumentsAt urls: [URL]) {
            PickerLauncher.release()
            onPick(urls)
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            PickerLauncher.release()
            onCancel()
        }
    }

    private final class PhotoDelegate: NSObject, PHPickerViewControllerDelegate {
        private let onPick: ([UIImage]) -> Void
        private let onCancel: () -> Void

        init(onPick: @escaping ([UIImage]) -> Void, onCancel: @escaping () -> Void) {
            self.onPick = onPick
            self.onCancel = onCancel
        }

        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            PickerLauncher.release()

            guard !results.isEmpty else {
                onCancel()
                return
            }

            // 按用户勾选顺序占位，回调里填回去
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
                onPick([])
                return
            }

            group.notify(queue: .main) {
                self.onPick(slots.compactMap { $0 })
            }
        }
    }
}

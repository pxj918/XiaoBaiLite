import UIKit
import XiaoBaiLiteKit

/// 把输入统一变成 PDF 字节。
///
/// 为什么要统一：IPP 打印机的 `document-format-supported` 里
/// `application/pdf` 几乎是必选项，而 `image/jpeg` 不一定有、`image/png` 基本没有。
/// 与其赌打印机支持什么，不如在客户端把图片排成 PDF，只发一种格式。
enum PDFRenderer {

    /// 毫米转 PDF 点（1 点 = 1/72 英寸）。
    private static func points(_ mm: Double) -> CGFloat {
        CGFloat(mm / 25.4 * 72.0)
    }

    /// 页面尺寸（点）。
    static func pageBounds(for paper: PaperSize, landscape: Bool) -> CGSize {
        let (w, h) = paper.millimeters
        let size = CGSize(width: points(w), height: points(h))
        return landscape ? CGSize(width: size.height, height: size.width) : size
    }

    /// 把一张图片排成一页 PDF。
    static func pdf(
        from image: UIImage,
        paper: PaperSize,
        scale: ScaleMode,
        landscape: Bool
    ) throws -> Data {
        let pageSize = pageBounds(for: paper, landscape: landscape)
        guard pageSize.width > 1, pageSize.height > 1 else {
            throw PrintError(.precondition, "纸张尺寸不合法")
        }

        let format = UIGraphicsPDFRendererFormat()
        format.documentInfo = [
            kCGPDFContextCreator as String: "XiaoBaiLite",
            kCGPDFContextTitle as String: "XiaoBaiLite 打印"
        ]

        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(origin: .zero, size: pageSize), format: format)

        return renderer.pdfData { context in
            context.beginPage()
            let canvas = CGRect(origin: .zero, size: pageSize)

            let imageSize = image.size
            guard imageSize.width > 0, imageSize.height > 0 else { return }

            switch scale {
            case .fitPage:
                let ratio = min(pageSize.width / imageSize.width, pageSize.height / imageSize.height)
                let drawSize = CGSize(width: imageSize.width * ratio, height: imageSize.height * ratio)
                let origin = CGPoint(
                    x: (pageSize.width - drawSize.width) / 2,
                    y: (pageSize.height - drawSize.height) / 2
                )
                image.draw(in: CGRect(origin: origin, size: drawSize))

            case .fillPage:
                let ratio = max(pageSize.width / imageSize.width, pageSize.height / imageSize.height)
                let drawSize = CGSize(width: imageSize.width * ratio, height: imageSize.height * ratio)
                let origin = CGPoint(
                    x: (pageSize.width - drawSize.width) / 2,
                    y: (pageSize.height - drawSize.height) / 2
                )
                context.cgContext.saveGState()
                context.cgContext.clip(to: canvas)
                image.draw(in: CGRect(origin: origin, size: drawSize))
                context.cgContext.restoreGState()

            case .actualSize:
                // 按 72dpi 实际尺寸画，超出页面就裁掉
                let origin = CGPoint(
                    x: (pageSize.width - imageSize.width) / 2,
                    y: (pageSize.height - imageSize.height) / 2
                )
                context.cgContext.saveGState()
                context.cgContext.clip(to: canvas)
                image.draw(in: CGRect(origin: origin, size: imageSize))
                context.cgContext.restoreGState()
            }
        }
    }

    /// 把纯文本排成 PDF，等宽字体、自动折行、超页自动翻页。
    static func pdf(
        fromPlainText text: String,
        paper: PaperSize,
        landscape: Bool
    ) throws -> Data {
        let pageSize = pageBounds(for: paper, landscape: landscape)
        let margin: CGFloat = 36
        let fontSize: CGFloat = 11
        let lineHeight = fontSize * 1.45

        let usable = CGSize(
            width: pageSize.width - margin * 2,
            height: pageSize.height - margin * 2
        )
        let linesPerPage = max(1, Int(usable.height / lineHeight))

        let font = UIFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: UIColor.black
        ]

        // 按可用宽度折行
        var wrapped: [String] = []
        for rawLine in text.components(separatedBy: .newlines) {
            if rawLine.isEmpty {
                wrapped.append("")
                continue
            }
            var current = ""
            for character in rawLine {
                let candidate = current + String(character)
                let width = (candidate as NSString).size(withAttributes: attributes).width
                if width > usable.width && !current.isEmpty {
                    wrapped.append(current)
                    current = String(character)
                } else {
                    current = candidate
                }
            }
            wrapped.append(current)
        }

        let format = UIGraphicsPDFRendererFormat()
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(origin: .zero, size: pageSize), format: format)

        return renderer.pdfData { context in
            var index = 0
            while index < wrapped.count {
                context.beginPage()
                let slice = wrapped[index..<min(index + linesPerPage, wrapped.count)]
                var y = margin
                for line in slice {
                    (line as NSString).draw(
                        at: CGPoint(x: margin, y: y),
                        withAttributes: attributes
                    )
                    y += lineHeight
                }
                index += linesPerPage
            }
            if wrapped.isEmpty {
                context.beginPage()
            }
        }
    }
}

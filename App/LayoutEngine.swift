import UIKit
import XiaoBaiLiteKit

/// 证件照规格。毫米是成品尺寸，不含出血。
enum IDPhotoSpec: String, CaseIterable, Identifiable {
    case oneInch = "一寸 25×35"
    case smallTwo = "小二寸 33×48"
    case twoInch = "二寸 35×49"
    case passport = "护照 33×48"
    case visa = "签证 35×45"
    case license = "驾照 22×32"

    var id: String { rawValue }

    var millimeters: (width: Double, height: Double) {
        switch self {
        case .oneInch: return (25, 35)
        case .smallTwo: return (33, 48)
        case .twoInch: return (35, 49)
        case .passport: return (33, 48)
        case .visa: return (35, 45)
        case .license: return (22, 32)
        }
    }

    var displayName: String { rawValue }
}

/// 排版引擎：把一张图按格子铺到相纸上。
///
/// 为什么全在客户端排：打印机的 `media` 只认整张纸，它不会帮你把 8 张一寸照
/// 摆到 6 寸相纸上。排版必须在发出去之前就画成 PDF。
enum LayoutEngine {

    private static func points(_ mm: Double) -> CGFloat {
        CGFloat(mm / 25.4 * 72.0)
    }

    static func pageSize(_ paper: PaperSize, landscape: Bool) -> CGSize {
        let (w, h) = paper.millimeters
        let size = CGSize(width: points(w), height: points(h))
        return landscape ? CGSize(width: size.height, height: size.width) : size
    }

    /// 把图片按「等比放大后居中裁切」画进 `rect`，不拉伸。
    private static func drawAspectFill(_ image: UIImage, in rect: CGRect, context: CGContext) {
        let imageSize = image.size
        guard imageSize.width > 0, imageSize.height > 0, rect.width > 0, rect.height > 0 else { return }

        let scale = max(rect.width / imageSize.width, rect.height / imageSize.height)
        let drawSize = CGSize(width: imageSize.width * scale, height: imageSize.height * scale)
        let origin = CGPoint(
            x: rect.midX - drawSize.width / 2,
            y: rect.midY - drawSize.height / 2
        )

        context.saveGState()
        context.clip(to: rect)
        image.draw(in: CGRect(origin: origin, size: drawSize))
        context.restoreGState()
    }

    /// 同一张图铺满整页，`columns × rows` 个格子。
    ///
    /// - Parameters:
    ///   - marginMM: 页边距
    ///   - gapMM: 格子间距
    ///   - drawCutLines: 是否画裁切虚线（洗照片时方便下剪刀）
    static func repeatSheet(
        image: UIImage,
        paper: PaperSize,
        columns: Int,
        rows: Int,
        marginMM: Double = 3,
        gapMM: Double = 2,
        drawCutLines: Bool = true
    ) throws -> Data {
        let cols = max(1, columns)
        let rowsCount = max(1, rows)
        let page = pageSize(paper, landscape: false)
        let margin = points(marginMM)
        let gap = points(gapMM)

        let usableWidth = page.width - margin * 2
        let usableHeight = page.height - margin * 2
        let cellWidth = (usableWidth - gap * CGFloat(cols - 1)) / CGFloat(cols)
        let cellHeight = (usableHeight - gap * CGFloat(rowsCount - 1)) / CGFloat(rowsCount)

        guard cellWidth > 1, cellHeight > 1 else {
            throw PrintError(.precondition, "格子尺寸算出来是负的，检查纸张和边距")
        }

        let format = UIGraphicsPDFRendererFormat()
        format.documentInfo = [kCGPDFContextCreator as String: "XiaoBaiLite"]
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(origin: .zero, size: page), format: format)

        return renderer.pdfData { context in
            context.beginPage()
            let cg = context.cgContext

            for row in 0..<rowsCount {
                for col in 0..<cols {
                    let rect = CGRect(
                        x: margin + CGFloat(col) * (cellWidth + gap),
                        y: margin + CGFloat(row) * (cellHeight + gap),
                        width: cellWidth,
                        height: cellHeight
                    )
                    drawAspectFill(image, in: rect, context: cg)

                    if drawCutLines {
                        cg.saveGState()
                        cg.setStrokeColor(UIColor(white: 0.6, alpha: 1).cgColor)
                        cg.setLineWidth(0.5)
                        cg.setLineDash(phase: 0, lengths: [3, 3])
                        cg.stroke(rect)
                        cg.restoreGState()
                    }
                }
            }
        }
    }

    /// 证件照：按毫米规格裁好，在相纸上排满。
    ///
    /// 返回的 PDF 里每张照片都是「等比放大后居中裁切」，所以原图不必是标准比例，
    /// 只要人脸大致在中间就行。
    static func idPhotoSheet(
        image: UIImage,
        spec: IDPhotoSpec,
        paper: PaperSize = .photo4x6,
        marginMM: Double = 3,
        gapMM: Double = 2,
        drawCutLines: Bool = true
    ) throws -> Data {
        let (specWidth, specHeight) = spec.millimeters
        let cellWidth = points(specWidth)
        let cellHeight = points(specHeight)
        let page = pageSize(paper, landscape: false)
        let margin = points(marginMM)
        let gap = points(gapMM)

        let columns = max(1, Int((page.width - margin * 2 + gap) / (cellWidth + gap)))
        let rows = max(1, Int((page.height - margin * 2 + gap) / (cellHeight + gap)))

        let format = UIGraphicsPDFRendererFormat()
        format.documentInfo = [kCGPDFContextCreator as String: "XiaoBaiLite"]
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(origin: .zero, size: page), format: format)

        return renderer.pdfData { context in
            context.beginPage()
            let cg = context.cgContext

            // 整体居中：把整块照片区域摆在纸中间
            let totalWidth = CGFloat(columns) * cellWidth + gap * CGFloat(columns - 1)
            let totalHeight = CGFloat(rows) * cellHeight + gap * CGFloat(rows - 1)
            let startX = (page.width - totalWidth) / 2
            let startY = (page.height - totalHeight) / 2

            for row in 0..<rows {
                for col in 0..<columns {
                    let rect = CGRect(
                        x: startX + CGFloat(col) * (cellWidth + gap),
                        y: startY + CGFloat(row) * (cellHeight + gap),
                        width: cellWidth,
                        height: cellHeight
                    )
                    drawAspectFill(image, in: rect, context: cg)

                    if drawCutLines {
                        cg.saveGState()
                        cg.setStrokeColor(UIColor(white: 0.55, alpha: 1).cgColor)
                        cg.setLineWidth(0.4)
                        cg.setLineDash(phase: 0, lengths: [2, 2])
                        cg.stroke(rect)
                        cg.restoreGState()
                    }
                }
            }
        }
    }

    /// 排版结果的格子数，界面上显示「这张纸能排 8 张」。
    static func idPhotoCapacity(spec: IDPhotoSpec, paper: PaperSize = .photo4x6) -> (columns: Int, rows: Int) {
        let (specWidth, specHeight) = spec.millimeters
        let cellWidth = points(specWidth)
        let cellHeight = points(specHeight)
        let page = pageSize(paper, landscape: false)
        let margin = points(3)
        let gap = points(2)

        let columns = max(1, Int((page.width - margin * 2 + gap) / (cellWidth + gap)))
        let rows = max(1, Int((page.height - margin * 2 + gap) / (cellHeight + gap)))
        return (columns, rows)
    }
}

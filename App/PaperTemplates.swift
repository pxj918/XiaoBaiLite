import UIKit
import XiaoBaiLiteKit

/// 内置纸张模板。小白的「字帖 / 错题本 / 网格纸」其实就是这个思路：
/// 客户端画好线，当 PDF 发出去。
enum PaperTemplate: String, CaseIterable, Identifiable {
    case lined = "横线纸"
    case grid5 = "方格纸 5mm"
    case grid10 = "方格纸 10mm"
    case tianzige = "田字格"
    case staff = "五线谱"
    case todo = "待办清单"
    case exam = "错题整理"

    var id: String { rawValue }
    var displayName: String { rawValue }

    var detail: String {
        switch self {
        case .lined: return "行距 8mm，适合抄写和笔记"
        case .grid5: return "5mm 方格，画图、写公式"
        case .grid10: return "10mm 方格，练大字"
        case .tianzige: return "15mm 田字格，练汉字结构"
        case .staff: return "五线谱，每行 5 线"
        case .todo: return "带勾选框的清单"
        case .exam: return "左题右答，抄错题用"
        }
    }
}

enum TemplateRenderer {

    private static func points(_ mm: Double) -> CGFloat {
        CGFloat(mm / 25.4 * 72.0)
    }

    static func pdf(
        template: PaperTemplate,
        paper: PaperSize,
        landscape: Bool = false,
        lineSpacingMM: Double = 8
    ) throws -> Data {
        let page = LayoutEngine.pageSize(paper, landscape: landscape)
        guard page.width > 10, page.height > 10 else {
            throw PrintError(.precondition, "纸张尺寸不合法")
        }

        let format = UIGraphicsPDFRendererFormat()
        format.documentInfo = [kCGPDFContextCreator as String: "XiaoBaiLite"]
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(origin: .zero, size: page), format: format)

        let margin = points(12)

        return renderer.pdfData { context in
            context.beginPage()
            let cg = context.cgContext
            let bounds = CGRect(origin: .zero, size: page)

            let gridColor = UIColor(white: 0.78, alpha: 1).cgColor
            let strongColor = UIColor(white: 0.45, alpha: 1).cgColor

            switch template {
            case .lined:
                drawLined(cg: cg, bounds: bounds, margin: margin, spacing: points(lineSpacingMM), color: gridColor)

            case .grid5:
                drawGrid(cg: cg, bounds: bounds, margin: margin, step: points(5), color: gridColor)

            case .grid10:
                drawGrid(cg: cg, bounds: bounds, margin: margin, step: points(10), color: gridColor)

            case .tianzige:
                drawTianZiGe(cg: cg, bounds: bounds, margin: margin, cell: points(15),
                             gridColor: gridColor, crossColor: UIColor(white: 0.6, alpha: 1).cgColor)

            case .staff:
                drawStaff(cg: cg, bounds: bounds, margin: margin, color: strongColor)

            case .todo:
                drawTodo(cg: cg, bounds: bounds, margin: margin, spacing: points(9), color: gridColor)

            case .exam:
                drawExam(cg: cg, bounds: bounds, margin: margin, spacing: points(7),
                         color: gridColor, textColor: UIColor.black)
            }
        }
    }

    // MARK: - 各种模板

    private static func drawLined(cg: CGContext, bounds: CGRect, margin: CGFloat, spacing: CGFloat, color: CGColor) {
        cg.saveGState()
        cg.setStrokeColor(color)
        cg.setLineWidth(0.5)
        var y = margin + spacing
        while y < bounds.height - margin {
            cg.move(to: CGPoint(x: margin, y: y))
            cg.addLine(to: CGPoint(x: bounds.width - margin, y: y))
            y += spacing
        }
        cg.strokePath()

        // 左边红色竖线，像本子
        cg.setStrokeColor(UIColor(red: 0.85, green: 0.35, blue: 0.35, alpha: 0.7).cgColor)
        cg.setLineWidth(0.8)
        cg.move(to: CGPoint(x: margin + points(8), y: margin))
        cg.addLine(to: CGPoint(x: margin + points(8), y: bounds.height - margin))
        cg.strokePath()
        cg.restoreGState()
    }

    private static func drawGrid(cg: CGContext, bounds: CGRect, margin: CGFloat, step: CGFloat, color: CGColor) {
        cg.saveGState()
        cg.setStrokeColor(color)
        cg.setLineWidth(0.4)
        var x = margin
        while x < bounds.width - margin {
            cg.move(to: CGPoint(x: x, y: margin))
            cg.addLine(to: CGPoint(x: x, y: bounds.height - margin))
            x += step
        }
        var y = margin
        while y < bounds.height - margin {
            cg.move(to: CGPoint(x: margin, y: y))
            cg.addLine(to: CGPoint(x: bounds.width - margin, y: y))
            y += step
        }
        cg.strokePath()
        cg.restoreGState()
    }

    private static func drawTianZiGe(
        cg: CGContext,
        bounds: CGRect,
        margin: CGFloat,
        cell: CGFloat,
        gridColor: CGColor,
        crossColor: CGColor
    ) {
        cg.saveGState()
        var y = margin
        while y + cell <= bounds.height - margin {
            var x = margin
            while x + cell <= bounds.width - margin {
                let rect = CGRect(x: x, y: y, width: cell, height: cell)

                cg.setStrokeColor(gridColor)
                cg.setLineWidth(0.6)
                cg.stroke(rect)

                cg.setStrokeColor(crossColor)
                cg.setLineWidth(0.4)
                cg.setLineDash(phase: 0, lengths: [2, 2])
                cg.move(to: CGPoint(x: rect.midX, y: rect.minY))
                cg.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
                cg.move(to: CGPoint(x: rect.minX, y: rect.midY))
                cg.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
                cg.strokePath()
                cg.setLineDash(phase: 0, lengths: [])

                x += cell
            }
            y += cell
        }
        cg.restoreGState()
    }

    private static func drawStaff(cg: CGContext, bounds: CGRect, margin: CGFloat, color: CGColor) {
        cg.saveGState()
        cg.setStrokeColor(color)
        cg.setLineWidth(0.5)

        let lineGap = points(2)
        let groupGap = points(14)
        var top = margin + groupGap

        while top + lineGap * 4 < bounds.height - margin {
            for index in 0..<5 {
                let y = top + CGFloat(index) * lineGap
                cg.move(to: CGPoint(x: margin, y: y))
                cg.addLine(to: CGPoint(x: bounds.width - margin, y: y))
            }
            cg.strokePath()
            top += lineGap * 4 + groupGap
        }
        cg.restoreGState()
    }

    private static func drawTodo(cg: CGContext, bounds: CGRect, margin: CGFloat, spacing: CGFloat, color: CGColor) {
        cg.saveGState()
        cg.setStrokeColor(color)
        cg.setLineWidth(0.5)

        let box = points(4.5)
        var y = margin
        while y + spacing <= bounds.height - margin {
            let rect = CGRect(x: margin, y: y + (spacing - box) / 2, width: box, height: box)
            cg.stroke(rect)

            cg.move(to: CGPoint(x: rect.maxX + points(3), y: y + spacing - 1))
            cg.addLine(to: CGPoint(x: bounds.width - margin, y: y + spacing - 1))
            y += spacing
        }
        cg.strokePath()
        cg.restoreGState()
    }

    private static func drawExam(
        cg: CGContext,
        bounds: CGRect,
        margin: CGFloat,
        spacing: CGFloat,
        color: CGColor,
        textColor: UIColor
    ) {
        let title = "错题整理"
        let attributes: [NSAttributedString.Key: Any] = [
            .font: UIFont.boldSystemFont(ofSize: 14),
            .foregroundColor: textColor
        ]
        (title as NSString).draw(at: CGPoint(x: margin, y: margin), withAttributes: attributes)

        let subtitle = "题目 / 错因 / 正确解法"
        let subAttributes: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 9),
            .foregroundColor: UIColor.darkGray
        ]
        (subtitle as NSString).draw(
            at: CGPoint(x: margin, y: margin + 20),
            withAttributes: subAttributes
        )

        cg.saveGState()
        cg.setStrokeColor(color)
        cg.setLineWidth(0.5)

        // 每道题一块：上面写题目，下面留 4 行写解答
        var y = margin + 40
        let blockHeight = spacing * 5
        while y + blockHeight <= bounds.height - margin {
            cg.setStrokeColor(UIColor(white: 0.55, alpha: 1).cgColor)
            cg.setLineWidth(0.6)
            cg.move(to: CGPoint(x: margin, y: y))
            cg.addLine(to: CGPoint(x: bounds.width - margin, y: y))
            cg.strokePath()

            cg.setStrokeColor(color)
            cg.setLineWidth(0.4)
            for line in 1..<5 {
                let ly = y + spacing * CGFloat(line) + spacing
                cg.move(to: CGPoint(x: margin + points(6), y: ly))
                cg.addLine(to: CGPoint(x: bounds.width - margin, y: ly))
            }
            cg.strokePath()

            y += blockHeight + spacing
        }
        cg.restoreGState()
    }
}

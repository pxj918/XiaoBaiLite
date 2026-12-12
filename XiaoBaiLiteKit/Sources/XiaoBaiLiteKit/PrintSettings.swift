import Foundation

/// 纸张。`ippValue` 就是 IPP 的 `media` 关键字。
public enum PaperSize: String, CaseIterable, Identifiable, Codable, Sendable {
    case a4 = "iso_a4_210x297mm"
    case a5 = "iso_a5_148x210mm"
    case b5 = "iso_b5_176x250mm"
    case letter = "na_letter_8.5x11in"
    case legal = "na_legal_8.5x14in"
    case photo4x6 = "na_index-4x6_4x6in"
    case photo5x7 = "na_5x7_5x7in"
    case photoA6 = "iso_a6_105x148mm"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .a4: return "A4 (210×297)"
        case .a5: return "A5 (148×210)"
        case .b5: return "B5 (176×250)"
        case .letter: return "Letter (8.5×11)"
        case .legal: return "Legal (8.5×14)"
        case .photo4x6: return "照片 4×6 英寸"
        case .photo5x7: return "照片 5×7 英寸"
        case .photoA6: return "照片 A6"
        }
    }

    /// 毫米尺寸，用来在客户端排版时算缩放。
    public var millimeters: (width: Double, height: Double) {
        switch self {
        case .a4: return (210, 297)
        case .a5: return (148, 210)
        case .b5: return (176, 250)
        case .letter: return (215.9, 279.4)
        case .legal: return (215.9, 355.6)
        case .photo4x6: return (101.6, 152.4)
        case .photo5x7: return (127, 177.8)
        case .photoA6: return (105, 148)
        }
    }

    /// 从打印机自报的 `media-supported` 里挑出本 App 认识的。
    public static func supported(from keywords: [String]) -> [PaperSize] {
        let set = Set(keywords)
        let hits = allCases.filter { set.contains($0.rawValue) }
        return hits.isEmpty ? [.a4] : hits
    }
}

/// 单双面。注意 IPP 的值是 `one-sided` / `two-sided-long-edge` / `two-sided-short-edge`。
public enum DuplexMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case oneSided = "one-sided"
    case longEdge = "two-sided-long-edge"
    case shortEdge = "two-sided-short-edge"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .oneSided: return "单面"
        case .longEdge: return "双面·长边翻"
        case .shortEdge: return "双面·短边翻"
        }
    }
}

/// 彩色/黑白。
public enum ColorMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case color = "color"
    case monochrome = "monochrome"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .color: return "彩色"
        case .monochrome: return "黑白"
        }
    }
}

/// 打印质量。IPP 里是 3=草稿 4=标准 5=高。
public enum PrintQuality: Int, CaseIterable, Identifiable, Codable, Sendable {
    case draft = 3
    case normal = 4
    case high = 5

    public var id: Int { rawValue }

    public var displayName: String {
        switch self {
        case .draft: return "草稿"
        case .normal: return "标准"
        case .high: return "高质量"
        }
    }
}

/// 输入缩放策略。
public enum ScaleMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case fitPage = "fit"
    case fillPage = "fill"
    case actualSize = "actual"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .fitPage: return "适合页面"
        case .fillPage: return "填满页面"
        case .actualSize: return "实际大小"
        }
    }
}

/// 一次打印的全部参数。
public struct PrintSettings: Codable, Hashable, Sendable {

    public var paper: PaperSize
    public var duplex: DuplexMode
    public var color: ColorMode
    public var quality: PrintQuality
    public var copies: Int
    public var scale: ScaleMode
    public var landscape: Bool
    public var pageRange: String?

    public init(
        paper: PaperSize = .a4,
        duplex: DuplexMode = .oneSided,
        color: ColorMode = .color,
        quality: PrintQuality = .normal,
        copies: Int = 1,
        scale: ScaleMode = .fitPage,
        landscape: Bool = false,
        pageRange: String? = nil
    ) {
        self.paper = paper
        self.duplex = duplex
        self.color = color
        self.quality = quality
        self.copies = copies
        self.scale = scale
        self.landscape = landscape
        self.pageRange = pageRange
    }

    /// 转成 IPP 的 `job-attributes` 组。
    ///
    /// 只发非默认值，减少「客户端与打印机参数冲突」的概率——
    /// 冲突时打印机会返回 `successful-ok-conflicting-attributes`，虽然不算失败，
    /// 但行为不可预期。
    public func jobAttributes() -> [IPPAttribute] {
        var attrs: [IPPAttribute] = []

        attrs.append(.keywords("media", [paper.rawValue]))

        if duplex != .oneSided {
            attrs.append(.keywords("sides", [duplex.rawValue]))
        }
        if color == .monochrome {
            attrs.append(.keywords("print-color-mode", [ColorMode.monochrome.rawValue]))
        }
        if quality != .normal {
            attrs.append(.integer("print-quality", Int32(quality.rawValue)))
        }
        if copies > 1 {
            attrs.append(.integer("copies", Int32(copies)))
        }
        if let pageRange, !pageRange.isEmpty {
            attrs.append(.keywords("page-ranges", [pageRange]))
        }
        return attrs
    }
}

import Foundation

/// 一次扫描的参数。对应 eSCL 的 `ScanSettings`。
public struct ScanSettings: Hashable, Codable, Sendable {

    /// eSCL 的 `ColorMode` 关键字。值不是给人看的，别翻译。
    public enum ColorMode: String, CaseIterable, Identifiable, Codable, Sendable {
        case color = "RGB24"
        case gray = "Grayscale8"
        case lineart = "BlackAndWhite1"

        public var id: String { rawValue }

        public var displayName: String {
            switch self {
            case .color: return "彩色"
            case .gray: return "灰度"
            case .lineart: return "黑白（线稿）"
            }
        }
    }

    public enum InputSource: String, CaseIterable, Identifiable, Codable, Sendable {
        case platen = "Platen"
        case feeder = "Feeder"

        public var id: String { rawValue }

        public var displayName: String {
            switch self {
            case .platen: return "平板"
            case .feeder: return "送稿器"
            }
        }
    }

    public enum Format: String, CaseIterable, Identifiable, Codable, Sendable {
        case jpeg = "image/jpeg"
        case png = "image/png"
        case pdf = "application/pdf"

        public var id: String { rawValue }

        public var displayName: String {
            switch self {
            case .jpeg: return "JPEG"
            case .png: return "PNG"
            case .pdf: return "PDF（多页）"
            }
        }

        public var fileExtension: String {
            switch self {
            case .jpeg: return "jpg"
            case .png: return "png"
            case .pdf: return "pdf"
            }
        }
    }

    public var colorMode: ColorMode
    /// 75 / 150 / 300 / 600，单位 dpi。
    public var resolution: Int
    public var source: InputSource
    public var format: Format
    /// 扫描区域（像素）。nil 表示用设备最大范围。
    public var widthPixels: Int?
    public var heightPixels: Int?

    public init(
        colorMode: ColorMode = .color,
        resolution: Int = 300,
        source: InputSource = .platen,
        format: Format = .jpeg,
        widthPixels: Int? = nil,
        heightPixels: Int? = nil
    ) {
        self.colorMode = colorMode
        self.resolution = resolution
        self.source = source
        self.format = format
        self.widthPixels = widthPixels
        self.heightPixels = heightPixels
    }

    /// 组装 POST 到 `/eSCL/ScanJobs` 的请求体。
    ///
    /// `pwg:DocumentFormat` 是老写法，`scan:DocumentFormatExt` 是新写法，
    /// 两个都发：老固件认前者，新固件认后者，一起发不会报错。
    public func requestXML() -> String {
        var region = ""
        if let widthPixels, let heightPixels, widthPixels > 0, heightPixels > 0 {
            region = """
              <pwg:ScanRegions>
                <pwg:ScanRegion>
                  <pwg:XOffset>0</pwg:XOffset>
                  <pwg:YOffset>0</pwg:YOffset>
                  <pwg:Width>\(widthPixels)</pwg:Width>
                  <pwg:Height>\(heightPixels)</pwg:Height>
                  <pwg:ContentRegionUnits>escl:ThreeHundredthsOfInches</pwg:ContentRegionUnits>
                </pwg:ScanRegion>
              </pwg:ScanRegions>

            """
        }

        return """
        <?xml version="1.0" encoding="UTF-8"?>
        <scan:ScanSettings xmlns:scan="http://schemas.hp.com/imaging/escl/2011/05/03" xmlns:pwg="http://www.pwg.org/schemas/2010/12/sm" xmlns:escl="http://schemas.hp.com/imaging/escl/2011/05/03">
          <pwg:Version>2.6</pwg:Version>
          <scan:Intent>Document</scan:Intent>
        \(region)  <pwg:DocumentFormat>\(XMLLite.escape(format.rawValue))</pwg:DocumentFormat>
          <scan:DocumentFormatExt>\(XMLLite.escape(format.rawValue))</scan:DocumentFormatExt>
          <pwg:InputSource>\(XMLLite.escape(source.rawValue))</pwg:InputSource>
          <scan:ColorMode>\(XMLLite.escape(colorMode.rawValue))</scan:ColorMode>
          <scan:XResolution>\(resolution)</scan:XResolution>
          <scan:YResolution>\(resolution)</scan:YResolution>
        </scan:ScanSettings>
        """
    }
}

/// 扫描仪自报的能力。字段缺就退默认值。
public struct ScannerCapabilities: Hashable, Codable, Sendable {

    public var makeAndModel: String?
    public var maxWidth: Int?
    public var maxHeight: Int?
    public var resolutions: [Int]
    public var colorModes: [String]
    public var sources: [String]
    public var formats: [String]

    public init(
        makeAndModel: String? = nil,
        maxWidth: Int? = nil,
        maxHeight: Int? = nil,
        resolutions: [Int] = [],
        colorModes: [String] = [],
        sources: [String] = [],
        formats: [String] = []
    ) {
        self.makeAndModel = makeAndModel
        self.maxWidth = maxWidth
        self.maxHeight = maxHeight
        self.resolutions = resolutions
        self.colorModes = colorModes
        self.sources = sources
        self.formats = formats
    }

    /// 从 `/eSCL/ScannerCapabilities` 的 XML 里解析。
    ///
    /// 各家固件差异很大：HP 把尺寸放在 `<scan:MaxWidth>`，兄弟放在
    /// `<scan:MaxScanWidth>`，所以两个都试。
    public init(xml: String) {
        self.makeAndModel = XMLLite.firstText("MakeAndModel", in: xml)
            ?? XMLLite.firstText("ModelName", in: xml)

        self.maxWidth = XMLLite.firstInt("MaxWidth", in: xml)
            ?? XMLLite.firstInt("MaxScanWidth", in: xml)
        self.maxHeight = XMLLite.firstInt("MaxHeight", in: xml)
            ?? XMLLite.firstInt("MaxScanHeight", in: xml)

        let xs = XMLLite.allTexts("XResolution", in: xml).compactMap { Int($0) }
        let ys = XMLLite.allTexts("YResolution", in: xml).compactMap { Int($0) }
        self.resolutions = Array(Set(xs + ys)).sorted()

        self.colorModes = Array(Set(XMLLite.allTexts("ColorMode", in: xml)))
            .filter { $0.count < 40 }
            .sorted()

        var sources: [String] = []
        if XMLLite.hasTag("Platen", in: xml) { sources.append("Platen") }
        if XMLLite.hasTag("Adf", in: xml) { sources.append("Feeder") }
        self.sources = sources

        let formats = Array(Set(XMLLite.allTexts("DocumentFormat", in: xml)
            + XMLLite.allTexts("DocumentFormatExt", in: xml)))
            .filter { $0.contains("/") }
            .sorted()
        self.formats = formats
    }

    public var supportsFeeder: Bool { sources.contains("Feeder") }

    /// 把用户选的 dpi 收敛到设备支持的范围里。
    public func nearestResolution(to wanted: Int) -> Int {
        guard !resolutions.isEmpty else { return wanted }
        return resolutions.min { abs($0 - wanted) < abs($1 - wanted) } ?? wanted
    }

    public var summaryText: String {
        var parts: [String] = []
        if let maxWidth, let maxHeight {
            parts.append("最大 \(maxWidth)×\(maxHeight) px")
        }
        if !resolutions.isEmpty {
            parts.append("dpi: \(resolutions.map(String.init).joined(separator: "/"))")
        }
        if !sources.isEmpty {
            parts.append("来源: \(sources.joined(separator: "/"))")
        }
        return parts.isEmpty ? "未自报能力" : parts.joined(separator: " · ")
    }
}

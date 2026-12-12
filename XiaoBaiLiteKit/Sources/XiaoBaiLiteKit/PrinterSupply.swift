import Foundation

/// 一个耗材（墨盒 / 硒鼓 / 维护箱）。
///
/// IPP 里 `printer-supply` 是个 collection 数组，每个成员长这样：
///
///     printer-supply-description  "Black Cartridge"
///     printer-supply-level        80
///     printer-supply-max-capacity 100
///     printer-supply-color        "#000000"
///
/// 有的固件给的是绝对量（level/max-capacity），有的是百分比，所以这里统一折算成 0-100。
public struct PrinterSupply: Identifiable, Hashable, Codable, Sendable {

    public var index: Int
    public var name: String
    /// 0-100 的百分比。取不到就是 nil。
    public var level: Int?
    public var maxCapacity: Int?
    public var colorName: String?

    public var id: Int { index }

    public init(
        index: Int,
        name: String,
        level: Int? = nil,
        maxCapacity: Int? = nil,
        colorName: String? = nil
    ) {
        self.index = index
        self.name = name
        self.level = level
        self.maxCapacity = maxCapacity
        self.colorName = colorName
    }

    public var levelText: String {
        guard let level else { return "未知" }
        return "\(level)%"
    }

    /// 低于等于 10% 就当缺墨提醒。
    public var isLow: Bool {
        guard let level else { return false }
        return level <= 10
    }

    /// 从 Get-Printer-Attributes 响应里拆出耗材列表。
    public static func list(from response: IPPResponse) -> [PrinterSupply] {
        guard let members = response.collections["printer-supply"] else { return [] }

        return members.enumerated().compactMap { offset, member in
            let name = member["printer-supply-description"]?.stringValue
                ?? member["printer-supply"]?.stringValue
                ?? "耗材 \(offset + 1)"

            let maxCapacity = member["printer-supply-max-capacity"]?.intValue
            let rawLevel = member["printer-supply-level"]?.intValue

            var level = rawLevel
            if let rawLevel, let maxCapacity, maxCapacity > 0, rawLevel > 100 {
                // 绝对量，折算百分比
                level = Int((Double(rawLevel) / Double(maxCapacity) * 100).rounded())
            }
            if let l = level {
                level = min(100, max(0, l))
            }

            return PrinterSupply(
                index: offset,
                name: name,
                level: level,
                maxCapacity: maxCapacity,
                colorName: member["printer-supply-color"]?.stringValue
            )
        }
    }
}

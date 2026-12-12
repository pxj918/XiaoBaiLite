import Foundation

/// 一个解码后的属性组。
public struct IPPGroup: Equatable, Sendable {
    public let delimiter: UInt8
    public let attributes: [IPPAttribute]

    public init(delimiter: UInt8, attributes: [IPPAttribute]) {
        self.delimiter = delimiter
        self.attributes = attributes
    }

    /// 按名字取值（大小写敏感，IPP 属性名全小写）。
    public func value(_ name: String) -> IPPAttribute? {
        attributes.first { $0.name == name }
    }
}

/// 一个解码后的 IPP 响应。
public struct IPPResponse: Sendable {

    public let versionMajor: UInt8
    public let versionMinor: UInt8
    public let status: IPPStatus
    public let requestID: Int32
    public let groups: [IPPGroup]
    /// `end-of-attributes` 之后的字节（正常响应为空）。
    public let trailingData: Data
    /// 响应里所有 collection 属性，按属性名索引。
    ///
    /// 值是「成员列表」，每个成员是一组 name → value。`printer-supply`（墨量）
    /// 就靠它解析；普通属性仍然走 `groups`，两条路互不影响。
    public let collections: [String: [[String: IPPValue]]]

    // MARK: - 取属性

    public func group(_ delimiter: UInt8) -> IPPGroup? {
        groups.first { $0.delimiter == delimiter }
    }

    public var printerGroup: IPPGroup? { group(IPPTag.printerAttributes) }
    public var jobGroup: IPPGroup? { group(IPPTag.jobAttributes) }
    public var operationGroup: IPPGroup? { group(IPPTag.operationAttributes) }

    /// Get-Jobs 会返回多个 job-attributes 组，一个组一个任务。
    public var jobGroups: [IPPGroup] {
        groups.filter { $0.delimiter == IPPTag.jobAttributes }
    }

    /// 在全部组里按名字找属性。
    public func attribute(_ name: String) -> IPPAttribute? {
        for g in groups {
            if let a = g.value(name) { return a }
        }
        return nil
    }

    public func string(_ name: String) -> String? {
        attribute(name)?.values.first?.stringValue
    }

    public func strings(_ name: String) -> [String] {
        attribute(name)?.values.compactMap(\.stringValue) ?? []
    }

    public func int(_ name: String) -> Int? {
        attribute(name)?.values.first?.intValue
    }

    /// 服务端给的错误说明，取不到就用状态码名字。
    public var statusMessage: String {
        string("status-message") ?? status.displayName
    }

    // MARK: - 解码

    public enum DecodeError: Error, CustomStringConvertible {
        case truncated(offset: Int, needed: Int, available: Int)
        case badHeader

        public var description: String {
            switch self {
            case .truncated(let o, let n, let a):
                return "IPP 响应在偏移 \(o) 处被截断：需要 \(n) 字节，只剩 \(a) 字节"
            case .badHeader:
                return "IPP 响应头部不足 8 字节"
            }
        }
    }

    /// 解码一段 IPP 响应字节。
    ///
    /// 刻意写得偏执：每一处读取都先查剩余长度，任何越界都抛 `truncated`
    /// 而不是崩掉。打印机固件经常返回半截报文，崩溃在 App 里表现为闪退。
    public static func decode(_ data: Data) throws -> IPPResponse {
        let bytes = [UInt8](data)
        guard bytes.count >= 8 else { throw DecodeError.badHeader }

        var i = 0
        let vMajor = bytes[i]; i += 1
        let vMinor = bytes[i]; i += 1
        let statusCode = (UInt16(bytes[i]) << 8) | UInt16(bytes[i + 1]); i += 2
        let reqID = Int32(bitPattern:
            (UInt32(bytes[i]) << 24) | (UInt32(bytes[i + 1]) << 16) |
            (UInt32(bytes[i + 2]) << 8) | UInt32(bytes[i + 3]))
        i += 4

        var groups: [IPPGroup] = []
        var collections: [String: [[String: IPPValue]]] = [:]
        var currentDelimiter: UInt8? = nil
        var currentAttributes: [IPPAttribute] = []
        // 每个属性在累积多值时用；遇到新的具名属性就落盘。
        var pendingName: String? = nil
        var pendingValues: [IPPValue] = []

        func flushPending() {
            guard let name = pendingName, !pendingValues.isEmpty else {
                pendingName = nil
                pendingValues = []
                return
            }
            currentAttributes.append(IPPAttribute(name: name, values: pendingValues))
            pendingName = nil
            pendingValues = []
        }

        func flushGroup() {
            flushPending()
            if let d = currentDelimiter {
                groups.append(IPPGroup(delimiter: d, attributes: currentAttributes))
            }
            currentAttributes = []
        }

        var trailing = Data()

        while i < bytes.count {
            let tag = bytes[i]

            if tag == IPPTag.endOfAttributes {
                i += 1
                trailing = Data(bytes[i...])
                i = bytes.count
                break
            }

            if IPPTag.isDelimiter(tag) {
                flushGroup()
                currentDelimiter = tag
                i += 1
                continue
            }

            // ── 值标签 ──
            guard i + 3 <= bytes.count else {
                throw DecodeError.truncated(offset: i, needed: 3, available: bytes.count - i)
            }
            let nameLen = Int((UInt16(bytes[i + 1]) << 8) | UInt16(bytes[i + 2]))
            i += 3

            guard i + nameLen <= bytes.count else {
                throw DecodeError.truncated(offset: i, needed: nameLen, available: bytes.count - i)
            }
            let name = nameLen > 0
                ? String(decoding: bytes[i..<(i + nameLen)], as: UTF8.self)
                : ""
            i += nameLen

            guard i + 2 <= bytes.count else {
                throw DecodeError.truncated(offset: i, needed: 2, available: bytes.count - i)
            }
            let valueLen = Int((UInt16(bytes[i]) << 8) | UInt16(bytes[i + 1]))
            i += 2

            guard i + valueLen <= bytes.count else {
                throw DecodeError.truncated(offset: i, needed: valueLen, available: bytes.count - i)
            }
            let raw = Array(bytes[i..<(i + valueLen)])
            i += valueLen

            // 集合：解析成成员列表存进 `collections`，同时整段跳过，
            // 保证后面的普通属性仍然能读出来。
            if tag == IPPTag.begCollection {
                collections[name] = Self.parseCollection(bytes, &i)
                continue
            }
            if tag == IPPTag.endCollection { continue }

            guard let value = Self.decodeValue(tag: tag, raw: raw) else { continue }

            if nameLen > 0 {
                flushPending()
                pendingName = name
                pendingValues = [value]
            } else if pendingName != nil {
                pendingValues.append(value)
            }
        }

        flushGroup()

        return IPPResponse(
            versionMajor: vMajor,
            versionMinor: vMinor,
            status: IPPStatus(code: statusCode),
            requestID: reqID,
            groups: groups,
            trailingData: trailing,
            collections: collections
        )
    }

    /// 解析一段 collection（`begCollection` 之后到 `endCollection`）。
    ///
    /// IPP 的 collection 没有成员分隔符，只有 `memberAttrName`（0x4A）后面跟值。
    /// 成员边界只能靠「同一个属性名重复出现」来判定，这是 CUPS 系固件的实际行为：
    ///
    ///     memberAttrName "printer-supply-description"  → 第一个成员开始
    ///     textWithoutLanguage "Black Cartridge"
    ///     memberAttrName "printer-supply-level"
    ///     integer 80
    ///     memberAttrName "printer-supply-description"  → 名字重复，说明上一个成员结束
    static func parseCollection(_ bytes: [UInt8], _ i: inout Int) -> [[String: IPPValue]] {
        var members: [[String: IPPValue]] = []
        var current: [String: IPPValue] = [:]
        var memberName: String?

        func flush() {
            if !current.isEmpty { members.append(current) }
            current = [:]
            memberName = nil
        }

        while i < bytes.count {
            let tag = bytes[i]

            if tag == IPPTag.endCollection { i += 1; break }
            if tag == IPPTag.endOfAttributes { break }

            guard i + 3 <= bytes.count else { break }
            let nameLen = Int((UInt16(bytes[i + 1]) << 8) | UInt16(bytes[i + 2]))
            i += 3
            guard i + nameLen <= bytes.count else { break }
            i += nameLen

            guard i + 2 <= bytes.count else { break }
            let valueLen = Int((UInt16(bytes[i]) << 8) | UInt16(bytes[i + 1]))
            i += 2
            guard i + valueLen <= bytes.count else { break }
            let raw = Array(bytes[i..<(i + valueLen)])
            i += valueLen

            if tag == IPPTag.begCollection {
                // 嵌套集合（比如 media-col 里套 media-size），递归吃掉后丢弃
                _ = parseCollection(bytes, &i)
                continue
            }

            if tag == IPPTag.memberAttrName {
                let attrName = String(decoding: raw, as: UTF8.self)
                if !attrName.isEmpty, current[attrName] != nil { flush() }
                memberName = attrName
            } else if let key = memberName, let value = decodeValue(tag: tag, raw: raw) {
                current[key] = value
            }
        }

        flush()
        return members
    }

    static func decodeValue(tag: UInt8, raw: [UInt8]) -> IPPValue? {
        switch tag {
        case IPPTag.integer:
            return .integer(readInt32(raw))
        case IPPTag.enumeration:
            return .enumeration(readInt32(raw))
        case IPPTag.boolean:
            return .boolean((raw.first ?? 0) != 0)
        case IPPTag.octetString:
            return .octetString(Data(raw))
        case IPPTag.textWithoutLanguage:
            return .text(String(decoding: raw, as: UTF8.self))
        case IPPTag.nameWithoutLanguage:
            return .name(String(decoding: raw, as: UTF8.self))
        case IPPTag.keyword:
            return .keyword(String(decoding: raw, as: UTF8.self))
        case IPPTag.uri:
            return .uri(String(decoding: raw, as: UTF8.self))
        case IPPTag.uriScheme:
            return .keyword(String(decoding: raw, as: UTF8.self))
        case IPPTag.charset:
            return .charset(String(decoding: raw, as: UTF8.self))
        case IPPTag.naturalLanguage:
            return .naturalLanguage(String(decoding: raw, as: UTF8.self))
        case IPPTag.mimeMediaType:
            return .mimeMediaType(String(decoding: raw, as: UTF8.self))
        case IPPTag.textWithLanguage, IPPTag.nameWithLanguage:
            // 嵌套结构：langLen(2) lang textLen(2) text
            guard raw.count >= 4 else { return nil }
            let langLen = Int((UInt16(raw[0]) << 8) | UInt16(raw[1]))
            guard 2 + langLen + 2 <= raw.count else { return nil }
            let textLen = Int((UInt16(raw[2 + langLen]) << 8) | UInt16(raw[3 + langLen]))
            guard 4 + langLen + textLen <= raw.count else { return nil }
            let text = String(decoding: raw[(4 + langLen)..<(4 + langLen + textLen)], as: UTF8.self)
            return tag == IPPTag.textWithLanguage ? .text(text) : .name(text)
        case IPPTag.noValue:
            return .noValue
        default:
            return nil
        }
    }

    static func readInt32(_ raw: [UInt8]) -> Int32 {
        guard raw.count >= 4 else {
            // 有些打印机把单字节枚举塞进 integer，容错一下
            return raw.first.map { Int32($0) } ?? 0
        }
        let u = (UInt32(raw[0]) << 24) | (UInt32(raw[1]) << 16) |
                (UInt32(raw[2]) << 8) | UInt32(raw[3])
        return Int32(bitPattern: u)
    }
}

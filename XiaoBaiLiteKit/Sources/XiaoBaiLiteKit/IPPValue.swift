import Foundation

/// 一个 IPP 属性值。
///
/// 只覆盖打印机交互里真正会出现的类型；集合（collection）在解码侧直接跳过，
/// 因为「简易版」不需要读 `media-col-database` 这种嵌套结构。
public enum IPPValue: Equatable, Sendable {

    case integer(Int32)
    case boolean(Bool)
    case enumeration(Int32)
    case octetString(Data)
    case text(String)             // 0x41 textWithoutLanguage
    case name(String)             // 0x42 nameWithoutLanguage
    case keyword(String)          // 0x44
    case uri(String)              // 0x45
    case charset(String)          // 0x47
    case naturalLanguage(String)  // 0x48
    case mimeMediaType(String)    // 0x49
    case noValue                  // 0x13

    /// 编码时用的值标签。
    public var tag: UInt8 {
        switch self {
        case .integer:          return IPPTag.integer
        case .boolean:          return IPPTag.boolean
        case .enumeration:      return IPPTag.enumeration
        case .octetString:      return IPPTag.octetString
        case .text:             return IPPTag.textWithoutLanguage
        case .name:             return IPPTag.nameWithoutLanguage
        case .keyword:          return IPPTag.keyword
        case .uri:              return IPPTag.uri
        case .charset:          return IPPTag.charset
        case .naturalLanguage:  return IPPTag.naturalLanguage
        case .mimeMediaType:    return IPPTag.mimeMediaType
        case .noValue:          return IPPTag.noValue
        }
    }

    /// 值部分的字节。整数类一律大端 4 字节，布尔 1 字节。
    public var encodedBytes: [UInt8] {
        switch self {
        case .integer(let v), .enumeration(let v):
            let u = UInt32(bitPattern: v)
            return [UInt8((u >> 24) & 0xFF), UInt8((u >> 16) & 0xFF),
                    UInt8((u >> 8) & 0xFF), UInt8(u & 0xFF)]
        case .boolean(let b):
            return [b ? 0x01 : 0x00]
        case .octetString(let d):
            return Array(d)
        case .text(let s), .name(let s), .keyword(let s), .uri(let s),
             .charset(let s), .naturalLanguage(let s), .mimeMediaType(let s):
            return Array(s.utf8)
        case .noValue:
            return []
        }
    }

    /// 取字符串值，非字符串返回 nil。
    public var stringValue: String? {
        switch self {
        case .text(let s), .name(let s), .keyword(let s), .uri(let s),
             .charset(let s), .naturalLanguage(let s), .mimeMediaType(let s):
            return s
        case .integer(let v), .enumeration(let v):
            return String(v)
        case .boolean(let b):
            return b ? "true" : "false"
        default:
            return nil
        }
    }

    public var intValue: Int? {
        switch self {
        case .integer(let v), .enumeration(let v): return Int(v)
        default: return nil
        }
    }

    public var boolValue: Bool? {
        switch self {
        case .boolean(let b): return b
        case .integer(let v), .enumeration(let v): return v != 0
        default: return nil
        }
    }
}

/// 一个具名属性，可以带多个值（`media-supported` 就是多值）。
public struct IPPAttribute: Equatable, Sendable {

    public let name: String
    public let values: [IPPValue]

    public init(name: String, values: [IPPValue]) {
        self.name = name
        self.values = values
    }

    // MARK: - 便捷构造

    public static func charset(_ name: String, _ value: String) -> IPPAttribute {
        IPPAttribute(name: name, values: [.charset(value)])
    }

    public static func language(_ name: String, _ value: String) -> IPPAttribute {
        IPPAttribute(name: name, values: [.naturalLanguage(value)])
    }

    public static func uri(_ name: String, _ value: String) -> IPPAttribute {
        IPPAttribute(name: name, values: [.uri(value)])
    }

    public static func nameValue(_ name: String, _ value: String) -> IPPAttribute {
        IPPAttribute(name: name, values: [.name(value)])
    }

    public static func text(_ name: String, _ value: String) -> IPPAttribute {
        IPPAttribute(name: name, values: [.text(value)])
    }

    public static func mime(_ name: String, _ value: String) -> IPPAttribute {
        IPPAttribute(name: name, values: [.mimeMediaType(value)])
    }

    public static func integer(_ name: String, _ value: Int32) -> IPPAttribute {
        IPPAttribute(name: name, values: [.integer(value)])
    }

    public static func bool(_ name: String, _ value: Bool) -> IPPAttribute {
        IPPAttribute(name: name, values: [.boolean(value)])
    }

    public static func keywords(_ name: String, _ values: [String]) -> IPPAttribute {
        IPPAttribute(name: name, values: values.map { .keyword($0) })
    }
}

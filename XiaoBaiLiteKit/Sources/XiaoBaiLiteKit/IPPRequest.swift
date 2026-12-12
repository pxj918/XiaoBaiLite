import Foundation

/// 一个 IPP 请求。
///
/// 报文布局（RFC 8010 §3.1）：
///
///     version-number   2 字节   0x01 0x01 = IPP/1.1
///     operation-id     2 字节   大端
///     request-id       4 字节   大端，客户端自增
///     attribute-groups 变长
///     end-of-attributes-tag  1 字节 0x03
///     data             变长（仅 Print-Job / Send-Document 有）
public struct IPPRequest: Sendable {

    /// 组：分隔标签 + 该组内的属性。
    public struct Group: Sendable {
        public let delimiter: UInt8
        public let attributes: [IPPAttribute]

        public init(delimiter: UInt8, attributes: [IPPAttribute]) {
            self.delimiter = delimiter
            self.attributes = attributes
        }

        public static func operation(_ attributes: [IPPAttribute]) -> Group {
            Group(delimiter: IPPTag.operationAttributes, attributes: attributes)
        }

        public static func job(_ attributes: [IPPAttribute]) -> Group {
            Group(delimiter: IPPTag.jobAttributes, attributes: attributes)
        }
    }

    public var versionMajor: UInt8
    public var versionMinor: UInt8
    public var operation: IPPOperation
    public var requestID: Int32
    public var groups: [Group]
    public var data: Data?

    public init(
        operation: IPPOperation,
        requestID: Int32,
        groups: [Group],
        data: Data? = nil,
        versionMajor: UInt8 = 0x01,
        versionMinor: UInt8 = 0x01
    ) {
        self.operation = operation
        self.requestID = requestID
        self.groups = groups
        self.data = data
        self.versionMajor = versionMajor
        self.versionMinor = versionMinor
    }

    // MARK: - 编码

    public func encode() -> Data {
        var out = Data()
        out.append(versionMajor)
        out.append(versionMinor)

        let op = operation.rawValue
        out.append(UInt8((op >> 8) & 0xFF))
        out.append(UInt8(op & 0xFF))

        Self.appendUInt32(&out, UInt32(bitPattern: requestID))

        for group in groups {
            out.append(group.delimiter)
            for attribute in group.attributes {
                Self.appendAttribute(&out, attribute)
            }
        }

        out.append(IPPTag.endOfAttributes)

        if let data {
            out.append(data)
        }
        return out
    }

    /// 单个属性的字节布局：
    ///
    ///     value-tag      1
    ///     name-length    2
    ///     name           n
    ///     value-length   2
    ///     value          m
    ///
    /// 多值时，第一个值带名字，后续值 name-length 写 0。
    static func appendAttribute(_ out: inout Data, _ attribute: IPPAttribute) {
        guard let first = attribute.values.first else { return }

        let nameBytes = Array(attribute.name.utf8)
        let firstBytes = first.encodedBytes

        out.append(first.tag)
        appendUInt16(&out, UInt16(nameBytes.count))
        out.append(contentsOf: nameBytes)
        appendUInt16(&out, UInt16(firstBytes.count))
        out.append(contentsOf: firstBytes)

        for value in attribute.values.dropFirst() {
            let bytes = value.encodedBytes
            out.append(value.tag)
            appendUInt16(&out, 0)          // 后续值不带名字
            appendUInt16(&out, UInt16(bytes.count))
            out.append(contentsOf: bytes)
        }
    }

    static func appendUInt16(_ out: inout Data, _ v: UInt16) {
        out.append(UInt8((v >> 8) & 0xFF))
        out.append(UInt8(v & 0xFF))
    }

    static func appendUInt32(_ out: inout Data, _ v: UInt32) {
        out.append(UInt8((v >> 24) & 0xFF))
        out.append(UInt8((v >> 16) & 0xFF))
        out.append(UInt8((v >> 8) & 0xFF))
        out.append(UInt8(v & 0xFF))
    }
}

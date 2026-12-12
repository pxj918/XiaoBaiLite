import XCTest
@testable import XiaoBaiLiteKit

final class IPPCodecTests: XCTestCase {

    // MARK: - 编码

    func testRequestHeaderIsIPP11() {
        let request = IPPRequest(
            operation: .getPrinterAttributes,
            requestID: 7,
            groups: [.operation([.charset("attributes-charset", "utf-8")])]
        )
        let bytes = [UInt8](request.encode())

        XCTAssertEqual(Array(bytes[0..<2]), [0x01, 0x01], "版本号必须是 IPP/1.1")
        XCTAssertEqual(Array(bytes[2..<4]), [0x00, 0x0B], "Get-Printer-Attributes 操作码")
        XCTAssertEqual(Array(bytes[4..<8]), [0x00, 0x00, 0x00, 0x07], "request-id 大端")
        XCTAssertEqual(bytes[8], IPPTag.operationAttributes, "第一个组是操作属性")
    }

    func testCharsetAttributeLayout() {
        let request = IPPRequest(
            operation: .getPrinterAttributes,
            requestID: 1,
            groups: [.operation([.charset("attributes-charset", "utf-8")])]
        )
        let bytes = [UInt8](request.encode())

        // 组标签之后：value-tag(1) name-len(2) name(n) value-len(2) value(m)
        var i = 9
        XCTAssertEqual(bytes[i], IPPTag.charset, "charset 的值标签是 0x47")
        i += 1

        let nameLen = Int((UInt16(bytes[i]) << 8) | UInt16(bytes[i + 1]))
        XCTAssertEqual(nameLen, "attributes-charset".utf8.count)
        i += 2

        let name = String(decoding: bytes[i..<(i + nameLen)], as: UTF8.self)
        XCTAssertEqual(name, "attributes-charset")
        i += nameLen

        let valueLen = Int((UInt16(bytes[i]) << 8) | UInt16(bytes[i + 1]))
        XCTAssertEqual(valueLen, 5, "utf-8 是 5 字节")
        i += 2

        XCTAssertEqual(String(decoding: bytes[i..<(i + valueLen)], as: UTF8.self), "utf-8")
    }

    func testMultiValueUsesZeroNameLength() {
        let request = IPPRequest(
            operation: .getPrinterAttributes,
            requestID: 1,
            groups: [.operation([
                .keywords("requested-attributes", ["printer-state", "media-supported"])
            ])]
        )
        let bytes = [UInt8](request.encode())

        // 从组标签之后按 IPP 结构逐个走，不靠字符串位置算偏移。
        var i = 9
        XCTAssertEqual(bytes[i - 1], IPPTag.operationAttributes)
        XCTAssertEqual(bytes[i], IPPTag.keyword, "requested-attributes 是 keyword")

        i += 1
        let nameLen = Int((UInt16(bytes[i]) << 8) | UInt16(bytes[i + 1]))
        i += 2
        XCTAssertEqual(String(decoding: bytes[i..<(i + nameLen)], as: UTF8.self), "requested-attributes")
        i += nameLen

        // 第一个值
        let firstLen = Int((UInt16(bytes[i]) << 8) | UInt16(bytes[i + 1]))
        i += 2
        XCTAssertEqual(String(decoding: bytes[i..<(i + firstLen)], as: UTF8.self), "printer-state")
        i += firstLen

        // 第二个值：tag + 0x0000 + valueLen + value
        XCTAssertEqual(bytes[i], IPPTag.keyword)
        i += 1
        XCTAssertEqual(bytes[i], 0x00, "多值的第二个值 name-length 高位必须为 0")
        XCTAssertEqual(bytes[i + 1], 0x00, "多值的第二个值 name-length 低位必须为 0")
        i += 2

        let secondLen = Int((UInt16(bytes[i]) << 8) | UInt16(bytes[i + 1]))
        i += 2
        XCTAssertEqual(String(decoding: bytes[i..<(i + secondLen)], as: UTF8.self), "media-supported")
        i += secondLen

        XCTAssertEqual(bytes[i], IPPTag.endOfAttributes, "属性组到此结束")
    }

    func testPrintJobAppendsDocumentBytes() {
        let document = Data("hello-ipp".utf8)
        let request = IPPRequest(
            operation: .printJob,
            requestID: 2,
            groups: [
                .operation([.mime("document-format", "application/pdf")]),
                .job([.keywords("media", [PaperSize.a4.rawValue])])
            ],
            data: document
        )
        let bytes = [UInt8](request.encode())

        // 尾部必须是文档原文
        XCTAssertEqual(Array(bytes.suffix(document.count)), [UInt8](document))
        // 文档之前紧邻 end-of-attributes
        XCTAssertEqual(bytes[bytes.count - document.count - 1], IPPTag.endOfAttributes)
    }

    func testJobGroupDelimiterPresent() {
        let request = IPPRequest(
            operation: .printJob,
            requestID: 3,
            groups: [
                .operation([.charset("attributes-charset", "utf-8")]),
                .job([.integer("copies", 2)])
            ],
            data: Data([0x00])
        )
        let bytes = [UInt8](request.encode())
        XCTAssertTrue(bytes.contains(IPPTag.jobAttributes), "Print-Job 必须带 job-attributes 组")
    }

    // MARK: - 解码

    /// 手工拼一段 Get-Printer-Attributes 的成功响应。
    private func makePrinterResponse() -> Data {
        var b: [UInt8] = []
        b += [0x01, 0x01]             // IPP/1.1
        b += [0x00, 0x00]             // status: successful-ok
        b += [0x00, 0x00, 0x00, 0x01] // request-id
        b.append(IPPTag.printerAttributes)

        appendString(&b, tag: IPPTag.nameWithoutLanguage,
                     name: "printer-make-and-model", value: "EPSON L4160 Series")
        appendInt(&b, tag: IPPTag.enumeration, name: "printer-state", value: 3)
        appendBool(&b, name: "printer-is-accepting-jobs", value: true)

        // 多值属性
        let mediaName = Array("media-supported".utf8)
        b.append(IPPTag.keyword)
        appendUInt16(&b, UInt16(mediaName.count))
        b += mediaName
        let first = Array("iso_a4_210x297mm".utf8)
        appendUInt16(&b, UInt16(first.count))
        b += first
        for extra in ["na_index-4x6_4x6in", "iso_a5_148x210mm"] {
            let v = Array(extra.utf8)
            b.append(IPPTag.keyword)
            appendUInt16(&b, 0)
            appendUInt16(&b, UInt16(v.count))
            b += v
        }

        b.append(IPPTag.endOfAttributes)
        return Data(b)
    }

    func testDecodePrinterAttributes() throws {
        let response = try IPPResponse.decode(makePrinterResponse())

        XCTAssertEqual(response.status.code, 0x0000)
        XCTAssertTrue(response.status.isSuccess)
        XCTAssertEqual(response.requestID, 1)
        XCTAssertEqual(response.string("printer-make-and-model"), "EPSON L4160 Series")
        XCTAssertEqual(response.int("printer-state"), 3)
        XCTAssertEqual(response.attribute("printer-is-accepting-jobs")?.values.first?.boolValue, true)

        let media = response.strings("media-supported")
        XCTAssertEqual(media.count, 3)
        XCTAssertEqual(media.first, "iso_a4_210x297mm")
        XCTAssertTrue(media.contains("na_index-4x6_4x6in"))
    }

    func testCapabilitiesFromResponse() throws {
        let response = try IPPResponse.decode(makePrinterResponse())
        let caps = PrinterCapabilities(response: response)

        XCTAssertEqual(caps.makeAndModel, "EPSON L4160 Series")
        XCTAssertEqual(caps.state, 3)
        XCTAssertEqual(caps.stateText, "空闲")
        XCTAssertTrue(caps.acceptJobs)
        XCTAssertEqual(caps.mediaSupported.count, 3)
    }

    func testDecodeJobResponse() throws {
        var b: [UInt8] = []
        b += [0x01, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x02]
        b.append(IPPTag.jobAttributes)
        appendInt(&b, tag: IPPTag.integer, name: "job-id", value: 42)
        appendString(&b, tag: IPPTag.uri, name: "job-uri",
                     value: "ipp://192.168.110.51:631/ipp/print/42")
        appendInt(&b, tag: IPPTag.enumeration, name: "job-state", value: 3)
        b.append(IPPTag.endOfAttributes)

        let response = try IPPResponse.decode(Data(b))
        let result = PrintJobResult(response: response)

        XCTAssertEqual(result.jobID, 42)
        XCTAssertEqual(result.jobURI, "ipp://192.168.110.51:631/ipp/print/42")
        XCTAssertEqual(result.jobState, 3)
        XCTAssertTrue(result.jobStateText.contains("排队中"))
    }

    func testDecodeErrorStatus() throws {
        var b: [UInt8] = []
        b += [0x01, 0x01]
        b += [0x04, 0x0A]             // client-error-document-format-not-supported
        b += [0x00, 0x00, 0x00, 0x03]
        b.append(IPPTag.operationAttributes)
        appendString(&b, tag: IPPTag.textWithoutLanguage,
                     name: "status-message", value: "document format not supported")
        b.append(IPPTag.endOfAttributes)

        let response = try IPPResponse.decode(Data(b))
        XCTAssertFalse(response.status.isSuccess)
        XCTAssertEqual(response.status.code, 0x040A)
        XCTAssertEqual(response.status.displayName, "client-error-document-format-not-supported")
        XCTAssertEqual(response.statusMessage, "document format not supported")

        let error = PrintError.fromIPP(response)
        XCTAssertEqual(error.kind, .ipp)
        XCTAssertTrue(error.description.contains("0x040A"))
    }

    func testDecodeTextWithLanguage() throws {
        var b: [UInt8] = []
        b += [0x01, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x04]
        b.append(IPPTag.operationAttributes)

        // textWithLanguage: langLen(2) lang textLen(2) text
        let lang = Array("zh".utf8)
        let text = Array("打印机忙".utf8)
        var value: [UInt8] = []
        appendUInt16(&value, UInt16(lang.count))
        value += lang
        appendUInt16(&value, UInt16(text.count))
        value += text

        let name = Array("status-message".utf8)
        b.append(IPPTag.textWithLanguage)
        appendUInt16(&b, UInt16(name.count))
        b += name
        appendUInt16(&b, UInt16(value.count))
        b += value
        b.append(IPPTag.endOfAttributes)

        let response = try IPPResponse.decode(Data(b))
        XCTAssertEqual(response.statusMessage, "打印机忙")
    }

    func testTruncatedResponseThrows() {
        let full = [UInt8](makePrinterResponse())
        let cut = Data(full.prefix(full.count / 2))

        XCTAssertThrowsError(try IPPResponse.decode(cut)) { error in
            guard case IPPResponse.DecodeError.truncated = error else {
                return XCTFail("期望 truncated，实际是 \(error)")
            }
        }
    }

    func testShortHeaderThrows() {
        XCTAssertThrowsError(try IPPResponse.decode(Data([0x01, 0x01]))) { error in
            guard case IPPResponse.DecodeError.badHeader = error else {
                return XCTFail("期望 badHeader，实际是 \(error)")
            }
        }
    }

    func testCollectionIsSkipped() throws {
        var b: [UInt8] = []
        b += [0x01, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x05]
        b.append(IPPTag.printerAttributes)

        // 先来一个普通属性
        appendInt(&b, tag: IPPTag.enumeration, name: "printer-state", value: 4)

        // 再来一个集合，成员必须被整段跳过
        let collName = Array("media-col-database".utf8)
        b.append(IPPTag.begCollection)
        appendUInt16(&b, UInt16(collName.count))
        b += collName
        appendUInt16(&b, 0)          // begCollection 的 value-length 是 0

        let memberName = Array("media-size".utf8)
        b.append(IPPTag.memberAttrName)
        appendUInt16(&b, UInt16(memberName.count))
        b += memberName
        appendUInt16(&b, 0)

        b.append(IPPTag.endCollection)

        // 集合之后再跟一个普通属性，必须还能读出来
        appendString(&b, tag: IPPTag.nameWithoutLanguage,
                     name: "printer-make-and-model", value: "L4160")
        b.append(IPPTag.endOfAttributes)

        let response = try IPPResponse.decode(Data(b))
        XCTAssertEqual(response.int("printer-state"), 4)
        XCTAssertEqual(response.string("printer-make-and-model"), "L4160")
    }

    // MARK: - 模型

    func testPrinterURIs() {
        let lan = Printer(id: "a", name: "L4160", host: "192.168.110.51",
                          port: 631, resourcePath: "ipp/print")
        XCTAssertEqual(lan.ippURI, "ipp://192.168.110.51:631/ipp/print")
        XCTAssertEqual(lan.httpURL?.absoluteString, "http://192.168.110.51:631/ipp/print")
        XCTAssertEqual(lan.displayTarget, "192.168.110.51:631")

        let tls = Printer(id: "b", name: "X", host: "10.0.0.2",
                          port: 631, resourcePath: "/ipp/print", useTLS: true)
        XCTAssertEqual(tls.ippURI, "ipps://10.0.0.2:631/ipp/print")
        XCTAssertEqual(tls.httpURL?.absoluteString, "https://10.0.0.2:631/ipp/print")

        let noSlash = Printer(id: "c", name: "Y", host: "printer.local")
        XCTAssertEqual(noSlash.ippURI, "ipp://printer.local:631/ipp/print")
    }

    func testDefaultSettingsOnlySendMedia() {
        let attrs = PrintSettings().jobAttributes()
        XCTAssertEqual(attrs.count, 1, "默认参数只发 media，避免冲突")
        XCTAssertEqual(attrs.first?.name, "media")
        XCTAssertEqual(attrs.first?.values.first, .keyword(PaperSize.a4.rawValue))
    }

    func testFullSettingsSendAllOverrides() {
        let settings = PrintSettings(
            paper: .photo4x6,
            duplex: .longEdge,
            color: .monochrome,
            quality: .high,
            copies: 3,
            pageRange: "1-2"
        )
        let names = Set(settings.jobAttributes().map(\.name))

        XCTAssertTrue(names.contains("media"))
        XCTAssertTrue(names.contains("sides"))
        XCTAssertTrue(names.contains("print-color-mode"))
        XCTAssertTrue(names.contains("print-quality"))
        XCTAssertTrue(names.contains("copies"))
        XCTAssertTrue(names.contains("page-ranges"))
    }

    func testPaperSizeSupportedFilter() {
        let known = PaperSize.supported(from: [
            "iso_a4_210x297mm", "na_index-4x6_4x6in", "some-unknown-size"
        ])
        XCTAssertEqual(Set(known), Set([.a4, .photo4x6]))

        let fallback = PaperSize.supported(from: ["nothing-we-know"])
        XCTAssertEqual(fallback, [.a4], "一个都不认识时退回 A4")
    }

    func testDuplexRawValuesMatchIPP() {
        XCTAssertEqual(DuplexMode.oneSided.rawValue, "one-sided")
        XCTAssertEqual(DuplexMode.longEdge.rawValue, "two-sided-long-edge")
        XCTAssertEqual(DuplexMode.shortEdge.rawValue, "two-sided-short-edge")
    }

    // MARK: - 辅助

    private func appendUInt16(_ out: inout [UInt8], _ v: UInt16) {
        out.append(UInt8((v >> 8) & 0xFF))
        out.append(UInt8(v & 0xFF))
    }

    private func appendString(_ out: inout [UInt8], tag: UInt8, name: String, value: String) {
        let n = Array(name.utf8)
        let v = Array(value.utf8)
        out.append(tag)
        appendUInt16(&out, UInt16(n.count))
        out += n
        appendUInt16(&out, UInt16(v.count))
        out += v
    }

    private func appendInt(_ out: inout [UInt8], tag: UInt8, name: String, value: Int32) {
        let n = Array(name.utf8)
        out.append(tag)
        appendUInt16(&out, UInt16(n.count))
        out += n
        appendUInt16(&out, 4)
        let u = UInt32(bitPattern: value)
        out += [UInt8((u >> 24) & 0xFF), UInt8((u >> 16) & 0xFF),
                UInt8((u >> 8) & 0xFF), UInt8(u & 0xFF)]
    }

    private func appendBool(_ out: inout [UInt8], name: String, value: Bool) {
        let n = Array(name.utf8)
        out.append(IPPTag.boolean)
        appendUInt16(&out, UInt16(n.count))
        out += n
        appendUInt16(&out, 1)
        out.append(value ? 0x01 : 0x00)
    }
}

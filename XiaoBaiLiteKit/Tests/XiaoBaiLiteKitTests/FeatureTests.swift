import XCTest
@testable import XiaoBaiLiteKit

/// 第二轮功能的测试：耗材解析、历史仓库、队列、eSCL 扫描。
final class FeatureTests: XCTestCase {

    // MARK: - 耗材

    /// 拼一段带 `printer-supply` 集合的 Get-Printer-Attributes 响应。
    private func makeSupplyResponse() -> Data {
        var b: [UInt8] = []
        b += [0x01, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x01]
        b.append(IPPTag.printerAttributes)

        let collectionName = Array("printer-supply".utf8)
        b.append(IPPTag.begCollection)
        appendUInt16(&b, UInt16(collectionName.count))
        b += collectionName
        appendUInt16(&b, 0)

        // 第一个成员
        appendMemberName(&b, "printer-supply-description")
        appendValue(&b, tag: IPPTag.textWithoutLanguage, value: "Black Cartridge")
        appendMemberName(&b, "printer-supply-level")
        appendValue(&b, tag: IPPTag.integer, value: 80)

        // 第二个成员：属性名重复出现，解析器靠这个判定成员边界
        appendMemberName(&b, "printer-supply-description")
        appendValue(&b, tag: IPPTag.textWithoutLanguage, value: "Cyan")
        appendMemberName(&b, "printer-supply-level")
        appendValue(&b, tag: IPPTag.integer, value: 30)

        b.append(IPPTag.endCollection)

        // 集合之后再来个普通属性，确认没被集合吃掉
        let name = Array("printer-state".utf8)
        b.append(IPPTag.enumeration)
        appendUInt16(&b, UInt16(name.count))
        b += name
        appendUInt16(&b, 4)
        b += [0x00, 0x00, 0x00, 0x03]

        b.append(IPPTag.endOfAttributes)
        return Data(b)
    }

    func testSupplyCollectionParsing() throws {
        let response = try IPPResponse.decode(makeSupplyResponse())

        // 集合外的普通属性还得能读
        XCTAssertEqual(response.int("printer-state"), 3, "集合后面的属性不能被吞掉")

        let supplies = PrinterSupply.list(from: response)
        XCTAssertEqual(supplies.count, 2)
        XCTAssertEqual(supplies.first?.name, "Black Cartridge")
        XCTAssertEqual(supplies.first?.level, 80)
        XCTAssertEqual(supplies[1].name, "Cyan")
        XCTAssertEqual(supplies[1].level, 30)
        XCTAssertFalse(supplies[0].isLow)
    }

    func testCapabilitiesCarrySupplies() throws {
        let response = try IPPResponse.decode(makeSupplyResponse())
        let caps = PrinterCapabilities(response: response)
        XCTAssertEqual(caps.supplies.count, 2)
        XCTAssertEqual(caps.supplies.first?.levelText, "80%")
    }

    // MARK: - 历史

    private func makeRecord(_ name: String) -> PrintJobRecord {
        PrintJobRecord(
            printerName: "L4160",
            printerHost: "192.168.110.51",
            fileName: name,
            byteCount: 1024,
            mimeType: "application/pdf",
            channel: .ipp
        )
    }

    func testHistoryTrimsToCapacity() {
        var store = JobHistoryStore(capacity: 2)
        store.insert(makeRecord("a.pdf"))
        store.insert(makeRecord("b.pdf"))
        store.insert(makeRecord("c.pdf"))

        XCTAssertEqual(store.records.count, 2, "超过容量要从最老的开始丢")
        XCTAssertEqual(store.records.first?.fileName, "c.pdf", "新记录在最前面")
        XCTAssertEqual(store.records.last?.fileName, "b.pdf")
    }

    func testHistoryUpdateAndUnfinishedCount() {
        var store = JobHistoryStore(capacity: 10)
        let id = store.insert(makeRecord("a.pdf"))
        XCTAssertEqual(store.unfinishedCount, 1, "queued 算未完成")

        store.update(id: id) { record in
            record.outcome = .completed
            record.jobID = 42
        }

        XCTAssertEqual(store.unfinishedCount, 0)
        XCTAssertEqual(store.records.first?.jobID, 42)
        XCTAssertEqual(store.records.first?.summary.contains("#42"), true)
    }

    func testHistoryRoundTrip() throws {
        var store = JobHistoryStore(capacity: 5)
        store.insert(makeRecord("x.pdf"))
        let data = try store.encoded()
        let restored = try JobHistoryStore.decoded(from: data)

        XCTAssertEqual(restored.records.count, 1)
        XCTAssertEqual(restored.records.first?.fileName, "x.pdf")
        XCTAssertEqual(restored.capacity, 5)
    }

    // MARK: - 队列

    func testQueueRunsSeriallyAndContinuesAfterFailure() async {
        let queue = PrintQueue()
        let settings = PrintSettings()
        for name in ["a", "b", "c"] {
            await queue.enqueue(PrintQueue.Item(
                name: name,
                data: Data([0x00]),
                mimeType: "application/pdf",
                settings: settings
            ))
        }

        let results = await queue.drain { item in
            item.name == "b" ? .failed("boom") : .ok("ok")
        }

        XCTAssertEqual(results.map { $0.name }, ["a", "b", "c"], "必须按入队顺序处理")
        XCTAssertEqual(results.map { $0.result.isOK }, [true, false, true], "中间失败不能中断队列")
        let left = await queue.pendingCount()
        XCTAssertEqual(left, 0)
    }

    func testQueueCancelAllDropsPending() async {
        let queue = PrintQueue()
        await queue.enqueue(PrintQueue.Item(
            name: "a", data: Data([0x00]), mimeType: "application/pdf", settings: PrintSettings()
        ))
        await queue.cancelAll()

        let results = await queue.drain { _ in .ok("should-not-run") }
        XCTAssertTrue(results.isEmpty)

        let left = await queue.pendingCount()
        XCTAssertEqual(left, 0)
    }

    // MARK: - eSCL

    func testScanRequestXMLCarriesRequiredFields() {
        let settings = ScanSettings(
            colorMode: .gray,
            resolution: 300,
            source: .feeder,
            format: .pdf
        )
        let xml = settings.requestXML()

        XCTAssertTrue(xml.contains("<scan:ColorMode>Grayscale8</scan:ColorMode>"))
        XCTAssertTrue(xml.contains("<scan:XResolution>300</scan:XResolution>"))
        XCTAssertTrue(xml.contains("<pwg:InputSource>Feeder</pwg:InputSource>"))
        XCTAssertTrue(xml.contains("<pwg:DocumentFormat>application/pdf</pwg:DocumentFormat>"))
        XCTAssertTrue(xml.contains("<pwg:Version>2.6</pwg:Version>"))
        XCTAssertFalse(xml.contains("ScanRegions"), "没指定像素范围时不该带 ScanRegions")
    }

    func testScanRequestXMLIncludesRegionWhenSized() {
        let settings = ScanSettings(widthPixels: 2550, heightPixels: 3508)
        let xml = settings.requestXML()
        XCTAssertTrue(xml.contains("<pwg:Width>2550</pwg:Width>"))
        XCTAssertTrue(xml.contains("<pwg:Height>3508</pwg:Height>"))
    }

    private let capabilitiesXML = """
    <?xml version="1.0" encoding="UTF-8"?>
    <scan:ScannerCapabilities xmlns:scan="http://schemas.hp.com/imaging/escl/2011/05/03"
                              xmlns:pwg="http://www.pwg.org/schemas/2010/12/sm">
      <pwg:MakeAndModel>EPSON L4160 Series</pwg:MakeAndModel>
      <scan:Platen>
        <scan:PlatenInputCaps>
          <scan:MinWidth>16</scan:MinWidth>
          <scan:MaxWidth>2550</scan:MaxWidth>
          <scan:MaxHeight>3508</scan:MaxHeight>
          <scan:SettingProfiles>
            <scan:SettingProfile>
              <scan:ColorModes>
                <scan:ColorMode>RGB24</scan:ColorMode>
                <scan:ColorMode>Grayscale8</scan:ColorMode>
              </scan:ColorModes>
              <scan:SupportedResolutions>
                <scan:DiscreteResolutions>
                  <scan:DiscreteResolution>
                    <scan:XResolution>300</scan:XResolution>
                    <scan:YResolution>300</scan:YResolution>
                  </scan:DiscreteResolution>
                  <scan:DiscreteResolution>
                    <scan:XResolution>600</scan:XResolution>
                    <scan:YResolution>600</scan:YResolution>
                  </scan:DiscreteResolution>
                </scan:DiscreteResolutions>
              </scan:SupportedResolutions>
            </scan:SettingProfile>
          </scan:SettingProfiles>
        </scan:PlatenInputCaps>
      </scan:Platen>
    </scan:ScannerCapabilities>
    """

    func testScanCapabilitiesParsing() {
        let caps = ScannerCapabilities(xml: capabilitiesXML)

        XCTAssertEqual(caps.makeAndModel, "EPSON L4160 Series")
        XCTAssertEqual(caps.maxWidth, 2550)
        XCTAssertEqual(caps.maxHeight, 3508)
        XCTAssertEqual(caps.resolutions, [300, 600])
        XCTAssertEqual(caps.sources, ["Platen"], "只有平板，没有送稿器")
        XCTAssertFalse(caps.supportsFeeder)
        XCTAssertTrue(caps.colorModes.contains("RGB24"))
        XCTAssertEqual(caps.nearestResolution(to: 200), 300)
        XCTAssertEqual(caps.nearestResolution(to: 900), 600)
    }

    func testXMLLiteIgnoresPrefixAndPluralTags() {
        let xml = "<scan:ColorModes><scan:ColorMode>RGB24</scan:ColorMode></scan:ColorModes>"
        XCTAssertEqual(XMLLite.allTexts("ColorMode", in: xml), ["RGB24"],
                       "ColorModes 不能被当成 ColorMode")
    }

    // MARK: - Get-Jobs

    func testJobGroupsParsing() throws {
        var b: [UInt8] = []
        b += [0x01, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x09]

        b.append(IPPTag.jobAttributes)
        appendIntAttribute(&b, name: "job-id", value: 1)
        appendIntAttribute(&b, tag: IPPTag.enumeration, name: "job-state", value: 3)

        b.append(IPPTag.jobAttributes)
        appendIntAttribute(&b, name: "job-id", value: 2)
        appendIntAttribute(&b, tag: IPPTag.enumeration, name: "job-state", value: 5)

        b.append(IPPTag.endOfAttributes)

        let response = try IPPResponse.decode(Data(b))
        XCTAssertEqual(response.jobGroups.count, 2)

        let jobs = response.jobGroups.map { PrintJobResult(group: $0) }
        XCTAssertEqual(jobs.map(\.jobID), [1, 2])
        XCTAssertEqual(jobs.map(\.jobState), [3, 5])
    }

    // MARK: - 辅助

    private func appendUInt16(_ out: inout [UInt8], _ v: UInt16) {
        out.append(UInt8((v >> 8) & 0xFF))
        out.append(UInt8(v & 0xFF))
    }

    /// memberAttrName 的 name-length 是 0，属性名放在 value 里。
    private func appendMemberName(_ out: inout [UInt8], _ name: String) {
        let bytes = Array(name.utf8)
        out.append(IPPTag.memberAttrName)
        appendUInt16(&out, 0)
        appendUInt16(&out, UInt16(bytes.count))
        out += bytes
    }

    private func appendValue(_ out: inout [UInt8], tag: UInt8, value: String) {
        let bytes = Array(value.utf8)
        out.append(tag)
        appendUInt16(&out, 0)
        appendUInt16(&out, UInt16(bytes.count))
        out += bytes
    }

    private func appendValue(_ out: inout [UInt8], tag: UInt8, value: Int32) {
        out.append(tag)
        appendUInt16(&out, 0)
        appendUInt16(&out, 4)
        let u = UInt32(bitPattern: value)
        out += [UInt8((u >> 24) & 0xFF), UInt8((u >> 16) & 0xFF),
                UInt8((u >> 8) & 0xFF), UInt8(u & 0xFF)]
    }

    private func appendIntAttribute(_ out: inout [UInt8], tag: UInt8 = IPPTag.integer,
                                    name: String, value: Int32) {
        let bytes = Array(name.utf8)
        out.append(tag)
        appendUInt16(&out, UInt16(bytes.count))
        out += bytes
        appendUInt16(&out, 4)
        let u = UInt32(bitPattern: value)
        out += [UInt8((u >> 24) & 0xFF), UInt8((u >> 16) & 0xFF),
                UInt8((u >> 8) & 0xFF), UInt8(u & 0xFF)]
    }
}

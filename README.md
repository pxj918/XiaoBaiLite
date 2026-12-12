# XiaoBaiLite — 简易版局域网打印

一个只做一件事的 iOS 打印客户端：**发现局域网打印机，把 PDF / 图片 / 文本打出去。**

没有账号、没有云、没有广告、没有收费墙。装了就能用。

---

## 为什么是局域网，不是云

这是盘完「小白智慧打印 4.14.0」之后的技术判断。它的 `Info.plist` 自己写着：

```json
"NSBonjourServices": ["_ipp._tcp", "_ipps._tcp", "_pdl-datastream._tcp",
                      "_uscan._tcp", "_uscans._tcp", "_scanner._tcp"]
```

六个 Bonjour 服务，全部是局域网协议。它确实也有 `EpsonCloudPrintSDK`，但
`epsonconnect` 字符串在 214 MB 主二进制里 **0 命中**——云那套是 WebView 授权 +
自家服务端代理，客户端拿不到也不需要 `client_id`。

所以「简易版」把云整条砍掉，只留局域网。这条路零凭据、零申请，同网段立刻能出纸。

---

## 结构

```
XiaoBaiLite/
├── App/                         SwiftUI 界面 + 平台胶水
│   ├── XiaoBaiLiteApp.swift     @main，三个 tab
│   ├── AppState.swift           全局状态、打印流程编排
│   ├── PrinterDiscovery.swift   Bonjour 发现（NetService）
│   ├── PrinterListView.swift    设备列表 / 手动添加
│   ├── PrintComposerView.swift  选文件 + 参数 + 执行
│   ├── LogView.swift            日志
│   ├── PDFRenderer.swift        图片/文本 → PDF
│   └── Info.plist               局域网权限 + ATS 放开
├── XiaoBaiLiteKit/              纯协议层，Linux 上可测
│   ├── IPPTag.swift             标签/操作码/状态码（RFC 8010/8011）
│   ├── IPPValue.swift           值类型与属性
│   ├── IPPRequest.swift         报文编码
│   ├── IPPResponse.swift        报文解码（偏执式边界检查）
│   ├── IPPClient.swift          Get-Printer-Attributes / Print-Job / Get-Job-Attributes
│   ├── Printer.swift            设备模型与能力集
│   ├── PrintSettings.swift      纸张/单双面/颜色/质量/份数/页码
│   ├── RawPrintClient.swift     9100 RAW 兜底
│   └── PrintError.swift         分环节错误
└── .github/workflows/           GitHub Actions 出未签名 IPA
```

---

## 三条协议通道

| 通道 | 实现 | 用在哪 |
|---|---|---|
| IPP | `IPPClient.printJob` | 主路径。`POST /ipp/print`，`Content-Type: application/ipp` |
| IPPS | 同上，`useTLS = true` | 打印机开了 631 TLS 时 |
| RAW 9100 | `RawPrintClient.send` | 兜底。无回执，能不能出纸看打印机认不认这份字节 |

Bonjour 的 TXT 记录里 `rp` 字段决定资源路径，通常是 `ipp/print`。拿错就是 404，
所以 `PrinterDiscovery` 显式读 `rp`，读不到才退回默认值。

---

## IPP 报文长什么样

一个 Get-Printer-Attributes 请求，逐字节：

```
01 01                    IPP/1.1
00 0B                    operation-id = Get-Printer-Attributes
00 00 00 01              request-id
01                       operation-attributes-tag
  47 00 12 "attributes-charset" 00 05 "utf-8"
  48 00 1B "attributes-natural-language" 00 05 "zh-cn"
  45 00 0B "printer-uri" 00 1A "ipp://192.168.110.51:631/ipp/print"
  44 00 14 "requested-attributes" 00 0D "printer-state"
     44 00 00 00 0F "media-supported"      ← 多值：name-length 写 0
03                       end-of-attributes-tag
```

Print-Job 就是在 `03` 之后直接拼文档字节，一次 POST 完成建单+传文件+下发。

---

## 为什么图片要先转 PDF

打印机的 `document-format-supported` 里 `application/pdf` 几乎必有，
`image/jpeg` 不一定，`image/png` 基本没有。

与其赌对方支持什么，不如在客户端用 `UIGraphicsPDFRenderer` 把图片按目标纸张
排成一页 PDF，只发一种格式。`PDFRenderer` 支持三种缩放：

- **适合页面** — 等比缩放塞进页面，居中
- **填满页面** — 等比放大铺满，超出裁掉
- **实际大小** — 按 72dpi 原尺寸，超出裁掉

纯文本走另一条：等宽字体、按可用宽度逐字折行、超页自动 `beginPage()`。

---

## 编译

### 路线 A：GitHub Actions（Windows 上也能出 IPA）

推到 GitHub，Actions 自动跑两个 job：

1. `test-kit` — ubuntu 上 `swift test`，验证 IPP 编解码
2. `build-ipa` — `macos-latest` 上 `xcodegen` + `xcodebuild` 全关签名，打成未签名 IPA

产物在 run 页面的 Artifacts 里，`XiaoBaiLite-unsigned-ipa`。

### 路线 B：Mac 本地

```bash
brew install xcodegen
cd XiaoBaiLite
xcodegen generate
xcodebuild -project XiaoBaiLite.xcodeproj -scheme XiaoBaiLite \
  -configuration Release -sdk iphoneos -destination 'generic/platform=iOS' \
  -derivedDataPath build \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO \
  CODE_SIGN_IDENTITY="" CODE_SIGN_ENTITLEMENTS="" ONLY_ACTIVE_ARCH=NO build

rm -rf Payload && mkdir -p Payload
cp -R build/Build/Products/Release-iphoneos/XiaoBaiLite.app Payload/
zip -qry XiaoBaiLite-unsigned.ipa Payload
```

### 装

TrollStore / 巨魔 直接装未签名 IPA。

---

## 用法

1. iPhone 连上和打印机同一个 WiFi
2. 打开 App，首次会弹「允许访问本地网络」——**必须允许**，拒绝后 mDNS 和到内网 IP 的连接都会被系统掐掉
3. 等设备列表出来，或者点右上角 `+` 手动填 IP
4. 左滑设备可以「查询」能力，看它自报的型号、状态、纸张
5. 去「打印」页选文件、调参数、开始打印
6. 卡住就看「日志」页，每一步都有记录

---

## 已知限制

| 限制 | 说明 |
|---|---|
| 只支持 IPP/RAW | 不支持厂商私有协议（Epson Connect、HP ePrint 等） |
| 没有扫描 | `_uscan._tcp` 没实现，只做打印 |
| 没有任务队列 | 一次一个文件，不排队 |
| 图片转 PDF 是位图 | 不保留矢量，高倍放大可能糊 |
| RAW 9100 无回执 | 发出去就不管了，是否出纸无法确认 |
| 不支持认证 | 需要用户名密码的打印机连不上 |

---

## 单测覆盖

`IPPCodecTests` 18 个 + `FeatureTests` 12 个，共 30 个用例，全部在 Linux 上跑（`swift test`，Swift 6.4.3 / ubuntu-24.04）：

- 报文头必须是 `01 01` + 正确操作码 + 大端 request-id
- charset 属性的 tag / name-length / value-length 布局
- 多值属性的第二个值 name-length 必须为 0
- Print-Job 文档字节紧跟在 `end-of-attributes` 之后
- 解码打印机属性、多值属性、job 响应、错误状态
- `textWithLanguage` 嵌套结构
- 截断报文抛 `truncated` 而不是崩
- collection 整段跳过且后续属性仍可读
- `ippURI` / `httpURL` 拼接（含 TLS、含无前导斜杠）
- 默认参数只发 `media`；全参数发六个属性
- 纸张集合过滤与 A4 兜底
- 单双面 rawValue 与 IPP 关键字一致

---

## 构建记录

仓库：<https://github.com/pxj918/XiaoBaiLite>

最近一次成功的 CI（`e0394ac`）：

| 环节 | 结果 |
|---|---|
| `test-kit`（ubuntu-latest） | `Executed 18 tests, with 0 failures (0 unexpected) in 0.108 seconds` |
| `build-ipa`（macos-latest，Xcode 26.6 / iPhoneOS26.5.sdk） | `** BUILD SUCCEEDED **` |
| 产物 | `XiaoBaiLite-unsigned.ipa`，309,435 B（302 KB） |
| Bundle 校验 | `com.example.XiaoBaiLite`，`NSBonjourServices` 三项都在 |

IPA 里只有四个条目，没有多余框架：

```
Payload/XiaoBaiLite.app/XiaoBaiLite     1,202,264 B
Payload/XiaoBaiLite.app/Info.plist          1,629 B
Payload/XiaoBaiLite.app/PkgInfo                 8 B
```

未签名，TrollStore / 巨魔 直接装。

---

## v2 功能矩阵

v1 只有「选文件 → 打出去」。v2 按小白的实际功能补齐了本地能做的部分。

| 能力 | 实现 | 依赖 |
|---|---|---|
| 打印机发现 | `_ipp._tcp` / `_ipps._tcp` / `_pdl-datastream._tcp` | Bonjour |
| 打印 | IPP `Print-Job` / `Validate-Job` / `Get-Job-Attributes` | RFC 8010/8011 |
| 兜底打印 | RAW 9100 直灌字节 | TCP |
| 批量打印 | `PrintQueue` actor 串行下发，失败不中断 | 本地 |
| 打印机队列 | `Get-Jobs` 列表 + `Cancel-Job` 取消 | IPP |
| 耗材余量 | 解析 `printer-supply` collection | IPP |
| 扫描 | eSCL：`ScannerCapabilities` → `ScanJobs` → `NextDocument` | eSCL/AirScan |
| 扫描仪发现 | `_uscan._tcp` / `_uscans._tcp` | Bonjour |
| 打印历史 | `JobHistoryStore`，300 条上限，可重打 | 本地 |
| 照片宫格 | 一张图排 1/2/4/6/9 份，带裁切虚线 | CoreGraphics |
| 证件照 | 一寸/小二寸/二寸/护照/签证/驾照，自动居中裁切排满 | CoreGraphics |
| 纸张模板 | 横线/方格 5·10mm/田字格/五线谱/待办/错题 | CoreGraphics |
| 外部文件 | 「拷贝到小白 Lite」直接进队列 | `CFBundleDocumentTypes` |
| 扫描后处理 | 存相册 / 分享 / 直接打印（自动转 PDF） | Photos |

### 关键实现点

**耗材**：IPP 的 `printer-supply` 是 collection，RFC 8010 里没有成员分隔符，
成员边界只能靠「同一个 `memberAttrName` 重复出现」判定。CUPS 系固件就是这个行为，
`IPPResponse.parseCollection` 按这条规则切分，同时保证集合后面的普通属性还能读。

**扫描**：`ScanJobs` 的响应体是空的，作业地址只在 `Location` 头里。拿不到就只能失败，
自己拼 URL 各家都不一样。扫完要 `DELETE` 掉作业，否则打印机会一直挂着一个 ScanJob。

**批量打印**：`PrintQueue` 是 actor，`drain` 逐个 await。单个失败返回 `.failed` 继续下一个
——打十张照片，第三张坏了不该把后面七张扔掉。

**证件照裁切**：等比放大后居中裁切（`max` 缩放 + `clip`），不是拉伸。
所以原图不必是标准比例，脸大致在中间就行。

**排版全在客户端**：打印机的 `media` 只认整张纸，它不会帮你把 8 张一寸照摆到 6 寸相纸上。
排版必须在发出去之前就画成 PDF。

### 故意没做的

- **云打印 / 远程打印**：小白的「远程打印」是服务端下发到家里的手机、手机当桥本地打。
  这需要一个后端 + 设备长连接，不是客户端能自己完成的。
- **账号体系 / 模板商店**：同理，要服务端。
- **OCR、试卷还原、错题本自动切题**：要模型，离线版做不动。

这三块缺的是服务端和模型，不是客户端能力。剩下能本地做的，v2 都做了。

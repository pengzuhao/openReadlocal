# ReadLocal

离线优先的原生 iOS 17+ 稍后阅读、RSS/Atom 订阅阅读、开发者代码块渲染与 Obsidian Markdown 高亮导出应用——零订阅、零云端锁定、零第三方依赖。

[English](README.md) | 简体中文

![iOS 17+](https://img.shields.io/badge/iOS-17%2B-0A84FF?style=flat-square&logo=apple&logoColor=white)
![Swift 6](https://img.shields.io/badge/Swift-6.0-F05138?style=flat-square&logo=swift&logoColor=white)
![零依赖](https://img.shields.io/badge/Dependencies-Zero-2EA043?style=flat-square)
![License](https://img.shields.io/badge/License-MIT-blue?style=flat-square)

## 为什么选择 ReadLocal？

主流稍后阅读产品往往把你的收藏文章与阅读高亮锁在云端账号和按月订阅里，而且经常把技术文章里的代码块强行折行、破坏缩进。**ReadLocal** 将所有文章、RSS 订阅、图片缓存与高亮批注以开放的 JSON 与 Markdown 保存在本地设备中，让你永久拥有自己的知识资产。

- **零订阅、零云端锁定**：全部文章、订阅、高亮与阅读进度都以原子写入 JSON（`readlocal_vault.json`）存在本地，随时一键导出为标准 `.md` 文件。
- **专为技术与开发者阅读打造**：完整保留 `<pre><code>` 围栏语言标签，支持轻量语法着色、可选行号、横向滚动不折行与一键复制。
- **原生 Swift 6、零第三方依赖**：正文提取、RSS/OPML 解析、并发存储与导出逻辑全部沉淀在 `Packages/ReadLocalCore`，仅依赖系统框架（`Foundation`、`XMLParser`、`CryptoKit`、`SwiftUI`）。
- **内置 iOS Share Extension 分享扩展**：在 Safari 或任意 App 通过系统分享面板一键入队至 App Group（`group.dev.mymacs.readlocal`），支持快捷打标与随手批注，离线也能保存。
- **完整支持 RSS 2.0、Atom 1.0 与 OPML 2.0**：基于禁用外部实体解析（防 XXE）的 `Foundation.XMLParser`，支持 OPML 批量导入/导出订阅列表。
- **开箱即用的 Obsidian 高亮导出**：自动生成转义安全的 YAML Frontmatter，支持按颜色分组或按时间排序，输出原生 Obsidian Callout（`> [!quote]`、`> [!tip]` 等）。

## 系统架构

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/architecture/readlocal-architecture.dark.png">
  <source media="(prefers-color-scheme: light)" srcset="docs/architecture/readlocal-architecture.light.png">
  <img alt="ReadLocal 系统架构图" src="docs/architecture/readlocal-architecture.light.png">
</picture>

交互式与矢量视图：[交互式 HTML](docs/architecture/readlocal-architecture.html) · [亮色 SVG](docs/architecture/readlocal-architecture.light.svg) · [暗色 SVG](docs/architecture/readlocal-architecture.dark.svg)

**一眼看懂：**
- **纯 Swift 领域核心库（`ReadLocalCore`）**：同时支持 iOS 17+ 与 macOS 14+，正文提取、订阅与 OPML 解析、全文检索、图片缓存与 Markdown 导出均可直接用 `swift test` 快速无头测试。
- **Actor 并发安全本地存储**：`ArticleStore`、`ShareQueueStore` 与 `OfflineImageCache` 均为 Swift 6 `actor`，采用原子写入、GUID/规范化 URL 自动去重及有界磁盘 LRU 淘汰。
- **无云端 App Group 跨进程协同**：`ReadLocalShareExtension` 将系统分享链接写入共享容器 `group.dev.mymacs.readlocal` 下的 `share_queue.json`，回到主应用后由 `ReadLocalViewModel` 自动拉取入库。

## 核心工作流

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/architecture/readlocal-workflow.dark.png">
  <source media="(prefers-color-scheme: light)" srcset="docs/architecture/readlocal-workflow.light.png">
  <img alt="ReadLocal 核心工作流图" src="docs/architecture/readlocal-workflow.light.png">
</picture>

交互式与矢量视图：[交互式 HTML](docs/architecture/readlocal-workflow.html) · [亮色 SVG](docs/architecture/readlocal-workflow.light.svg) · [暗色 SVG](docs/architecture/readlocal-workflow.dark.svg)

1. **多入口采集**：通过 `ReadLocalShareExtension` 从 Safari/系统分享面板保存链接（可附快捷标签和笔记），或在主应用内输入 URL、粘贴原始 HTML、订阅 RSS/Atom 源、导入 OPML 2.0 订阅文件。
2. **入队与直连抓取**：分享扩展将链接原子写入 `ShareQueueStore`（`share_queue.json`）。主应用清空队列或刷新订阅时，由 `FeedFetcher` 校验 `http`/`https` 协议并以 25 秒超时、15 MB 响应上限直连抓取。
3. **离线降级兜底**：若当前处于离线状态或抓取失败，`ReadLocalViewModel` 会向 `ArticleStore` 写入本地书签占位文章，确保分享过的链接绝不丢失。
4. **正文提取、去重与落盘**：`ArticleExtractor` 剥离导航、广告与弹窗并转为结构化 Markdown（保留表格与带语言标签的代码块）；`FeedParser` 在禁用外部实体解析下解析 RSS 2.0 / Atom 1.0；`ArticleStore` 按 GUID 与规范 URL 去重后原子落盘；`OfflineImageCache` 按规范 URL 的 SHA-256 缓存图片（单图 10 MB / 总容量 100 MB LRU）。
5. **沉浸阅读、高亮与导出**：`ReaderView` 通过 `MarkdownBlockParser` 渲染结构化内容、横向滚动代码块（`CodeBlockView`）、五色高亮与批注，支持加权离线全文检索以及经由 `MarkdownExporter` 一键复制或导出 `.md` 文件到 Obsidian。

## 核心能力

### 核心引擎模块（`ReadLocalCore`）

| 模块 | 核心组件 | 关键能力 |
| --- | --- | --- |
| **正文提取** | `ArticleExtractor`、`HTMLEntityDecoder`、`MarkdownBlockParser` | 容错 HTML 树解析（`HTMLMiniParser`）、元数据解析（OG/Twitter/`<h1>`/作者/发布日期/Canonical URL）、英文（220 词/分）与中日韩字符（450 字/分）阅读时长估算、广告/Cookie 横幅降噪、Markdown 表格与代码块语言自动识别（`language-*`、`lang-*`、`highlight-source-*`、`data-lang`）。 |
| **订阅与 OPML** | `FeedParser`、`FeedDateParser`、`FeedFetcher`、`OPMLCodec` | 零依赖 `Foundation.XMLParser` 解析 RSS 2.0、Atom 1.0 与 OPML 2.0（支持嵌套分组目录映射为标签）、RFC 822/2822 与 ISO 8601/RFC 3339 日期规范化、禁用 XXE、基于 GUID 与规范链接去重。 |
| **本地持久化** | `ArticleStore`、`ShareQueueStore`、`OfflineImageCache` | Swift 6 `actor` 原子 JSON 知识库（`readlocal_vault.json`）、收件箱/归档/星标、规范化标签、阅读进度持久化、App Group 分享队列（`share_queue.json`）与 SHA-256 磁盘 LRU 图片缓存（单图 10 MB、总计 100 MB）。 |
| **本地全文检索** | `ArticleStore.search` | 离线多词 AND 匹配与字段加权排序：标题（+40）、标签（+30）、高亮引文（+28）、高亮笔记（+26）、代码块（+24）、作者（+20）、正文（+15），并附精确短语加分与上下文摘要。 |
| **Markdown 导出** | `MarkdownExporter` | 转义安全的 YAML Frontmatter（`title`、`author`、`source`、`published`、`saved`、`status`、`favorite`、`reading_time_minutes`、`word_count`、`highlights_count`、`tags`），支持单篇或批量 `.md` 导出、复制剪贴板或系统分享。 |

### 五色高亮与 Obsidian Callout 映射

| 颜色 | 展示名称 | Obsidian Callout 类型 |
| --- | --- | --- |
| `yellow` | Yellow | `> [!quote]` |
| `green` | Green | `> [!tip]` |
| `blue` | Blue | `> [!info]` |
| `pink` | Pink | `> [!important]` |
| `purple` | Purple | `> [!note]` |

### 开发者阅读器定制（`ReadLocalApp`）

- **排版与主题**：支持 `Serif` / `Sans` / `Mono` 字体、字号与行距调节，以及 `System` / `Paper`（护眼纸感）/ `Midnight`（深蓝暗黑）三种阅读主题（`ReaderPreferences`）。
- **代码块渲染（`CodeBlockView` + `SyntaxHighlighter`）**：顶部语言角标、可选行号、覆盖 Swift/Go/Rust/Python/SQL/Shell/TypeScript 等常见语法的轻量着色、横向滚动零折行、文本选取与一键复制。

## 快速开始

### 环境要求

- **macOS** 与 **Xcode 16+**（Swift 6.0 工具链与 iOS 17+ SDK）
- 已安装的 **iOS 17+ Simulator** 运行时

### 构建与测试命令

当系统的 `xcode-select` 指向 Command Line Tools 时，`Makefile` 会自动检测并使用 `/Applications/Xcode.app/Contents/Developer`。

```bash
# 运行 ReadLocalCore 全部 8 组 Swift 6 单元测试（开启 -warnings-as-errors）
make test

# 构建免签名 iOS Simulator 调试包（开启 SWIFT_TREAT_WARNINGS_AS_ERRORS=YES）
make build-sim

# 清理构建缓存与 DerivedData 产物
make clean
```

在模拟器或真机上交互运行：

1. 使用 Xcode 16+ 打开 `ReadLocal.xcodeproj`。
2. 选择 `ReadLocal` Scheme 与 iOS 17+ 模拟器（或真机）。
3. 按 `Cmd+R` 编译运行。首次启动会自动预置一篇离线欢迎文章，可直接体验代码块渲染、五色高亮与 Obsidian Markdown 导出。

### iOS 权限与 Entitlement 说明

- **App Group（`group.dev.mymacs.readlocal`）**：同时配置在 `ReadLocalApp/ReadLocal.entitlements` 与 `ReadLocalShareExtension/ReadLocalShareExtension.entitlements` 中，用于在主应用与分享扩展间共享 `share_queue.json`。若使用个人 Apple Developer 账号进行真机签名，请将 Bundle Identifier 与 App Group 标识符替换为你的团队配置；在免签名模拟器构建或单元测试中，`ShareQueueStore` 会自动回退至应用的 Application Support 目录。
- **零敏感系统权限**：ReadLocal **不申请**相机、面容 ID、定位、相册、通讯录、麦克风或跨 App 追踪权限。
- **按需直连网络**：仅在用户主动抓取网页、刷新 RSS/Atom 订阅或加载文章外链图片至 `OfflineImageCache` 时发起 `http`/`https` 请求，无任何统计上报或自建后端服务。

## 项目结构

```text
openReadlocal/
├── Packages/
│   └── ReadLocalCore/                      # 纯 Swift 6.0 核心库（支持 iOS 17+ / macOS 14+）
│       ├── Package.swift
│       ├── Sources/ReadLocalCore/
│       │   ├── Models/                     # Article, Highlight, FeedModels, ReaderBlock, ShareQueueItem
│       │   ├── Extraction/                 # ArticleExtractor, HTMLEntityDecoder, MarkdownBlockParser
│       │   ├── Feeds/                      # FeedParser, FeedDateParser, FeedFetcher, OPMLCodec
│       │   ├── Storage/                    # ArticleStore, ShareQueueStore, OfflineImageCache
│       │   └── Export/                     # MarkdownExporter
│       └── Tests/ReadLocalCoreTests/       # 8 组 Swift 6 单元测试套件
├── ReadLocalApp/                           # iOS 17+ SwiftUI 主应用
│   ├── ReadLocalApp.swift
│   ├── Info.plist
│   ├── ReadLocal.entitlements              # App Group: group.dev.mymacs.readlocal
│   ├── Utilities/                          # ReaderPreferences, SyntaxHighlighter
│   ├── ViewModels/                         # ReadLocalViewModel (@Observable @MainActor)
│   └── Views/                              # MainTabView, ArticleListView, ReaderView, CodeBlockView,
│                                           # HighlightSheetView, ExportMarkdownSheetView, FeedsView,
│                                           # SearchView, AddArticleSheetView, ShareSheetView
├── ReadLocalShareExtension/                # iOS 分享扩展（Safari / 系统分享面板）
│   ├── ShareViewController.swift           # SwiftUI 确认面板 + App Group 入队
│   ├── Info.plist
│   └── ReadLocalShareExtension.entitlements
├── ReadLocal.xcodeproj/
├── docs/
│   ├── SPEC.md                             # 详细技术规格文档
│   └── architecture/                       # Archify 交互式 HTML、SVG 与 PNG 架构/工作流图
├── .github/
│   ├── ISSUE_TEMPLATE/                     # Bug 反馈、功能建议与 Issue 配置
│   └── PULL_REQUEST_TEMPLATE.md
├── CONTRIBUTING.md
├── SECURITY.md
├── Makefile
└── LICENSE
```

## 文档、贡献与安全

- **技术规格文档**：[docs/SPEC.md](docs/SPEC.md)
- **贡献指南**：[CONTRIBUTING.md](CONTRIBUTING.md)
- **安全与隐私模型**：[SECURITY.md](SECURITY.md)
- **开源协议**：MIT License — 详见 [LICENSE](LICENSE)

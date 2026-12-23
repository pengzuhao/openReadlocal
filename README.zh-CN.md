# ReadLocal

**ReadLocal** 是一款开源（MIT 协议）、离线优先的原生 iOS 17+ 稍后阅读、RSS/Atom 订阅阅读、开发者代码块渲染与 Markdown/Obsidian 高亮导出应用，旨在成为 Readwise Reader / Matter 的零订阅本地替代方案。

## 核心特性

- **启发式 HTML 正文提取与 Markdown 转换（`ArticleExtractor`）**
  - 自动剥离导航栏、页脚、侧边栏、脚本、样式、Cookie 横幅、订阅弹窗与广告噪声。
  - 自动提取标题、作者、发布时间、Canonical URL、摘要、字数与阅读时长（支持英文单词与中日韩字符统计）。
  - 完整保留多级标题、嵌套列表、引用块、Markdown 表格，以及带语言识别的围栏代码块（支持 `language-swift`、`lang-go`、`highlight-source-rust`、`data-lang` 等常见标注）。
- **RSS 2.0 与 Atom 1.0 订阅解析（`FeedParser`）**
  - 基于系统原生 `Foundation.XMLParser`，零第三方依赖。
  - 统一规范化 RFC 822 / RFC 2822 与 ISO 8601 日期格式。
  - 基于 GUID/ID 与规范化链接自动去重。
- **离线文章与高亮知识库（`ArticleStore`）**
  - Swift 6 `actor` 并发安全存储，使用原子写入 JSON 持久化。
  - 支持收件箱（Inbox）、归档（Archive）、星标收藏（Favorites）、标签管理、阅读进度记录、多色高亮与笔记批注。
  - 毫秒级本地全文检索，覆盖标题、作者、正文、代码块、标签、高亮摘录与笔记内容。
- **Markdown / Obsidian 导出器（`MarkdownExporter`）**
  - 自动生成标准 YAML Frontmatter（`title`、`author`、`source`、`published`、`saved`、`tags` 等元数据）。
  - 支持按高亮颜色分组或按时间排序，支持 Obsidian Callout 语法与纯 Markdown 引用模式，可选择完整文章或仅导出高亮笔记，一键复制或导出 `.md` 文件。
- **App Group 分享队列（`ShareQueueStore`）**
  - 面向 iOS Share Extension 设计的原子 JSON 分享队列，自动按规范 URL 去重，回到主应用即可一键导入。
- **面向开发者的 SwiftUI 阅读器（`ReadLocalApp`）**
  - 自由切换字体（Serif / Sans / Mono）、字号、行距及主题（System / Paper / Midnight）。
  - 代码块支持语言角标、可选行号、轻量语法着色、横向滚动不折行与一键复制。

## 目录结构

```text
openIos/openReadlocal/
├── Packages/
│   └── ReadLocalCore/           # Swift 6.0 核心库（支持 iOS 17+ / macOS 14+）
│       ├── Sources/ReadLocalCore/
│       └── Tests/ReadLocalCoreTests/
├── ReadLocalApp/                # iOS 17+ SwiftUI 应用层
├── ReadLocal.xcodeproj/
├── docs/SPEC.md                 # 技术架构规格文档
└── Makefile
```

## 构建与测试

需要 Xcode 16+（Swift 6.0，iOS 17+ SDK）。`Makefile` 会自动检测 `/Applications/Xcode.app/Contents/Developer`。

```bash
# 运行 ReadLocalCore Swift 6 单元测试（开启 -warnings-as-errors）
make test

# 构建 iOS Simulator 调试包（免签名）
make build-sim

# 清理构建产物
make clean
```

## 开源协议

基于 MIT 协议开源，详见 [LICENSE](LICENSE)。

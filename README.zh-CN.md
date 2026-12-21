<p align="center">
  <a href="./README.md">English</a> · <strong>简体中文</strong>
</p>

<p align="center">
  <img src=".github/assets/cheatreader-hero.svg" alt="CheatReader 首页横幅" />
</p>

<p align="center">
  <strong>一个为低干扰阅读而设计的悬浮桌面阅读器。</strong>
</p>

<p align="center">
  CheatReader 让你在桌面角落继续读书，而不是把整个屏幕交给传统阅读应用。
</p>

<p align="center">
  <img alt="Platform" src="https://img.shields.io/badge/platform-Flutter-54C5F8?style=flat-square">
  <img alt="Desktop" src="https://img.shields.io/badge/focus-desktop-2F4858?style=flat-square">
  <img alt="Formats" src="https://img.shields.io/badge/formats-txt%20%7C%20epub%20%7C%20html%20%7C%20md%20%7C%20fb2%20%7C%20docx%20%7C%20pdf-B08968?style=flat-square">
  <img alt="UI" src="https://img.shields.io/badge/mode-transparent%20text--only-F0E6DC?style=flat-square&labelColor=16110F&color=F0E6DC">
</p>

> [!NOTE]
> **修改版说明** — 本仓库是基于 [**yaoyao2mm/cheatreader**](https://github.com/yaoyao2mm/cheatreader)（原作者：**yaoyao2mm**）修改而来的衍生版本，由 [fengxiayi0](https://github.com/fengxiayi0) 维护，仓库地址为 [fengxiayi0/cheatreader-online](https://github.com/fengxiayi0/cheatreader-online)。
> 原项目版权归 yaoyao2mm 所有（Copyright (c) 2026 yaoyao2mm），采用 [CheatReader Non-Commercial License](./LICENSE)；本仓库保留原许可证与全部署名，与原项目作者无隶属或背书关系。
> 本修改版新增：可选的 Legado（阅读 3.0）JSON 声明式书源导入、在线搜书、加载书籍详情与目录，以及按章抓取或整本下载为本地书籍；原有本地阅读功能保持不变。

> [!IMPORTANT]
> CheatReader 默认是本地多文件格式阅读器，并可选支持由用户自行导入的 Legado（阅读）格式 JSON 书源。
> 应用不内置、不推荐任何线上站点或书源；在线请求只从你导入的书源直接发往对应站点。
> 请确保你对自己的书源配置及抓取内容拥有相应权利，并遵守适用法律法规与站点规则。
> 本项目仅供学习交流使用。
> 作者本人不会将本软件用于任何商业用途，也不会依靠本软件获利。

## 关于本修改版

- **上游项目**：[yaoyao2mm/cheatreader](https://github.com/yaoyao2mm/cheatreader)，作者 **yaoyao2mm**
- **本仓库**：[fengxiayi0/cheatreader-online](https://github.com/fengxiayi0/cheatreader-online)，维护者 **fengxiayi0**
- **基线版本**：上游 `v0.1.35`（`aecc8bb`），加上本仓库新增 Legado 书源支持的提交 `965e52e`
- **主要改动**：
  - 支持导入和管理声明式 Legado 3.0 JSON 书源；
  - 支持并发搜索已启用书源、加载书籍详情与目录；
  - 支持按章抓取正文、整本下载并保存为本地托管书籍；
  - 补充对应的界面、本地化、文档与测试。
- **书源发布**：本仓库不内置、不发布、不推荐任何指向第三方站点的真实书源。支持的格式说明见[在线书源与搜索](#在线书源与搜索)，占位示例见 [`examples/legado-book-source.example.json`](./examples/legado-book-source.example.json)。

## 这个项目解决什么问题

大多数阅读器都希望你“进入阅读状态”，占据主要注意力。
CheatReader 的方向相反：它更轻、更安静、更适合挂在桌面边缘，让你在工作流里继续读。

## 亮点

- 真正的透明文字模式，只保留文字，不压背景块
- 单行 / 多行两种紧凑阅读模式
- 支持双击、中键、快捷键等切换方式
- 支持调节行距、阅读宽度和键盘控制，便于长时间使用
- 支持按行号、页号、百分比直接跳转，也支持文本搜索和上一个 / 下一个匹配跳转
- 支持加载本地自定义字体，并在字体选项里直接切换使用
- Windows、macOS 和 Linux X11 支持系统级老板键，可在应用失焦后隐藏和恢复窗口
- 支持 `txt`、`epub`、`html`、`markdown`、`fb2`、`docx`、`pdf`
- 导入后的本地托管副本，重启后仍能恢复阅读
- 可导入 Legado（阅读）格式 JSON 书源，在线搜书、查看目录并抓取章节或整本阅读
- 面向桌面、低干扰、可拖拽导入的轻量阅读体验

<p align="center">
  <img src=".github/assets/cheatreader-intro-transparent-en.svg" alt="CheatReader 透明模式介绍图" />
</p>

![CheatReader 全屏演示](https://raw.githubusercontent.com/yaoyao2mm/cheatreader/main/.github/assets/full-screen-1.gif)

## 平台支持

| 平台 | 状态 | 说明 |
| --- | --- | --- |
| macOS | 支持最佳 | 透明模式在这里体验最完整 |
| Windows | 支持 | 采用同一套悬浮阅读逻辑，建议在目标机器上实测 |
| Linux | 支持 | 采用同一套悬浮阅读逻辑，Ubuntu 启动时会优先使用更稳妥的多行恢复模式 |

## 支持的格式

| 格式 | 支持情况 | 说明 |
| --- | --- | --- |
| `txt` | 完整支持 | 包含编码识别 |
| `epub` | 文本提取 | 抽取章节正文进入现有阅读流 |
| `html` / `htm` / `xhtml` | 文本提取 | 去掉页面外壳，只保留主体文本 |
| `md` / `markdown` | 文本提取 | 去掉 Markdown 语法后进入阅读 |
| `fb2` | 文本提取 | 提取 FictionBook 主体章节文本 |
| `docx` | 文本提取 | 抽取 Word 正文进入现有的文本阅读流 |
| `pdf` | 文本提取 | 尽力抽取文本层内容；扫描版或复杂排版 PDF 可能失败或顺序不理想 |

## 在线书源与搜索

应用不内置任何书源，需要自行导入。入口在右键控制面板的「在线书源」区域。本仓库不发布任何真实的第三方书源；[`examples/legado-book-source.example.json`](./examples/legado-book-source.example.json) 仅使用保留域名 `example.com` 演示 JSON 结构。

1. **管理书源**：支持从 JSON 文件、JSON 链接或剪贴板导入。可识别单个书源对象、书源数组、`sources` / `bookSources` 包装对象，以及 JSON Lines；同一个 `bookSourceUrl` 会更新已有书源而不重复添加。导入后可单独启用 / 停用、全部启用 / 停用或删除。
2. **在线搜书**：只搜索已启用的书源，默认并发 6 个；每个失败书源的原因会单独列出，不影响其他书源的结果。
3. **打开书籍**：点击搜索结果的「阅读」会加载详情与目录。可以按需抓取单个章节，也可以「下载全本并阅读」。抓取到的文本会像本地导入的书一样保存为托管副本并加入书架，之后可以离线阅读、保留阅读进度并继续使用全部阅读设置。
4. 单个章节与整本下载共用同一个书架条目（按书源和书籍地址标识）；再次打开同一本书的其它章节或整本时，会更新这个条目的本地副本。

### 书源格式支持范围

导入格式遵循 Legado（阅读 3.0）书源 JSON 的常用字段：

- 基础字段：`bookSourceName`、`bookSourceUrl`、`bookSourceGroup`、`enabled`、`header`、`searchUrl`、`ruleSearch`、`ruleBookInfo`、`ruleToc`、`ruleContent`。目前只接受 `bookSourceType` 为空或 `0` 的文字书源。
- 搜索地址：支持 `{{key}}` / `{{searchKey}}`、`{{page}}`、`{{pageIndex}}`、`<值1,值2>` 分页写法，以及 URL 末尾的 JSON 请求选项（`method`、`body`、`charset`、`headers`）。支持 GET / POST。
- 规则写法：
  - CSS 选择器：`@css:`、`@@` 或裸 CSS，并支持 jsoup 常用扩展伪类 `:eq`、`:lt`、`:gt`、`:contains`、`:containsOwn`、`:has`、`:nth-child(An+B)` 等；
  - 默认（jsoup Default）写法：`class.xxx`、`id.xxx`、`tag.xxx`、`text.xxx`、`children`，以及 `@text`、`@html`、`@href`、`@src`、`@attr(...)` 等取值和索引 / 切片；
  - JSONPath：`@json:` 或 `$...`，支持 `$.a.b`、`[*]`、`..`、切片、并集和简单 `[?(@.field == value)]` 过滤；
  - 正则：`##正则##替换##` 清理、独立 `##正则##替换###` 取第一个匹配、`:正则` AllInOne 列表；
  - 组合：`||`、`&&`、`%%`、`@@`；
  - 翻页：目录 `nextTocUrl`、正文 `nextContentUrl`（最多多次，自动防循环）。
- 字符编码：优先使用书源指定的 `charset`，其次读取响应头与 HTML `<meta charset>`，支持 UTF-8、GBK / GB2312 / GB18030 和 Big5。
- 暂不支持：JavaScript 规则（`@js:`、`<js>`）、XPath（`@xpath:`、`//`）、WebView / 登录 / 发现页，以及 `@get` / `@put` 变量规则。搜索链接或关键规则用到这些能力时，对应书源会在搜索结果里单独报错并说明原因。

书源列表保存在应用数据目录的 `book_sources.json`（与书架 `bookshelf.json` 同目录）。

## 运行

```bash
flutter pub get
flutter run -d macos
```

### macOS 安装说明（没有苹果开发者账号）

如果你是从 GitHub Releases 下载未签名的 macOS 应用，系统第一次打开时大概率会拦截。

可以在终端里去掉隔离属性：

```bash
xattr -dr com.apple.quarantine /Applications/cheatreader.app
```

如果你的 app 不在 `/Applications`，把后面的路径替换成你自己的实际位置即可。

### Windows

```bash
flutter config --enable-windows-desktop
flutter run -d windows
```

### Linux

```bash
flutter config --enable-linux-desktop
flutter run -d linux
```

如果之前保存的悬浮窗口状态变得很难找到，可以只重置显示相关设置，
不会清空书架：

```bash
cheatreader --reset-display
```

## 桌面依赖

### Windows

- 已启用 Windows desktop 的 Flutter
- 安装了 Desktop development with C++ 的 Visual Studio

### Linux

- 已启用 Linux desktop 的 Flutter
- `clang`、`cmake`、`ninja-build`、`pkg-config`
- Flutter 桌面 GTK 相关开发包

Ubuntu / Debian 常见安装方式：

```bash
sudo apt-get update
sudo apt-get install clang cmake ninja-build pkg-config libgtk-3-dev liblzma-dev libkeybinder-3.0-dev
```

发布的 Debian 包还依赖 `libayatana-appindicator3-1` 提供系统托盘，依赖
`libkeybinder-3.0-0` 在 X11 下提供全局快捷键。请使用 APT 安装发布包，以便
自动解析依赖：

```bash
sudo apt install ./cheatreader-v0.1.29-linux-amd64.deb
```

Ubuntu 20.04 的 `libayatana-appindicator3-1` 位于 `universe` 仓库。如果 APT
提示找不到该依赖，请先修复软件包状态并启用仓库：

```bash
sudo add-apt-repository universe
sudo apt update
sudo apt --fix-broken install
sudo apt install libayatana-appindicator3-1
sudo apt install ./cheatreader-v0.1.29-linux-amd64.deb
```

Linux 全局老板键目前支持 X11。Wayland 通常不允许应用任意注册全局快捷键，
因此 Wayland 下快捷键仍可在 CheatReader 聚焦时使用，窗口隐藏后可从托盘恢复。

## 校验

```bash
flutter test
flutter analyze
```

也可以直接验证桌面构建：

```bash
flutter build windows
flutter build linux
```

## Todo

- [x] 在应用内补上“关于应用”，显示版本号并提供 bug 反馈入口
- [ ] 优化书架体验，包括更好的整理方式和导入书籍恢复能力
- [x] 增加更多阅读控制项，比如行距、阅读宽度、快捷键、老板键
- [x] 提供更多电子书格式支持，比如 docx / pdf
- [x] 支持导入 Legado 书源、在线搜书与抓取章节 / 整本
- [ ] 继续提升 `epub`、`html` 和特殊编码文本的导入稳定性
- [ ] 支持自定义字体
- [ ] 伪装成输入法

## Release

仓库已经配置了 GitHub Actions 自动桌面发版：

- 推送 `v0.1.0` 这种 tag
- 自动执行 analyze 和 test
- 自动构建 macOS / Windows / Linux `amd64` / Linux `arm64` 四类产物
- 自动上传到 GitHub Release

也可以在 Actions 页面手动触发，并指定 tag 名称。

## 许可证

本仓库采用 [CheatReader Non-Commercial License](./LICENSE)。
你可以基于个人学习、研究、交流等非商业目的使用、阅读、修改和分发本代码。
未经著作权人事先书面许可，禁止将本项目或其衍生版本用于商业用途、售卖、付费分发、再授权，或用于直接或间接获取收益。

## 项目方向

CheatReader 是一个带有明确取舍的项目：

- 尽量少的界面元素
- 更像桌面悬浮工具，而不是重书库管理器
- 优先做“文本提取后轻量阅读”，而不是复杂原样排版还原

这样它才足够轻、足够快，也足够适合长期挂在桌面边缘。

# PickVia

<!-- Generated language navigation -->
[English](../../README.md) · **简体中文** · [繁體中文](README.zh-Hant.md) · [日本語](README.ja.md) · [한국어](README.ko.md) · [Español](README.es.md) · [Français](README.fr.md) · [Deutsch](README.de.md) · [Português (Brasil)](README.pt-BR.md) · [Русский](README.ru.md) · [العربية](README.ar.md) · [हिन्दी](README.hi.md)
<!-- End language navigation -->

<p align="center"><img src="../../Support/Icons/PickViaArtwork.png" alt="PickVia 应用图标" width="128"></p>

PickVia 帮助你在 macOS 上为每个网页链接、邮件链接或文件选择合适的应用。

PickVia v2.0.0 已通过 Apple Developer ID 签名与公证，提供单图标双击自动安装 DMG、内置 Sparkle 2 签名更新、焕新的原生 macOS 界面、重构的文件路由、实验性 Safari 配置文件支持以及 12 种同步语言。截图展示英文界面。

在 macOS 26 及更高版本中，Liquid Glass 默认开启，也可在“通用 → 行为”中随时切换回经典材质与描边按钮。macOS 14–15 使用经典外观。设置运行在独立的 `PickViaSettings` 辅助进程中，使后台常驻内存与 CPU 占用保持极低。

[网站](https://kiteretsu903.github.io/pick-via/) · [公开版本](https://github.com/kiteretsu903/pick-via/releases) · [v2.0.0 版本说明](../../docs/releases/v2.0.0.md)

## 语言

PickVia 在应用、网站与 README 中完整支持 12 种语言，包括对阿拉伯语从右到左（RTL）布局的支持。

## 下载

[下载 PickVia v2.0.0](https://github.com/kiteretsu903/pick-via/releases/download/v2.0.0/PickVia-v2.0.0.dmg) · [全部版本](https://github.com/kiteretsu903/pick-via/releases)

PickVia 需要运行 macOS 14 Sonoma 或更高版本的 Apple Silicon Mac。

## 安装

1. 打开 `PickVia-v2.0.0.dmg`，双击 **PickVia** 即可自动安装到 **应用程序** 并启动。
2. 跟随 3 步入门引导将 PickVia 设为 HTTP/HTTPS 默认处理程序并扫描已安装的浏览器。
3. 邮件设置、实验性 Safari 配置文件与文件路由均为可选项，随时可在设置中配置。

PickVia v2.0.0 已通过 Apple Developer ID 签名与公证，可直接打开，无需任何 Gatekeeper 隔离绕过步骤。

## 网页链接与简单规则

选择已启用的浏览器、发现的配置文件或受支持的隐私模式。在“浏览器”设置中，可通过按浏览器总开关、折叠已停用分区以及拖拽或箭头按钮排序来保持列表整洁。仅在需要时通过向导式 **文件和文件夹** 悬浮提示（已适配 macOS 27.3+）授予配置文件访问权限，之后也可随时撤销。

你可以每次都询问，或者指定一个常用目的地，再按域名、路径、来源应用或修饰键添加有序例外规则，第一条匹配的规则生效。**测试链接** 会在本地说明匹配结果，不会打开应用，也不会发起网络请求。

支持鼠标、方向键、数字键或自定义单键快捷键、Return 与 Escape。选择器打开时保持中立键盘选中状态，你也可以复制原始网页链接。

`pickvia://open?url=…` 会套用已保存规则；`pickvia://choose?url=…` 会针对该次请求弹出选择器。请将目标地址百分号编码为单个查询参数值。剪贴板打开支持明确的 HTTP/HTTPS 链接，普通网页接力（Handoff）同样可用。

<p align="center"><img src="../../docs/screenshots/pickvia-browser-chooser-backdrop@2x.png" alt="使用虚构浏览器配置文件展示的 PickVia 浏览器选择器" width="900"></p>

## 浏览器支持

| 浏览器系列 | 普通打开 | 配置文件与隐私模式 |
| --- | --- | --- |
| Safari 与 Safari Technology Preview | 支持 | 普通链接；实验性 Safari 配置文件（可选开启） |
| DuckDuckGo | 支持 | 在兼容的非沙盒版本上支持托管隐私环境 |
| Chrome/Chromium、Edge、Brave 与 Vivaldi 各版本 | 支持 | 发现的配置文件与受支持的隐私组合 |
| Firefox 各版本 | 支持 | 发现的配置文件与受支持的隐私组合 |
| Opera、Arc 与 Orion | 支持 | 普通应用级链接 |

DuckDuckGo 隐私模式使用独立的一次性状态。PickVia 将其与常规数据隔离，并在浏览器进程退出后清理自有状态，即使 PickVia 随后重启也会自动恢复清理。隐私模式启动失败时会留在当前请求中，不会悄悄改用普通窗口打开。

实验性 Safari 配置文件路由可在“浏览器”设置中按需开启。由于 Safari 未提供公开的配置文件 API，PickVia 会先展示清晰的隐私说明，并引导你在 macOS 27.3+ 的 **系统与 App 保护覆盖**（或在更早 macOS 版本的 **辅助功能**）中授予限定范围的权限。不支持 Safari 无痕浏览自动化。

## 邮件与网页邮箱

在已安装的 `mailto:` 应用中进行选择。选择器默认隐藏收件人、主题与正文内容。邮件目标选择的是应用本身，而不是该应用内的某个账号或发件身份。

PickVia 还内置 Gmail、工作或学校版 Outlook、Outlook.com 与 Fastmail 目标，可在指定浏览器或配置文件中打开。支持范围受限于各服务商能正确填入的字段；包含抄送/密送的 Outlook 链接需要改选其他目标。发送前请检查草稿内容，草稿 URL 可能会出现在目标浏览器的历史记录中。

<p align="center"><img src="../../docs/screenshots/pickvia-mail-chooser-backdrop@2x.png" alt="使用虚构邮件数据展示的 PickVia 邮件选择器" width="900"></p>

## 按文件格式选择应用

在全新设计的双栏 **文件** 设置中，添加文件扩展名或常见内容类型，并在 **快速选择** 与 **自定义** 两种路由模式之间切换。系统会自动预填默认应用，批量 **全部设为** 可快速对齐多种文件类型。你可以设置应用顺序与单键快捷键，并决定每次询问还是直接用某个默认应用打开。扩展名匹配优先于通用内容类型。

在访达中使用 **打开方式 → PickVia**，或将 PickVia 设为已配置类型的默认处理应用。PickVia 会将原始文件原封不动地交给所选应用。取消操作不会发送任何内容；若文件或应用不可用，可选择恢复或取消。

<p align="center"><img src="../../docs/screenshots/pickvia-files-settings@2x.png" alt="展示快速选择与自定义路由模式的 PickVia 文件设置" width="780"></p>

## 更新

PickVia 使用 Sparkle 2（`2.11.0`）并通过 Ed25519 签名验证检查托管在 GitHub Pages 上的静态 `appcast.xml` 源。自动更新检查零遥测，不发送任何个人、链接、使用或设备数据，且随时可在 **关于** 设置中关闭。你也可以通过 **检查更新** 手动检查。

## 隐私

- 所有路由都在本地完成。PickVia 不保留打开过的链接、邮件内容或文件的历史记录。
- 设置与配置文件访问授权仅保存在当前 Mac 上。配置文件发现仅读取识别配置文件所需的元数据，不读取浏览历史、Cookie、已保存密码或网页内容。
- 选中的链接与文件会直接交给所选应用。网页邮箱由目标浏览器与服务商处理。
- 可选的自动或手动更新检查仅从 GitHub Pages 获取静态 `appcast.xml`，并以内联方式显示版本说明。无账号、无广告、无追踪、零遥测。

不再需要时，可在“浏览器”设置中移除配置文件授权。详见[隐私政策](https://kiteretsu903.github.io/pick-via/privacy.html)。

## 本地构建

配合 `scripts/build-app.sh` 使用 `PICKVIA_SIGNING_IDENTITY` 或被 Git 忽略的 `.signing-identity` 指纹文件。本地 Apple Development 或 ad-hoc 构建与经过 Developer ID 签名和公证的公开下载版本相互独立。

## 许可证

MIT。见 [LICENSE](../../LICENSE)。

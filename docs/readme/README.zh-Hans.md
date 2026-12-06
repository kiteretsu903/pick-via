# PickVia

<!-- Generated language navigation -->
[English](../../README.md) · **简体中文** · [繁體中文](README.zh-Hant.md) · [日本語](README.ja.md) · [한국어](README.ko.md) · [Español](README.es.md) · [Français](README.fr.md) · [Deutsch](README.de.md) · [Português (Brasil)](README.pt-BR.md) · [Русский](README.ru.md) · [العربية](README.ar.md) · [हिन्दी](README.hi.md)
<!-- End language navigation -->

<p align="center"><img src="../../Support/Icons/PickViaArtwork.png" alt="PickVia应用图标" width="128"></p>

PickVia帮助你为网页链接、邮件链接和文件选择合适的App。

**功能收敛后的下一版正在此分支开发。**公开下载仍是[v1.5.1](https://github.com/kiteretsu903/pick-via/releases/tag/v1.5.1)，尚未包含下文的全部改动。截图展示的是英文界面。

下一版本在 macOS 26 及以上默认启用 Liquid Glass。可在「通用」→「行为」中关闭，改用经典材质和带边框的按钮。更改立即生效；macOS 14–15 使用经典外观。

[网站](https://kiteretsu903.github.io/pick-via/) · [公开发行版](https://github.com/kiteretsu903/pick-via/releases) · [发布准备](../../docs/releases/refocus-readiness.md)

## 语言

现有应用和网站资源覆盖80种语言，包括从右到左的布局。本README提供12种语言。下一版会检查新增和保留页面的显示与操作。

## 下载

[下载当前公开发行版](https://github.com/kiteretsu903/pick-via/releases/latest)。

PickVia面向搭载Apple Silicon、运行macOS 14 Sonoma或更新系统的Mac。

## 安装

1. 打开下载的DMG，将**PickVia**拖入**应用程序**。
2. 打开PickVia，按欢迎流程将其设为HTTP/HTTPS链接处理程序。
3. 邮件设置可以跳过。

下一版还支持在Finder的**打开方式**菜单中为文件选择PickVia；当前公开下载的版本不包含这项新增功能。

当前v1.5.1下载使用Apple Development证书签名，未经公证。如果macOS阻止打开，请先查看发行版页面，仅在信任来源时使用系统的**隐私与安全性→仍要打开**控制。下一版尚未成为经过公证的公开发行版。

## 网页链接与简单规则

选择已启用的浏览器、已发现的个人资料或支持的Private模式。在浏览器设置中启用、隐藏、重命名和排序目标。需要个人资料时再授予访问权限，之后也可以撤销。

可以每次询问，也可以选择常用目标，并按域名、路径、来源App或修饰键添加有序例外。第一条匹配的例外生效。**试用链接**会在本地说明结果，不打开App，也不发起网络请求。

支持鼠标、方向键、数字或指定的单键快捷键，以及Return和Escape。选择器打开时不预选键盘目标。你也可以复制原始网页链接。

`pickvia://open?url=…`应用已保存的规则；`pickvia://choose?url=…`为本次请求显示选择器。请将目标URL百分号编码为一个查询值。剪贴板入口接受明确的HTTP/HTTPS链接。普通网页Handoff接入继续保留。

<p align="center"><img src="../../docs/screenshots/pickvia-browser-chooser-backdrop@2x.png" alt="使用合成浏览器个人资料的PickVia浏览器选择器" width="900"></p>

## 浏览器支持

下表说明保留范围。最终原生验证记录在[发布准备](../../docs/releases/refocus-readiness.md)中，并不表示每个浏览器版本和启动状态都已通过验证。

| 浏览器家族 | 普通打开 | 个人资料与Private |
| --- | --- | --- |
| Safari与Safari Technology Preview | 保留 | 仅普通链接 |
| DuckDuckGo | 保留 | 兼容非沙盒版本上的受管Private环境 |
| Chrome/Chromium、Edge、Brave与Vivaldi各版本渠道 | 保留 | 已发现的个人资料及支持的Private组合 |
| Firefox各版本渠道 | 保留 | 已发现的个人资料及支持的Private组合 |
| Opera、Arc与Orion | 保留 | 普通App级链接 |

DuckDuckGo Private使用独立、用后清理的状态。PickVia将其与普通数据分开，在浏览器进程退出后清理属于自己的状态，并支持后续重启PickVia时恢复清理。Private启动失败时保留当前请求，不会静默打开普通窗口。

下一版将移除Safari个人资料／Private自动化和Safari Web Apps。现有Safari个人资料目标会显示为不可用，不会静默改为普通Safari目标。请明确选择其他目标。普通Safari打开继续保留。

## 邮件与Webmail

在已安装的`mailto:`应用中选择目标。选择器默认隐藏收件人、主题和正文。邮件目标选择的是App，不是App内部的账号或身份。

下一版保留内置Gmail、工作或学校版Outlook、Outlook.com和Fastmail目标，可使用指定浏览器／个人资料打开。支持范围仅限各服务能正确填入草稿的字段；带Cc/Bcc的Outlook链接需要其他目标。发送前请检查草稿。草稿URL可能出现在接收浏览器的历史中。

<p align="center"><img src="../../docs/screenshots/pickvia-mail-chooser-backdrop@2x.png" alt="使用合成邮件数据的PickVia邮件选择器" width="900"></p>

## 按文件格式选择App

在**文件**设置中添加扩展名或常见内容类型，并选择为其提供的App。设置顺序和单键快捷键，再选择每次询问或默认使用一个App。扩展名匹配优先于一般内容类型。

在Finder中使用**打开方式→PickVia**。PickVia会将原始文件交给所选App。取消时不发送；文件或App不可用时，可以选择恢复或取消。保存的格式设置在重启后继续生效。

保存这些设置不会更改Finder的默认关联。你可以通过Finder明确更改关联。文件夹、父文件夹操作、打印、可执行文件专属处理和复杂文件规则不在下一版范围内。

## 隐私

- 路由在本地完成。PickVia不保留已打开链接、邮件内容或文件的历史。
- 设置和个人资料访问授权保留在这台Mac上。个人资料发现只读取识别个人资料所需的元数据，不读取浏览历史、Cookie、保存的密码或页面内容。
- 所选链接和文件交给你选择的App。Webmail由接收浏览器和服务提供商处理。
- 手动检查更新会联系GitHub。启动时不请求更新，也没有账号、广告或遥测。

不再需要时，可在浏览器设置中撤销个人资料授权。请参阅[隐私政策](https://kiteretsu903.github.io/pick-via/privacy.html)，包括其中的下一版说明。

## 本地构建

为`scripts/build-app.sh`设置`PICKVIA_SIGNING_IDENTITY`，或使用已忽略的`.signing-identity`指纹文件。本地Apple Development或ad-hoc构建与经过公证的公开下载不同。剩余发布检查和外部签名要求记录在[发布准备](../../docs/releases/refocus-readiness.md)中。

## 许可证

MIT。请参阅[LICENSE](../../LICENSE)。

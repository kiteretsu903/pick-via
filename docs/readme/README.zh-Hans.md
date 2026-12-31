# PickVia

<!-- Generated language navigation -->
[English](../../README.md) | **简体中文** | [繁體中文](README.zh-Hant.md) | [日本語](README.ja.md) | [한국어](README.ko.md) | [Español](README.es.md) | [Français](README.fr.md) | [Deutsch](README.de.md) | [Português (Brasil)](README.pt-BR.md) | [Русский](README.ru.md) | [العربية](README.ar.md) | [हिन्दी](README.hi.md)
<!-- End language navigation -->

<p align="center">
  <img src="../../Support/Icons/PickViaArtwork.png" width="96" alt="PickVia 应用图标">
</p>

<p align="center"><strong>PickVia</strong> 是一款免费、开源的 macOS 应用，可将网页链接、邮件链接与文件路由到你选择的浏览器、个人资料、邮件应用或编辑器。</p>

<p align="center">
  <a href="https://github.com/kiteretsu903/pick-via/releases/download/v2.0.3/PickVia-v2.0.3.dmg"><strong>下载 v2.0.3</strong></a>
  &nbsp;&nbsp;&nbsp;
  <a href="https://kiteretsu903.github.io/pick-via/">网站</a>
  &nbsp;&nbsp;&nbsp;
  <a href="https://kiteretsu903.github.io/pick-via/features.html">全部功能</a>
  &nbsp;&nbsp;&nbsp;
  <a href="https://github.com/kiteretsu903/pick-via/releases">发布版本</a>
</p>

<p align="center">
  <picture><source media="(prefers-color-scheme: dark)" srcset="../../site/assets/screenshots/zh-Hans/browser-chooser-dark.webp"><img src="../../site/assets/screenshots/zh-Hans/browser-chooser.webp" alt="展示 Chrome、Firefox、Brave 个人资料、隐私模式、Safari 与单键快捷键的 PickVia 浏览器选择器" width="900"></picture>
</p>

使用鼠标、方向键或单键快捷键选择浏览器、个人资料或隐私窗口。

## 功能特性

<table>
  <tr>
    <td width="50%" valign="top">
      <picture><source media="(prefers-color-scheme: dark)" srcset="../../site/assets/screenshots/zh-Hans/rules-settings-dark.webp"><img src="../../site/assets/screenshots/zh-Hans/rules-settings.webp" alt="展示域名例外规则与试用链接预览的 PickVia 分流与测试窗口"></picture>
      <br><strong>规则与个人资料</strong><br>
      设定常用浏览器，并按域名、路径、来源应用或修饰键添加有序例外规则。使用<strong>试用链接</strong>在本地测试规则，或通过 <code>pickvia://</code> 触发路由。
    </td>
    <td width="50%" valign="top">
      <picture><source media="(prefers-color-scheme: dark)" srcset="../../site/assets/screenshots/zh-Hans/mail-chooser-dark.webp"><img src="../../site/assets/screenshots/zh-Hans/mail-chooser.webp" alt="展示 Apple 邮件、Microsoft Outlook 与 Thunderbird 的 PickVia 邮件选择器"></picture>
      <br><strong>邮件与网页邮箱</strong><br>
      用已安装的邮件应用打开 <code>mailto:</code> 链接，或在任意浏览器个人资料中打开 Gmail、Outlook 与 Fastmail。收件人、主题与正文内容默认隐藏。
    </td>
  </tr>
  <tr>
    <td valign="top">
      <picture><source media="(prefers-color-scheme: dark)" srcset="../../site/assets/screenshots/zh-Hans/files-settings-dark.webp"><img src="../../site/assets/screenshots/zh-Hans/files-settings.webp" alt="展示按扩展名默认设置、选择器应用、快捷键与排序的 PickVia 文件设置"></picture>
      <br><strong>文件</strong><br>
      按文件扩展名或内容类型设定默认应用或每次询问，也可在访达中通过<strong>打开方式</strong>启动。原始文件会原封不动地传递。
    </td>
    <td valign="top">
      <picture><source media="(prefers-color-scheme: dark)" srcset="../../site/assets/screenshots/zh-Hans/settings-dark.webp"><img src="../../site/assets/screenshots/zh-Hans/settings.webp" alt="展示主开关、个人资料、隐私模式与分流与测试的 PickVia 浏览器设置"></picture>
      <br><strong>浏览器设置</strong><br>
      在一个原生设置窗口中开关浏览器、发现个人资料、调整目标顺序并指定单键快捷键。
    </td>
  </tr>
</table>

## 浏览器支持

| 浏览器系列 | 普通打开 | 个人资料与隐私模式 |
| --- | --- | --- |
| Safari 与 Safari Technology Preview | 支持 | 普通链接；实验性 Safari 个人资料（可选开启） |
| DuckDuckGo | 支持 | 在兼容的非沙盒版本上支持托管隐私环境 |
| Chrome/Chromium、Edge、Brave 与 Vivaldi 各版本 | 支持 | 发现的个人资料与受支持的隐私组合 |
| Firefox 各版本 | 支持 | 发现的个人资料与受支持的隐私组合 |
| Opera、Arc 与 Orion | 支持 | 普通应用级链接 |

实验性 Safari 个人资料可在“浏览器”设置中按需开启（不支持 Safari 隐私窗口）。DuckDuckGo 隐私模式使用隔离的一次性状态，退出后由 PickVia 自动清理。

## 安装

需要配备 Apple Silicon 并运行 macOS 14 Sonoma 或更高版本的 Mac。macOS 26 及更高版本采用液态玻璃外观，并可在设置中切换经典外观。

打开 [PickVia-v2.0.3.dmg](https://github.com/kiteretsu903/pick-via/releases/download/v2.0.3/PickVia-v2.0.3.dmg)，双击 **PickVia** 将其安装到“应用程序”并启动。

所有路由都在本地完成且零遥测；个人资料发现仅读取本地元数据（绝不读取浏览历史、Cookie 或密码）；可选的 Sparkle 2 更新采用 Ed25519 签名验证。

## 本地构建

```sh
PICKVIA_SIGNING_IDENTITY="<certificate-sha1>" zsh scripts/build-app.sh
```

请设置 `PICKVIA_SIGNING_IDENTITY`，或将证书 SHA-1 写入被 Git 忽略的 `.signing-identity` 文件。本地 Apple Development 或 ad-hoc 构建与经过 Developer ID 签名和公证的公开下载版本相互独立。

---

[全部功能](https://kiteretsu903.github.io/pick-via/features.html) &nbsp;&nbsp; [更新日志](https://kiteretsu903.github.io/pick-via/changelog.html) &nbsp;&nbsp; [隐私政策](https://kiteretsu903.github.io/pick-via/privacy.html) &nbsp;&nbsp; [MIT 许可证](../../LICENSE)

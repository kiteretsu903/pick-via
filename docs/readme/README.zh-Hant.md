# PickVia

<!-- Generated language navigation -->
[English](../../README.md) | [简体中文](README.zh-Hans.md) | **繁體中文** | [日本語](README.ja.md) | [한국어](README.ko.md) | [Español](README.es.md) | [Français](README.fr.md) | [Deutsch](README.de.md) | [Português (Brasil)](README.pt-BR.md) | [Русский](README.ru.md) | [العربية](README.ar.md) | [हिन्दी](README.hi.md)
<!-- End language navigation -->

<p align="center">
  <img src="../../Support/Icons/PickViaArtwork.png" width="96" alt="PickVia App 圖示">
</p>

<p align="center"><strong>PickVia</strong> 是一款免費、開源的 macOS App，可將網頁連結、電子郵件連結與檔案路由至你指定的瀏覽器、設定檔、郵件 App 或編輯器。</p>

<p align="center">
  <a href="https://github.com/kiteretsu903/pick-via/releases/download/v2.0.3/PickVia-v2.0.3.dmg"><strong>下載 v2.0.3</strong></a>
  &nbsp;&nbsp;&nbsp;
  <a href="https://kiteretsu903.github.io/pick-via/">網站</a>
  &nbsp;&nbsp;&nbsp;
  <a href="https://kiteretsu903.github.io/pick-via/features.html">所有功能</a>
  &nbsp;&nbsp;&nbsp;
  <a href="https://github.com/kiteretsu903/pick-via/releases">發佈版本</a>
</p>

<p align="center">
  <picture><source media="(prefers-color-scheme: dark)" srcset="../../site/assets/screenshots/zh-Hant/browser-chooser-dark.webp"><img src="../../site/assets/screenshots/zh-Hant/browser-chooser.webp" alt="顯示 Chrome、Firefox、Brave 設定檔、私密模式、Safari 與單鍵快速鍵的 PickVia 瀏覽器選擇器" width="900"></picture>
</p>

使用滑鼠、方向鍵或單鍵快速鍵選擇瀏覽器、設定檔或私密視窗。

## 功能特色

<table>
  <tr>
    <td width="50%" valign="top">
      <picture><source media="(prefers-color-scheme: dark)" srcset="../../site/assets/screenshots/zh-Hant/rules-settings-dark.webp"><img src="../../site/assets/screenshots/zh-Hant/rules-settings.webp" alt="顯示網域例外規則與試用連結預覽的 PickVia 分流與測試視窗"></picture>
      <br><strong>規則與設定檔</strong><br>
      指定常用瀏覽器，並依網域、路徑、來源 App 或修飾鍵新增有序例外規則。透過<strong>試用連結</strong>在本機測試規則，或以 <code>pickvia://</code> 觸發路由。
    </td>
    <td width="50%" valign="top">
      <picture><source media="(prefers-color-scheme: dark)" srcset="../../site/assets/screenshots/zh-Hant/mail-chooser-dark.webp"><img src="../../site/assets/screenshots/zh-Hant/mail-chooser.webp" alt="顯示 Apple 郵件、Microsoft Outlook 與 Thunderbird 的 PickVia 郵件選擇器"></picture>
      <br><strong>郵件與網頁郵件</strong><br>
      以已安裝的郵件 App 開啟 <code>mailto:</code> 連結，或在任意瀏覽器設定檔中開啟 Gmail、Outlook 與 Fastmail。收件人、主旨與郵件內容預設隱藏。
    </td>
  </tr>
  <tr>
    <td valign="top">
      <picture><source media="(prefers-color-scheme: dark)" srcset="../../site/assets/screenshots/zh-Hant/files-settings-dark.webp"><img src="../../site/assets/screenshots/zh-Hant/files-settings.webp" alt="顯示各副檔名預設設定、選擇器 App、快速鍵與排序的 PickVia 檔案設定"></picture>
      <br><strong>檔案</strong><br>
      依副檔名或內容類型指定預設 App 或每次詢問，也可從 Finder 以<strong>打開檔案的應用程式</strong>開啟。檔案會原樣傳遞。
    </td>
    <td valign="top">
      <picture><source media="(prefers-color-scheme: dark)" srcset="../../site/assets/screenshots/zh-Hant/settings-dark.webp"><img src="../../site/assets/screenshots/zh-Hant/settings.webp" alt="顯示主開關、設定檔、私密模式與分流與測試的 PickVia 瀏覽器設定"></picture>
      <br><strong>瀏覽器設定</strong><br>
      在單一原生設定視窗中開關瀏覽器、探索設定檔、調整目標順序並指派單鍵快速鍵。
    </td>
  </tr>
</table>

## 瀏覽器支援

| 瀏覽器系列 | 一般開啟 | 設定檔與私密模式 |
| --- | --- | --- |
| Safari 與 Safari Technology Preview | 支援 | 一般連結；實驗性 Safari 設定檔（選用開啟） |
| DuckDuckGo | 支援 | 於相容的非沙盒版本提供受管理的私密環境 |
| Chrome/Chromium、Edge、Brave 與 Vivaldi 各版本 | 支援 | 偵測到的設定檔與支援的私密組合 |
| Firefox 各版本 | 支援 | 偵測到的設定檔與支援的私密組合 |
| Opera、Arc 與 Orion | 支援 | 一般 App 層級連結 |

實驗性 Safari 設定檔可在「瀏覽器」設定中選用開啟（不支援 Safari 私密視窗）。DuckDuckGo 私密模式使用隔離的一次性狀態，並在退出後由 PickVia 自動清理。

## 安裝

需要搭載 Apple Silicon 並執行 macOS 14 Sonoma 或更新版本的 Mac。macOS 26 或更新版本採用液態玻璃外觀，並可在設定中切換經典外觀。

開啟 [PickVia-v2.0.3.dmg](https://github.com/kiteretsu903/pick-via/releases/download/v2.0.3/PickVia-v2.0.3.dmg) 並雙擊 **PickVia**，即可安裝到「應用程式」並啟動。

路由皆在本機完成且零遙測，設定檔探索僅讀取本機中繼資料（絕不讀取瀏覽紀錄、Cookie 或密碼），選用的 Sparkle 2 更新則採用 Ed25519 簽章驗證。

## 本機建置

```sh
PICKVIA_SIGNING_IDENTITY="<certificate-sha1>" zsh scripts/build-app.sh
```

設定 `PICKVIA_SIGNING_IDENTITY`，或將憑證 SHA-1 寫入 Git 忽略的 `.signing-identity` 檔案。本機 Apple Development 或 ad-hoc 建置與經 Developer ID 簽署並公證的公開下載版本不同。

---

[所有功能](https://kiteretsu903.github.io/pick-via/features.html) &nbsp;&nbsp; [變更紀錄](https://kiteretsu903.github.io/pick-via/changelog.html) &nbsp;&nbsp; [隱私權政策](https://kiteretsu903.github.io/pick-via/privacy.html) &nbsp;&nbsp; [MIT 授權條款](../../LICENSE)

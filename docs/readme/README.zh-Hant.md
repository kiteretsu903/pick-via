# PickVia

<!-- Generated language navigation -->
[English](../../README.md) · [简体中文](README.zh-Hans.md) · **繁體中文** · [日本語](README.ja.md) · [한국어](README.ko.md) · [Español](README.es.md) · [Français](README.fr.md) · [Deutsch](README.de.md) · [Português (Brasil)](README.pt-BR.md) · [Русский](README.ru.md) · [العربية](README.ar.md) · [हिन्दी](README.hi.md)
<!-- End language navigation -->

<p align="center"><img src="../../Support/Icons/PickViaArtwork.png" alt="PickVia App 圖示" width="128"></p>

PickVia 協助你在 macOS 上為每個網頁連結、郵件連結或檔案選擇合適的 App。

PickVia v2.0.0 已通過 Apple Developer ID 簽署與公證，提供單圖示雙擊自動安裝 DMG、內建 Sparkle 2 簽署更新、重新設計的原生 macOS 介面、重構的檔案路由、實驗性 Safari 個人檔案支援與 12 種同步語言。螢幕截圖顯示英文介面。

在 macOS 26 或更新版本中，Liquid Glass 預設開啟，隨時可在「一般 → 行為」切換回經典材質與邊框按鈕。macOS 14–15 使用經典外觀。設定介面執行於獨立的 `PickViaSettings` 輔助程序，讓背景常駐記憶體與 CPU 佔用維持極低水準。

[網站](https://kiteretsu903.github.io/pick-via/) · [公開版本](https://github.com/kiteretsu903/pick-via/releases) · [v2.0.0 版本說明](../../docs/releases/v2.0.0.md)

## 語言

PickVia 在 App、網站與 README 中完整涵蓋 12 種語言，包含對阿拉伯文由右至左（RTL）版面的支援。

## 下載

[下載 PickVia v2.0.0](https://github.com/kiteretsu903/pick-via/releases/download/v2.0.0/PickVia-v2.0.0.dmg) · [所有版本](https://github.com/kiteretsu903/pick-via/releases)

PickVia 需要執行 macOS 14 Sonoma 或更新版本的 Apple Silicon Mac。

## 安裝

1. 開啟 `PickVia-v2.0.0.dmg`，雙擊 **PickVia** 即可自動安裝至 **應用程式** 並啟動。
2. 跟隨 3 步驟導覽，將 PickVia 設為 HTTP/HTTPS 預設處理程式並探索已安裝的瀏覽器。
3. 郵件設定、實驗性 Safari 個人檔案與檔案路由皆為選用項目，可隨時於設定中調整。

PickVia v2.0.0 已由 Apple Developer ID 簽署並通過公證，可直接開啟，不需任何 Gatekeeper 隔離繞過步驟。

## 網頁連結與簡單規則

選擇已啟用的瀏覽器、偵測到的個人檔案或支援的私密模式。在「瀏覽器」設定中，可使用依瀏覽器總開關、折疊已停用區段，以及拖曳或箭頭重新排序來保持清單整潔。僅在需要時透過引導式 **檔案和檔案夾** 懸浮提示（已針對 macOS 27.3+ 更新）授予個人檔案存取權，日後也可隨時移除。

你可以每次都詢問，或指定常用目的地，再依網域、路徑、來源 App 或修飾鍵新增有序例外規則，以第一條符合的規則為準。**測試連結** 會在本地說明比對結果，不會開啟任何 App 或發出網路請求。

支援滑鼠、方向鍵、數字鍵或指定單鍵快速鍵、Return 與 Escape。選擇器啟動時採中立鍵盤選取狀態，你也可以複製原始網頁連結。

`pickvia://open?url=…` 會套用已儲存規則；`pickvia://choose?url=…` 則針對該次請求顯示選擇器。請將目的地網址以百分比編碼為單一查詢值。剪貼簿開啟接受明確的 HTTP/HTTPS 連結，一般網頁接力（Handoff）也持續支援。

<p align="center"><img src="../../docs/screenshots/pickvia-browser-chooser-backdrop@2x.png" alt="使用虛構瀏覽器個人檔案的 PickVia 瀏覽器選擇器" width="900"></p>

## 瀏覽器支援

| 瀏覽器系列 | 一般開啟 | 個人檔案與私密模式 |
| --- | --- | --- |
| Safari 與 Safari Technology Preview | 支援 | 一般連結；實驗性 Safari 個人檔案（選用開啟） |
| DuckDuckGo | 支援 | 於相容的非沙盒版本提供受管理的私密環境 |
| Chrome/Chromium、Edge、Brave 與 Vivaldi 各版本 | 支援 | 偵測到的個人檔案與支援的私密組合 |
| Firefox 各版本 | 支援 | 偵測到的個人檔案與支援的私密組合 |
| Opera、Arc 與 Orion | 支援 | 一般 App 層級連結 |

DuckDuckGo 私密模式使用獨立的一次性狀態。PickVia 會將其與一般資料隔離，並在瀏覽器程序結束後清理所屬狀態，即使 PickVia 稍後重新啟動也能復原清理。私密啟動失敗時會停留在目前請求，不會默默改以一般視窗開啟。

實驗性 Safari 個人檔案路由可在「瀏覽器」設定中選擇啟用。由於 Safari 沒有公開的個人檔案 API，PickVia 會事先顯示隱私說明，並引導你在 macOS 27.3+ 的 **系統與 App 保護覆寫**（或較早 macOS 版本的 **輔助使用**）中授予範圍權限。不支援 Safari 私密瀏覽自動化。

## 郵件與網頁郵件

從已安裝的 `mailto:` 應用程式中選擇。選擇器預設隱藏收件人、主旨與郵件內容。郵件目標選擇的是應用程式，而非該應用程式內的特定帳號或寄件身份。

PickVia 也內建 Gmail、工作或學校版 Outlook、Outlook.com 與 Fastmail 目的地，可在指定的瀏覽器或個人檔案中開啟。支援範圍取決於各服務商可正確帶入的欄位；含副本或密件副本的 Outlook 連結需改選其他目標。寄出前請先確認草稿內容，草稿 URL 可能會出現在目標瀏覽器的瀏覽紀錄中。

<p align="center"><img src="../../docs/screenshots/pickvia-mail-chooser-backdrop@2x.png" alt="使用虛構郵件資料的 PickVia 郵件選擇器" width="900"></p>

## 依檔案格式選擇 App

在重新設計的雙欄 **檔案** 設定中，新增副檔名或常見內容類型，並在 **快速選擇** 與 **自訂** 路由模式之間選擇。系統會自動預填預設 App，批次 **全部設為** 可快速對齊多種檔案類型。你可以調整 App 順序與單鍵快速鍵，再決定每次詢問或一律使用特定預設 App。副檔名比對優先於一般內容類型。

從 Finder 使用 **打開檔案的應用程式 → PickVia**，或將 PickVia 設為已設定類型的預設處理程式。PickVia 會將原始檔案原樣傳遞給所選 App。取消不會傳送任何項目；若檔案或 App 無法使用，會讓你選擇復原或取消。

<p align="center"><img src="../../docs/screenshots/pickvia-files-settings@2x.png" alt="顯示快速選擇與自訂路由模式的 PickVia 檔案設定" width="780"></p>

## 更新

PickVia 使用 Sparkle 2（`2.11.0`）搭配 Ed25519 簽章驗證，檢查代管於 GitHub Pages 的靜態 `appcast.xml` 資訊來源。自動更新檢查零遙測，不傳送個人、連結、使用或裝置資料，且隨時可在 **關於** 設定中關閉。你也能透過 **檢查更新** 手動檢查。

## 隱私權

- 路由皆在本機完成。PickVia 不保留已開啟連結、郵件內容或檔案的紀錄。
- 設定與個人檔案存取授權僅保存在這部 Mac 上。個人檔案探索只讀取辨識個人檔案所需的詮釋資料，不讀取瀏覽紀錄、Cookie、已儲存密碼或網頁內容。
- 選取的連結與檔案會直接交給你指定的 App。網頁郵件由接收的瀏覽器與服務商處理。
- 選用的自動或手動更新檢查僅從 GitHub Pages 擷取靜態 `appcast.xml`，並以內嵌方式顯示版本說明。無帳號、無廣告、無追蹤或遙測。

不再需要時，請在「瀏覽器」設定中移除個人檔案授權。詳見[隱私權政策](https://kiteretsu903.github.io/pick-via/privacy.html)。

## 本機建置

搭配 `scripts/build-app.sh` 使用 `PICKVIA_SIGNING_IDENTITY` 或 Git 忽略的 `.signing-identity` 指紋檔。本機 Apple Development 或 ad-hoc 建置與經 Developer ID 簽署並公證的公開下載版本不同。

## 授權條款

MIT。請參閱 [LICENSE](../../LICENSE)。

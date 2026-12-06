# PickVia

<!-- Generated language navigation -->
[English](../../README.md) · [简体中文](README.zh-Hans.md) · **繁體中文** · [日本語](README.ja.md) · [한국어](README.ko.md) · [Español](README.es.md) · [Français](README.fr.md) · [Deutsch](README.de.md) · [Português (Brasil)](README.pt-BR.md) · [Русский](README.ru.md) · [العربية](README.ar.md) · [हिन्दी](README.hi.md)
<!-- End language navigation -->

<p align="center"><img src="../../Support/Icons/PickViaArtwork.png" alt="PickVia應用程式圖示" width="128"></p>

PickVia協助你為網頁連結、郵件連結和檔案選擇合適的App。

**功能收斂後的下一版正在此分支開發。**公開下載仍是[v1.5.1](https://github.com/kiteretsu903/pick-via/releases/tag/v1.5.1)，尚未包含下文的全部變更。螢幕截圖展示的是英文介面。

下一版本在 macOS 26 及以上預設啟用 Liquid Glass。可在「一般」→「行為」中關閉，改用經典材質和有邊框的按鈕。變更立即生效；macOS 14–15 使用經典外觀。

[網站](https://kiteretsu903.github.io/pick-via/) · [公開版本](https://github.com/kiteretsu903/pick-via/releases) · [發布準備](../../docs/releases/refocus-readiness.md)

## 語言

現有應用程式與網站資源涵蓋80種語言，包括由右至左的版面配置。本README提供12種語言。下一版會檢查新增與保留頁面的顯示及操作。

## 下載

[下載目前的公開版本](https://github.com/kiteretsu903/pick-via/releases/latest)。

PickVia適用於搭載Apple Silicon、執行macOS 14 Sonoma或更新系統的Mac。

## 安裝

1. 開啟下載的DMG，將**PickVia**拖入**應用程式**。
2. 開啟PickVia，依照歡迎流程將它設為HTTP/HTTPS連結處理程式。
3. 郵件設定可以略過。

下一版也支援在Finder的**打開檔案的應用程式**選單中為檔案選擇PickVia；目前公開下載的版本不包含這項新增功能。

目前v1.5.1下載使用Apple Development憑證簽署，未經公證。如果macOS阻止開啟，請先查看版本發布頁面，僅在信任來源時使用系統的**隱私權與安全性→強制打開**控制。下一版尚未成為經過公證的公開版本。

## 網頁連結與簡單規則

選擇已啟用的瀏覽器、已探索到的設定檔或支援的Private模式。在瀏覽器設定中啟用、隱藏、重新命名及排序目標。需要設定檔時再授予存取權，之後也可以撤銷。

可以每次詢問，也可以選擇常用目標，並依網域、路徑、來源App或修飾鍵加入有序例外。第一條符合的例外生效。**試用連結**會在本機說明結果，不開啟App，也不發出網路請求。

支援滑鼠、方向鍵、數字或指定的單鍵快速鍵，以及Return和Escape。選擇器開啟時不預選鍵盤目標。你也可以複製原始網頁連結。

`pickvia://open?url=…`套用已儲存的規則；`pickvia://choose?url=…`為本次請求顯示選擇器。請將目標URL以百分比編碼為一個查詢值。剪貼簿入口接受明確的HTTP/HTTPS連結。一般網頁Handoff接入繼續保留。

<p align="center"><img src="../../docs/screenshots/pickvia-browser-chooser-backdrop@2x.png" alt="使用合成瀏覽器設定檔的PickVia瀏覽器選擇器" width="900"></p>

## 瀏覽器支援

下表說明保留範圍。最終原生驗證記錄在[發布準備](../../docs/releases/refocus-readiness.md)中，並不代表每個瀏覽器版本和啟動狀態都已通過驗證。

| 瀏覽器家族 | 一般開啟 | 設定檔與Private |
| --- | --- | --- |
| Safari與Safari Technology Preview | 保留 | 僅一般連結 |
| DuckDuckGo | 保留 | 相容非沙盒版本上的受管Private環境 |
| Chrome/Chromium、Edge、Brave與Vivaldi各發行通道 | 保留 | 已探索到的設定檔及支援的Private組合 |
| Firefox各發行通道 | 保留 | 已探索到的設定檔及支援的Private組合 |
| Opera、Arc與Orion | 保留 | 一般App層級連結 |

DuckDuckGo Private使用獨立、用後清除的狀態。PickVia將它與一般資料分開，在瀏覽器程序結束後清除屬於自己的狀態，並支援後續重新啟動PickVia時恢復清理。Private啟動失敗時保留目前請求，不會默默開啟一般視窗。

下一版將移除Safari設定檔／Private自動化與Safari Web Apps。現有Safari設定檔目標會顯示為無法使用，不會默默改為一般Safari目標。請明確選擇其他目標。一般Safari開啟繼續保留。

## 郵件與Webmail

在已安裝的`mailto:`應用程式中選擇目標。選擇器預設隱藏收件人、主旨和內文。郵件目標選擇的是App，不是App內部的帳號或身分。

下一版保留內建Gmail、工作或學校版Outlook、Outlook.com和Fastmail目標，可使用指定瀏覽器／設定檔開啟。支援範圍僅限各服務能正確填入草稿的欄位；帶有Cc/Bcc的Outlook連結需要其他目標。傳送前請檢查草稿。草稿URL可能出現在接收瀏覽器的歷史記錄中。

<p align="center"><img src="../../docs/screenshots/pickvia-mail-chooser-backdrop@2x.png" alt="使用合成郵件資料的PickVia郵件選擇器" width="900"></p>

## 依檔案格式選擇App

在**檔案**設定中加入副檔名或常見內容類型，並選擇為它提供的App。設定順序與單鍵快速鍵，再選擇每次詢問或預設使用一個App。副檔名符合條件時，優先於一般內容類型。

在Finder中使用**打開檔案的應用程式→PickVia**。PickVia會將原始檔案交給所選App。取消時不傳送；檔案或App無法使用時，可以選擇復原或取消。儲存的格式設定在重新啟動後繼續生效。

儲存這些設定不會更改Finder的預設關聯。你可以透過Finder明確更改關聯。檔案夾、上層檔案夾操作、列印、可執行檔專屬處理與複雜檔案規則不在下一版範圍內。

## 隱私權

- 路由在本機完成。PickVia不保留已開啟連結、郵件內容或檔案的歷史記錄。
- 設定與設定檔存取授權保留在這台Mac上。設定檔探索只讀取識別設定檔所需的中繼資料，不讀取瀏覽記錄、Cookie、儲存的密碼或網頁內容。
- 所選連結與檔案交給你選擇的App。Webmail由接收瀏覽器與服務提供者處理。
- 手動檢查更新會連線至GitHub。啟動時不請求更新，也沒有帳號、廣告或遙測。

不再需要時，可在瀏覽器設定中撤銷設定檔授權。請參閱[隱私權政策](https://kiteretsu903.github.io/pick-via/privacy.html)，包括其中的下一版說明。

## 本機建置

為`scripts/build-app.sh`設定`PICKVIA_SIGNING_IDENTITY`，或使用已忽略的`.signing-identity`指紋檔案。本機Apple Development或ad-hoc建置與經過公證的公開下載不同。剩餘發布檢查與外部簽署要求記錄在[發布準備](../../docs/releases/refocus-readiness.md)中。

## 授權條款

MIT。請參閱[LICENSE](../../LICENSE)。

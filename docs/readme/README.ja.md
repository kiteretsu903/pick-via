# PickVia

<!-- Generated language navigation -->
[English](../../README.md) | [简体中文](README.zh-Hans.md) | [繁體中文](README.zh-Hant.md) | **日本語** | [한국어](README.ko.md) | [Español](README.es.md) | [Français](README.fr.md) | [Deutsch](README.de.md) | [Português (Brasil)](README.pt-BR.md) | [Русский](README.ru.md) | [العربية](README.ar.md) | [हिन्दी](README.hi.md)
<!-- End language navigation -->

<p align="center">
  <img src="../../Support/Icons/PickViaArtwork.png" width="96" alt="PickVia アプリアイコン">
</p>

<p align="center"><strong>PickVia</strong> は、Web リンク、メールリンク、ファイルを選んだブラウザ、プロファイル、メールアプリ、またはエディタへ振り分ける無料のオープンソース macOS アプリです。</p>

<p align="center">
  <a href="https://github.com/kiteretsu903/pick-via/releases/download/v2.0.3/PickVia-v2.0.3.dmg"><strong>v2.0.3 をダウンロード</strong></a>
  &nbsp;&nbsp;&nbsp;
  <a href="https://kiteretsu903.github.io/pick-via/">ウェブサイト</a>
  &nbsp;&nbsp;&nbsp;
  <a href="https://kiteretsu903.github.io/pick-via/features.html">すべての機能</a>
  &nbsp;&nbsp;&nbsp;
  <a href="https://github.com/kiteretsu903/pick-via/releases">リリース</a>
</p>

<p align="center">
  <picture><source media="(prefers-color-scheme: dark)" srcset="../../site/assets/screenshots/ja/browser-chooser-dark.webp"><img src="../../site/assets/screenshots/ja/browser-chooser.webp" alt="Chrome、Firefox、Brave のプロファイル、プライベートモード、Safari を 1 キーショートカット付きで表示する PickVia ブラウザ選択画面" width="900"></picture>
</p>

マウス、矢印キー、または 1 キーショートカットでブラウザ、プロファイル、プライベートウィンドウを選択できます。

## 主な機能

<table>
  <tr>
    <td width="50%" valign="top">
      <picture><source media="(prefers-color-scheme: dark)" srcset="../../site/assets/screenshots/ja/rules-settings-dark.webp"><img src="../../site/assets/screenshots/ja/rules-settings.webp" alt="ドメイン例外ルールとリンクを試すプレビューを表示する PickVia 振り分けとテストウィンドウ"></picture>
      <br><strong>ルールとプロファイル</strong><br>
      通常のブラウザを設定し、ドメイン、パス、送信元アプリ、または修飾キーによる優先順位付きの例外を追加できます。<strong>リンクを試す</strong>でルールをローカル確認でき、<code>pickvia://</code> からの起動にも対応します。
    </td>
    <td width="50%" valign="top">
      <picture><source media="(prefers-color-scheme: dark)" srcset="../../site/assets/screenshots/ja/mail-chooser-dark.webp"><img src="../../site/assets/screenshots/ja/mail-chooser.webp" alt="Apple メール、Microsoft Outlook、Thunderbird を表示する PickVia メール選択画面"></picture>
      <br><strong>メールとウェブメール</strong><br>
      <code>mailto:</code> リンクをインストール済みのメールアプリ、または任意のブラウザプロファイルの Gmail、Outlook、Fastmail で開けます。宛先、件名、本文はデフォルトで隠されます。
    </td>
  </tr>
  <tr>
    <td valign="top">
      <picture><source media="(prefers-color-scheme: dark)" srcset="../../site/assets/screenshots/ja/files-settings-dark.webp"><img src="../../site/assets/screenshots/ja/files-settings.webp" alt="拡張子ごとの既定アプリ、選択画面のアプリ、ショートカット、並び順を表示する PickVia ファイル設定"></picture>
      <br><strong>ファイル</strong><br>
      拡張子やコンテンツタイプごとに既定アプリまたは毎回確認を設定でき、Finder の<strong>このアプリケーションで開く</strong>からも開けます。ファイルは変更されずに渡されます。
    </td>
    <td valign="top">
      <picture><source media="(prefers-color-scheme: dark)" srcset="../../site/assets/screenshots/ja/settings-dark.webp"><img src="../../site/assets/screenshots/ja/settings.webp" alt="一括トグル、プロファイル、プライベートモード、振り分けとテストを表示する PickVia ブラウザ設定"></picture>
      <br><strong>ブラウザ設定</strong><br>
      ブラウザの切り替え、プロファイルの検出、並び替え、1 キーショートカットの割り当てを 1 つのネイティブ設定ウィンドウで行えます。
    </td>
  </tr>
</table>

## ブラウザ対応

| ブラウザファミリー | 通常起動 | プロファイルとプライベート |
| --- | --- | --- |
| Safari および Safari Technology Preview | 対応 | 通常リンク；実験的な Safari プロファイル（オプトイン） |
| DuckDuckGo | 対応 | 対応する非サンドボックス版での管理プライベート環境 |
| Chrome/Chromium、Edge、Brave、Vivaldi 各エディション | 対応 | 検出されたプロファイルと対応プライベート構成 |
| Firefox 各エディション | 対応 | 検出されたプロファイルと対応プライベート構成 |
| Opera、Arc、Orion | 対応 | 通常のアプリ単位リンク |

実験的な Safari プロファイルはブラウザ設定でオプトインできます（Safari プライベートウィンドウには非対応）。DuckDuckGo プライベートは分離された使い捨て状態を使用し、終了後に PickVia がクリーンアップします。

## インストール

macOS 14 Sonoma 以降を搭載した Apple Silicon Mac が必要です。macOS 26 以降では Liquid Glass が使用され、設定からクラシック外観に切り替えられます。

[PickVia-v2.0.3.dmg](https://github.com/kiteretsu903/pick-via/releases/download/v2.0.3/PickVia-v2.0.3.dmg) を開き、**PickVia** をダブルクリックすると「アプリケーション」にインストールされて起動します。

ルーティングはテレメトリなしでローカル完結し、プロファイル検出はローカルのメタデータのみを読み取り（閲覧履歴、Cookie、パスワードは読み取りません）、任意の Sparkle 2 アップデートは Ed25519 署名検証を使用します。

## ローカルビルド

```sh
PICKVIA_SIGNING_IDENTITY="<certificate-sha1>" zsh scripts/build-app.sh
```

`PICKVIA_SIGNING_IDENTITY` を設定するか、Git 追跡外の `.signing-identity` ファイルに証明書の SHA-1 を記載します。ローカルの Apple Development ビルドやアドホックビルドは、Developer ID で署名・公証された公開ダウンロード版とは区別されます。

---

[すべての機能](https://kiteretsu903.github.io/pick-via/features.html) &nbsp;&nbsp; [変更履歴](https://kiteretsu903.github.io/pick-via/changelog.html) &nbsp;&nbsp; [プライバシーポリシー](https://kiteretsu903.github.io/pick-via/privacy.html) &nbsp;&nbsp; [MIT ライセンス](../../LICENSE)

# PickVia

<!-- Generated language navigation -->
[English](../../README.md) · [简体中文](README.zh-Hans.md) · [繁體中文](README.zh-Hant.md) · **日本語** · [한국어](README.ko.md) · [Español](README.es.md) · [Français](README.fr.md) · [Deutsch](README.de.md) · [Português (Brasil)](README.pt-BR.md) · [Русский](README.ru.md) · [العربية](README.ar.md) · [हिन्दी](README.hi.md)
<!-- End language navigation -->

<p align="center"><img src="../../Support/Icons/PickViaArtwork.png" alt="PickVia アプリアイコン" width="128"></p>

PickVia は、macOS で Web リンク、メールリンク、ファイルを開く際に最適なアプリを選べるツールです。

PickVia v2.0.0 は Apple Developer ID による署名と公証に対応し、シングルアイコンのダブルクリック自動インストール DMG、内蔵 Sparkle 2 署名付き自動アップデート、刷新されたネイティブ macOS UI、全面刷新されたファイルルーティング、実験的な Safari プロファイル対応、12言語の同期ローカライズを備えています。スクリーンショットは英語UIです。

macOS 26 以降では Liquid Glass がデフォルトで有効になり、「一般 → 動作」からいつでもクラシックな質感と枠線付きボタンに切り替えられます。macOS 14–15 はクラシック外観を使用します。設定画面は分離された `PickViaSettings` ヘルパープロセスで動作するため、バックグラウンド待機中の常駐メモリと CPU 消費を最小限に抑えます。

[ウェブサイト](https://kiteretsu903.github.io/pick-via/) · [公開リリース](https://github.com/kiteretsu903/pick-via/releases) · [v2.0.0 リリースノート](../../docs/releases/v2.0.0.md)

## 言語

PickVia は、アラビア語の右から左（RTL）レイアウトを含め、アプリ・ウェブサイト・README のすべてで12言語に対応しています。

## ダウンロード

[PickVia v2.0.0 をダウンロード](https://github.com/kiteretsu903/pick-via/releases/download/v2.0.0/PickVia-v2.0.0.dmg) · [すべてのリリース](https://github.com/kiteretsu903/pick-via/releases)

PickVia には Apple Silicon 搭載 Mac 上の macOS 14 Sonoma 以降が必要です。

## インストール

1. `PickVia-v2.0.0.dmg` を開き、**PickVia** をダブルクリックすると **アプリケーション** に自動インストールされて起動します。
2. 3ステップの案内に従い、PickVia を HTTP/HTTPS ハンドラに設定してインストール済みブラウザを検出します。
3. メール設定、実験的な Safari プロファイル、ファイルルーティングは任意で、設定からいつでも構成できます。

PickVia v2.0.0 は Apple Developer ID で署名され公証済みのため、Gatekeeper の検疫回避手順なしでそのまま開けます。

## Web リンクとシンプルなルール

有効なブラウザ、検出されたプロファイル、または対応するプライベートモードを選択できます。ブラウザ設定では、ブラウザごとの一括トグル、無効セクションの折りたたみ、ドラッグや矢印ボタンでの並び替えによって一覧をすっきり保てます。プロファイルアクセス権は必要なときだけ、macOS 27.3+ 向けに刷新された **ファイルとフォルダ** ガイド HUD から付与でき、後からいつでも取り消せます。

毎回確認するか、通常の開き先を決めたうえでドメイン・パス・送信元アプリ・修飾キーによる優先順位付きの例外ルールを追加できます。最初に一致した例外が適用されます。**リンクを試す** はアプリを開いたりネットワーク通信を行ったりせず、ローカルで結果を説明します。

マウス、矢印キー、数字キーまたは割り当てた1キーショートカット、Return、Escape で操作できます。チューザーは中立のキーボード選択状態で開き、元の Web リンクをコピーすることもできます。

`pickvia://open?url=…` は保存済みルールを適用し、`pickvia://choose?url=…` はそのリクエストで確認を表示します。リンク先は1つのクエリ値としてパーセントエンコードしてください。クリップボードからの起動は明示的な HTTP/HTTPS リンクに対応し、通常の Web ページ Handoff も利用できます。

<p align="center"><img src="../../docs/screenshots/pickvia-browser-chooser-backdrop@2x.png" alt="架空のブラウザプロファイルを表示した PickVia ブラウザチューザー" width="900"></p>

## ブラウザ対応

| ブラウザファミリー | 通常起動 | プロファイルとプライベート |
| --- | --- | --- |
| Safari および Safari Technology Preview | 対応 | 通常リンク；実験的な Safari プロファイル（オプトイン） |
| DuckDuckGo | 対応 | 対応する非サンドボックス版での管理プライベート環境 |
| Chrome/Chromium、Edge、Brave、Vivaldi 各エディション | 対応 | 検出されたプロファイルと対応プライベート構成 |
| Firefox 各エディション | 対応 | 検出されたプロファイルと対応プライベート構成 |
| Opera、Arc、Orion | 対応 | 通常のアプリ単位リンク |

DuckDuckGo プライベートは独立した使い捨ての状態を使用します。PickVia は通常データと分離して管理し、ブラウザ終了後に自らが管理する状態をクリーンアップします（PickVia 再起動後の復旧も含みます）。プライベート起動に失敗した場合は現在のリクエストにとどまり、無断で通常ウィンドウを開くことはありません。

実験的な Safari プロファイルルーティングはブラウザ設定でオプトインできます。Safari には公開プロファイル API がないため、PickVia は事前にプライバシー説明を表示し、macOS 27.3+ の **システムと App 保護のオーバーライド**（旧 macOS では **アクセシビリティ**）で範囲限定の権限を付与する手順を案内します。Safari プライベート自動化は非対応です。

## メールとウェブメール

インストール済みの `mailto:` アプリから選択できます。チューザーはデフォルトで宛先・件名・本文を隠します。メールの選択先はアプリ単位であり、アプリ内のアカウントや差出人ではありません。

PickVia には、指定したブラウザやプロファイルで開く Gmail、職場または学校向け Outlook、Outlook.com、Fastmail の組み込みターゲットもあります。対応範囲は各プロバイダが正しく作成できる項目に限られ、Cc/Bcc を含む Outlook リンクには別のターゲットが必要です。送信前に下書きを確認してください。下書き URL が受信側ブラウザの履歴に残る場合があります。

<p align="center"><img src="../../docs/screenshots/pickvia-mail-chooser-backdrop@2x.png" alt="架空のメールデータを使った PickVia メールチューザー" width="900"></p>

## ファイル形式ごとにアプリを選ぶ

刷新された2カラムの **ファイル** 設定で、拡張子や一般的なコンテンツタイプを追加し、**クイック選択** または **カスタム** のルーティングモードを選べます。既定のアプリは自動で初期登録され、一括 **すべて設定** で複数のファイル形式を素早く揃えられます。アプリの並び順と1キーショートカットを設定し、毎回確認するか1つの既定アプリで開くかを選べます。拡張子の一致は一般的なコンテンツタイプより優先されます。

Finder の **このアプリケーションで開く → PickVia** を使うか、設定済み形式のハンドラに PickVia を指定してください。PickVia は元のファイルを変更せず選択したアプリへ渡します。キャンセルすると何も送信されず、ファイルやアプリが利用できない場合は回復またはキャンセルを選べます。

<p align="center"><img src="../../docs/screenshots/pickvia-files-settings@2x.png" alt="クイック選択とカスタムのルーティングモードを表示する PickVia ファイル設定" width="780"></p>

## アップデート

PickVia は Ed25519 署名検証付きの Sparkle 2（`2.11.0`）を使い、GitHub Pages 上の静的 `appcast.xml` フィードを確認します。自動アップデート確認ではテレメトリを一切収集せず、個人・リンク・利用状況・デバイスデータも送信しません。**このアプリについて** 設定からいつでもオフにでき、**アップデートを確認** で手動確認も行えます。

## プライバシー

- ルーティングはすべてローカルで行われます。PickVia は開いたリンク、メール内容、ファイルの履歴を保存しません。
- 設定とプロファイルアクセス許可はこの Mac 内に留まります。プロファイル検出は識別に必要なメタデータのみを読み取り、閲覧履歴、Cookie、保存済みパスワード、ページ内容は読み取りません。
- 選択したリンクやファイルは選んだアプリに直接渡されます。ウェブメールは受信側のブラウザとプロバイダが処理します。
- 任意の自動または手動アップデート確認は GitHub Pages から静的 `appcast.xml` を取得し、インラインのリリースノートのみを表示します。アカウント、広告、トラッキング、テレメトリはありません。

不要になったプロファイル権限はブラウザ設定から削除できます。詳しくは[プライバシーポリシー](https://kiteretsu903.github.io/pick-via/privacy.html)をご覧ください。

## ローカルビルド

`scripts/build-app.sh` で `PICKVIA_SIGNING_IDENTITY` または Git 追跡外の `.signing-identity` フィンガープリントファイルを使用します。ローカルの Apple Development ビルドやアドホックビルドは、Developer ID で署名・公証された公開ダウンロード版とは区別されます。

## ライセンス

MIT。[LICENSE](../../LICENSE) を参照してください。
